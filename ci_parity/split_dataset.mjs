// يقسّم dataset إلى A (وB عند عدم --a-only) ببصمات مستقلة، دون تعديل الملف الأصلي.
// الاستخدام: node split_dataset.mjs <مجلد_المصدر_الذي_فيه_dataset.jsonl> <مجلد_الإخراج> [--a-only]
// --a-only: لا تُجمع صفوف B، ولا تُحسب بصمتها، ولا يُكتب لها تقرير. يُقرأ من كل سطر تاريخه فقط لتحديد A، ثم يُتجاهل.
import { readFileSync, writeFileSync, mkdirSync, existsSync } from 'node:fs';
import { createHash } from 'node:crypto';
import { resolve } from 'node:path';

const [srcDir, outDir] = process.argv.slice(2).filter(a => !a.startsWith('--'));
const aOnly = process.argv.includes('--a-only');
const CUT = '2026-10-17';
if (!srcDir || !outDir) { console.error('الاستخدام: node split_dataset.mjs <src> <out> [--a-only]'); process.exit(2); }
if (resolve(srcDir) === resolve(outDir)) { console.error('مرفوض: مجلد الإخراج يجب أن يختلف عن مجلد المصدر'); process.exit(6); }

const src = resolve(srcDir, 'dataset.jsonl');
if (!existsSync(src)) { console.error('dataset.jsonl غير موجود'); process.exit(2); }
const md5 = f => createHash('md5').update(readFileSync(f)).digest('hex');
const before = md5(src);

const day = s => s.slice(0, 10);

// يستخرج القيمة النصية لحقل date على المستوى الأعلى من سطر JSON، دون تحليل بقية الصف.
// يمرّ على الأحرف حتى يجد المفتاح "date" عند العمق 1 ثم يقرأ قيمته ويتوقف.
export function topLevelDate(line) {
  const n = line.length;
  const readStr = start => {
    let j = start + 1, out = '';
    while (j < n) {
      const c = line[j];
      if (c === '\\') { out += c + line[j + 1]; j += 2; continue; }
      if (c === '"') return [out, j + 1];
      out += c; j++;
    }
    throw new Error('سلسلة غير مكتملة');
  };
  let depth = 0, i = 0;
  while (i < n) {
    const c = line[i];
    if (c === '{' || c === '[') { depth++; i++; continue; }
    if (c === '}' || c === ']') { depth--; i++; continue; }
    if (c === '"') {
      const [val, next] = readStr(i);
      if (depth === 1) {
        let k = next;
        while (k < n && line[k] === ' ') k++;
        if (line[k] === ':' && val === 'date') {
          let v = k + 1;
          while (v < n && line[v] === ' ') v++;
          if (line[v] !== '"') throw new Error('حقل date ليس نصاً');
          return readStr(v)[0];
        }
      }
      i = next; continue;
    }
    i++;
  }
  return null;
}

const A = [];
const B = []; // يُملأ فقط في الوضع الكامل
for (const line of readFileSync(src, 'utf8').split('\n')) {
  if (!line) continue;
  if (aOnly) {
    // --a-only: نستخرج التاريخ فقط. صفوف B لا تُحلّل ولا تُخزَّن.
    const d = topLevelDate(line);
    if (d === null) { console.error('سطر بلا حقل date على المستوى الأعلى'); process.exit(8); }
    if (day(d) < CUT) A.push(JSON.parse(line));
    continue;
  }
  const r = JSON.parse(line);
  if (day(r.date) < CUT) A.push(r); else B.push(r);
}

// A مكتفٍ ذاتياً: كل تاريخ مباراة في صفوف A سابق للموعد، وقبل CUT أيضاً
for (const r of A) for (const m of [...r.home, ...r.away]) {
  if (day(m.date) >= CUT || Date.parse(m.date) >= Date.parse(r.date)) {
    console.error(`مرفوض: صف A ${r.id} يحتوي تاريخاً ليس قبل CUT أو موعد الهدف`); process.exit(1);
  }
}
const fp = arr => createHash('sha256').update(JSON.stringify(arr)).digest('hex');
const fpA = fp(A);

mkdirSync(outDir, { recursive: true });
writeFileSync(resolve(outDir, 'dataset_A.jsonl'), A.map(r => JSON.stringify(r)).join('\n') + '\n');
writeFileSync(resolve(outDir, 'data_report_A.md'),
  `# تقرير الفترة A\nبصمة dataset: ${fpA}\nالصفوف: ${A.length}\nالحد: قبل ${CUT}\n`);

if (!aOnly) {
  const fpB = fp(B);
  writeFileSync(resolve(outDir, 'dataset_B.jsonl'), B.map(r => JSON.stringify(r)).join('\n') + '\n');
  writeFileSync(resolve(outDir, 'data_report_B.md'),
    `# تقرير الفترة B (مختومة)\nبصمة dataset: ${fpB}\nالصفوف: ${B.length}\nالحد: من ${CUT}\n`);
}

if (md5(src) !== before) { console.error('تغيّر الملف الأصلي أثناء التقسيم!'); process.exit(7); }
const summary = { A: { rows: A.length, fingerprint: fpA }, sourceUnchanged: true };
if (!aOnly) { summary.B = { rows: B.length, fingerprint: fp(B) }; summary.bWritten = true; }
console.log(JSON.stringify(summary));
