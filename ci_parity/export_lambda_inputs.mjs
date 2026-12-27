// يصدّر مدخلات λ ونتائج الشبكة من ملف A فقط، لتغذية اختبار Dart.
// يرفض أي صف بتاريخ >= CUT. الناتج لا يحتوي محتوى المباريات، فقط المعرّف والمتوسطات والاحتمالات.
// الاستخدام: node export_lambda_inputs.mjs <dataset_A.jsonl> <out.json>
import { readFileSync, writeFileSync, existsSync } from 'node:fs';
import { createHash } from 'node:crypto';
import { computeGridProbs } from './poisson_reference.mjs';

const [file, out] = process.argv.slice(2);
const CUT = '2026-10-17';
const BASE = 6; // مسار الحفظ الفعلي: clamp(0.0, 6.0)
if (!file || !out || !existsSync(file)) { console.error('الاستخدام: node export_lambda_inputs.mjs <A.jsonl> <out.json>'); process.exit(2); }
const rows = readFileSync(file, 'utf8').split('\n').filter(Boolean).map(l => JSON.parse(l));
if (rows.some(r => r.date.slice(0, 10) >= CUT)) { console.error('مرفوض: الملف يحتوي صفوفاً من فترة B'); process.exit(4); }

// المتوسط كما يُرسله Worker: toFixed(3) نصاً، ويُحسب منه λ كما في cap_study
const avgStr = (arr, k) => (arr.reduce((s, m) => s + m[k], 0) / arr.length).toFixed(3);
const outRows = [];
for (const r of rows) {
  const hGf = avgStr(r.home, 'gf'), hGa = avgStr(r.home, 'ga');
  const aGf = avgStr(r.away, 'gf'), aGa = avgStr(r.away, 'ga');
  const expH = (Number(hGf) + Number(aGa)) / 2;
  const expA = (Number(aGf) + Number(hGa)) / 2;
  const lh = Math.min(BASE, expH), la = Math.min(BASE, expA);
  const probs = {};
  for (const k of [12, 20]) {
    const g = computeGridProbs(lh, la, { maxK: k });
    if (!g) { console.error(`احتمالات غير صالحة لـ ${r.id}`); process.exit(1); }
    probs[String(k)] = { home: g.home, draw: g.draw, away: g.away, over25: g.over25, btts: g.btts };
  }
  outRows.push({ id: String(r.id), hGf, hGa, aGf, aGa, expH, expA, probs12: probs['12'], probs20: probs['20'] });
}
const fingerprint = createHash('sha256').update(JSON.stringify(rows)).digest('hex');
writeFileSync(out, JSON.stringify({ source: 'A', fingerprint, base: BASE, rows: outRows }));
console.log(`صُدّر ${outRows.length} صفاً من A`);
