// اختبارات ختم B. تعمل على بيانات اصطناعية للكود فقط (ليست نتائج، ولا مباريات حقيقية).
// كل اختبار يثبت أن B لا تدخل أي حساب أو تصدير أو معايرة.
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { readFileSync, writeFileSync, mkdtempSync, existsSync, readdirSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { createHash } from 'node:crypto';

const here = dirname(fileURLToPath(import.meta.url));
const run = (script, args) => spawnSync(process.execPath, [join(here, script), ...args], { encoding: 'utf8' });
const tmp = mkdtempSync(join(tmpdir(), 'seal-'));
const md5 = f => createHash('md5').update(readFileSync(f)).digest('hex');
const fp = rows => createHash('sha256').update(JSON.stringify(rows)).digest('hex');

// بيانات اصطناعية: A قبل 2026-10-17، وB بعده. تواريخ التاريخ قبل موعد كل هدف.
const mk = (id, date, k) => ({ id, date, league: 'x', season: 2026, actual: [k % 3, k % 2], method: 'full-time',
  home: [1, 2, 3].map(j => ({ id: `h${id}${j}`, date: new Date(Date.parse(date) - j * 864e5).toISOString(), league: 'x', gf: j, ga: 1 })),
  away: [1, 2, 3].map(j => ({ id: `a${id}${j}`, date: new Date(Date.parse(date) - j * 864e5).toISOString(), league: 'x', gf: 1, ga: j })) });
const A = [1, 2, 3, 4].map(i => mk('A' + i, `2026-09-${10 + i}T18:00:00.000Z`, i));
const B = [1, 2, 3].map(i => mk('B' + i, `2026-11-${10 + i}T18:00:00.000Z`, i));
const writeJ = (name, rows) => { const p = join(tmp, name); writeFileSync(p, rows.map(r => JSON.stringify(r)).join('\n') + '\n'); return p; };
const mixed = writeJ('mixed.jsonl', [...A, ...B]);
const onlyA = writeJ('A.jsonl', A);
let passed = 0;
const ok = (name, fn) => { fn(); passed++; console.log('✔', name); };

ok('T1 cap_study يرفض أي ملف فيه صفوف من B (قبل فحص البصمة)', () => {
  const r = run('cap_study.mjs', [mixed, '--maxk', '12']);
  assert.equal(r.status, 4, r.stderr || r.stdout);
});

ok('T2 cap_study يقبل ملف A ثم يطلب البصمة فقط', () => {
  const r = run('cap_study.mjs', [onlyA, '--maxk', '12']);
  assert.equal(r.status, 3);
});

ok('T3 cap_study ينتج ملفاً منفصلاً لكل maxK', () => {
  const rep = join(tmp, 'data_report_A.md');
  writeFileSync(rep, `بصمة dataset: ${fp(A)}\n`);
  const a = run('cap_study.mjs', [onlyA, '--maxk', '12', '--approve', fp(A)]);
  const b = run('cap_study.mjs', [onlyA, '--maxk', '20', '--approve', fp(A)]);
  assert.equal(a.status, 0, a.stderr); assert.equal(b.status, 0, b.stderr);
  assert.ok(existsSync(join(tmp, 'A.cap_study.maxk12.json')));
  assert.ok(existsSync(join(tmp, 'A.cap_study.maxk20.json')));
  const rep12 = JSON.parse(readFileSync(join(tmp, 'A.cap_study.maxk12.json'), 'utf8'));
  assert.equal(rep12.baseline, '6');
  assert.equal(rep12.rowsA, A.length);
});

ok('T4 export يرفض ملفاً فيه B', () => {
  const r = run('export_lambda_inputs.mjs', [mixed, join(tmp, 'x.json')]);
  assert.equal(r.status, 4);
});

ok('T5 export من A فقط: المعرّفات كلها من A', () => {
  const out = join(tmp, 'lambda_inputs_A.json');
  const r = run('export_lambda_inputs.mjs', [onlyA, out]);
  assert.equal(r.status, 0, r.stderr);
  const ids = JSON.parse(readFileSync(out, 'utf8')).rows.map(x => x.id);
  assert.deepEqual(ids, A.map(x => x.id));
  assert.ok(ids.every(id => !id.startsWith('B')));
});

ok('T6 cap_study مع --expect يرفض عدم تطابق البصمة', () => {
  const bad = join(tmp, 'bad.json');
  writeFileSync(bad, JSON.stringify({ fingerprint: 'deadbeef', rows: [] }));
  const r = run('cap_study.mjs', [onlyA, '--maxk', '12', '--approve', fp(A), '--expect', bad]);
  assert.equal(r.status, 5);
});

ok('T7 split (--a-only): ملف A فقط، وB لا تُكتب محتوى', () => {
  const src = join(tmp, 'src'); const out = join(tmp, 'out');
  mkdirSync2(src); writeFileSync(join(src, 'dataset.jsonl'), readFileSync(mixed, 'utf8'));
  const before = md5(join(src, 'dataset.jsonl'));
  const r = run('split_dataset.mjs', [src, out, '--a-only']);
  assert.equal(r.status, 0, r.stderr);
  const a = readFileSync(join(out, 'dataset_A.jsonl'), 'utf8').trim().split('\n').map(JSON.parse);
  assert.ok(a.every(x => x.date < '2026-10-17'));
  assert.equal(existsSync(join(out, 'dataset_B.jsonl')), false);
  assert.equal(md5(join(src, 'dataset.jsonl')), before, 'الأصل تغيّر');
});

ok('T8 split: بصمتا A وB مستقلتان، ومطابقتان للمحتوى', () => {
  const src = join(tmp, 'src2'); const out = join(tmp, 'out2');
  mkdirSync2(src); writeFileSync(join(src, 'dataset.jsonl'), readFileSync(mixed, 'utf8'));
  const r = run('split_dataset.mjs', [src, out]);
  assert.equal(r.status, 0, r.stderr);
  const repA = readFileSync(join(out, 'data_report_A.md'), 'utf8').match(/بصمة dataset: (\w+)/)[1];
  const repB = readFileSync(join(out, 'data_report_B.md'), 'utf8').match(/بصمة dataset: (\w+)/)[1];
  const a = readFileSync(join(out, 'dataset_A.jsonl'), 'utf8').trim().split('\n').map(JSON.parse);
  const b = readFileSync(join(out, 'dataset_B.jsonl'), 'utf8').trim().split('\n').map(JSON.parse);
  assert.equal(repA, fp(a)); assert.equal(repB, fp(b));
  assert.notEqual(repA, repB);
});

ok('T9 split يرفض أن يكون الإخراج هو المصدر', () => {
  const src = join(tmp, 'src3'); mkdirSync2(src);
  writeFileSync(join(src, 'dataset.jsonl'), readFileSync(mixed, 'utf8'));
  const r = run('split_dataset.mjs', [src, src]);
  assert.equal(r.status, 6);
});

ok('T10 لا أي ملف في ci_parity يشير إلى dataset_B إلا split وهذا الاختبار', () => {
  const allowed = new Set(['split_dataset.mjs', 'test_seal.mjs']);
  for (const f of readdirSync(here)) {
    if (!f.endsWith('.mjs') || allowed.has(f)) continue;
    const s = readFileSync(join(here, f), 'utf8');
    assert.ok(!/dataset_B|_B\.jsonl/.test(s), `${f} يشير إلى B`);
  }
});

ok('T11 split --a-only: لا تقرير ولا بصمة ولا ملف لـB، وبصمة A مطابقة للوضع الكامل', () => {
  const src = join(tmp, 'src11'); const outA = join(tmp, 'out11a'); const outFull = join(tmp, 'out11f');
  mkdirSync2(src); writeFileSync(join(src, 'dataset.jsonl'), readFileSync(mixed, 'utf8'));
  const ra = run('split_dataset.mjs', [src, outA, '--a-only']);
  const rf = run('split_dataset.mjs', [src, outFull]);
  assert.equal(ra.status, 0, ra.stderr); assert.equal(rf.status, 0, rf.stderr);
  assert.equal(existsSync(join(outA, 'data_report_B.md')), false, 'تقرير B أُنشئ');
  assert.equal(existsSync(join(outA, 'dataset_B.jsonl')), false, 'ملف B أُنشئ');
  const sumA = JSON.parse(ra.stdout.trim());
  assert.equal(sumA.B, undefined, 'الملخص يحتوي بيانات B');
  const fpAonly = readFileSync(join(outA, 'data_report_A.md'), 'utf8').match(/بصمة dataset: (\w+)/)[1];
  const fpFull = readFileSync(join(outFull, 'data_report_A.md'), 'utf8').match(/بصمة dataset: (\w+)/)[1];
  assert.equal(fpAonly, fpFull, 'بصمة A تغيّرت بين الوضعين');
  assert.equal(fpAonly, fp(A));
});

ok('T12 cap_study يكتب فواصل ثقة لـLog Loss وBrier مقابل سقف 6', () => {
  const rep = join(tmp, 'data_report_A.md');
  writeFileSync(rep, `بصمة dataset: ${fp(A)}\n`);
  const a = run('cap_study.mjs', [onlyA, '--maxk', '12', '--approve', fp(A)]);
  assert.equal(a.status, 0, a.stderr);
  const rep12 = JSON.parse(readFileSync(join(tmp, 'A.cap_study.maxk12.json'), 'utf8'));
  for (const arm of ['none', '4', '5']) {
    const x = rep12.periodA_all[arm];
    assert.ok(Array.isArray(x.dLogloss_CI95) && x.dLogloss_CI95.length === 2, `${arm}: CI logloss`);
    assert.ok(Array.isArray(x.dBrier_CI95) && x.dBrier_CI95.length === 2, `${arm}: CI brier`);
    assert.equal(typeof x.brier_significant, 'boolean');
  }
  assert.equal(rep12.periodA_all['6'].dBrier_CI95, undefined, 'الذراع المرجعي لا يُقارن بنفسه');
});

ok('T13 --a-only لا يحلّل صف B كاملاً: ذيل مكسور في B لا يُسقط الوضع --a-only', () => {
  // صف B بتاريخ صالح وذيل JSON غير مكتمل. التحليل الكامل يفشل، واستخراج التاريخ فقط ينجح.
  const brokenB = '{"id":"Bbroken","date":"2026-11-12T18:00:00.000Z","home":[{"gf":1';
  const src = join(tmp, 'src13'); const outA = join(tmp, 'out13a'); const outFull = join(tmp, 'out13f');
  mkdirSync2(src);
  writeFileSync(join(src, 'dataset.jsonl'), readFileSync(onlyA, 'utf8') + brokenB + '\n');
  const ra = run('split_dataset.mjs', [src, outA, '--a-only']);
  assert.equal(ra.status, 0, 'a-only فشل بسبب صف B: ' + ra.stderr);
  const aText = readFileSync(join(outA, 'dataset_A.jsonl'), 'utf8');
  assert.equal(aText.includes('Bbroken'), false, 'صف B المكسور دخل A');
  const rf = run('split_dataset.mjs', [src, outFull]);
  assert.notEqual(rf.status, 0, 'الوضع الكامل كان يجب أن يفشل على الصف المكسور (اختبار حساسية)');
});

ok('T14 --a-only يقرأ التاريخ الأعلى فقط: تاريخ متداخل داخل B لا يُصنّفه كـA', () => {
  // في صف B توجد date متداخلة قديمة داخل home، والتاريخ الحقيقي على المستوى الأعلى بعدها.
  const nestedB = '{"id":"Bnested","home":[{"date":"2020-01-01T00:00:00.000Z"}],"date":"2026-11-12T18:00:00.000Z"}';
  const src = join(tmp, 'src14'); const outA = join(tmp, 'out14a');
  mkdirSync2(src);
  writeFileSync(join(src, 'dataset.jsonl'), readFileSync(onlyA, 'utf8') + nestedB + '\n');
  const r = run('split_dataset.mjs', [src, outA, '--a-only']);
  assert.equal(r.status, 0, r.stderr);
  const aText = readFileSync(join(outA, 'dataset_A.jsonl'), 'utf8');
  assert.equal(aText.includes('Bnested'), false, 'صف B صُنّف كـA بسبب تاريخ متداخل');
});

ok('T15 بصمة A في --a-only مطابقة للوضع الكامل مع وجود صفوف B مكسورة', () => {
  const brokenB = '{"id":"Bbroken2","date":"2026-11-13T18:00:00.000Z","away":[{"gf":';
  const src = join(tmp, 'src15'); const outA = join(tmp, 'out15a'); const outFull = join(tmp, 'out15f');
  mkdirSync2(src);
  writeFileSync(join(src, 'dataset.jsonl'), readFileSync(onlyA, 'utf8') + brokenB + '\n');
  const ra = run('split_dataset.mjs', [src, outA, '--a-only']);
  assert.equal(ra.status, 0, ra.stderr);
  const fpOnly = readFileSync(join(outA, 'data_report_A.md'), 'utf8').match(/بصمة dataset: (\w+)/)[1];
  assert.equal(fpOnly, fp(A));
});

// صف A اصطناعي بثلاث مباريات لكل جانب، بمتوسطات صحيحة معروفة مسبقاً
const diagRow = (id, date, hGf, hGa, aGf, aGa) => ({ id, date, league: 'x', season: 2026, actual: [1, 0], method: 'full-time',
  home: [1, 2, 3].map(j => ({ id: `${id}h${j}`, date: '2026-09-01T00:00:00.000Z', league: 'x', gf: hGf, ga: hGa })),
  away: [1, 2, 3].map(j => ({ id: `${id}a${j}`, date: '2026-09-01T00:00:00.000Z', league: 'x', gf: aGf, ga: aGa })) });
// الحسابات اليدوية: lh = [4,2,7,3] و la = [5,1,6,3]
const diagA = writeJ('diagA.jsonl', [
  diagRow('D1', '2026-09-11T18:00:00.000Z', 5, 4, 6, 3),
  diagRow('D2', '2026-09-12T18:00:00.000Z', 2, 0, 2, 2),
  diagRow('D3', '2026-09-13T18:00:00.000Z', 8, 5, 7, 6),
  diagRow('D4', '2026-09-14T18:00:00.000Z', 4, 2, 4, 2),
]);
const diagRun = (args) => run('lambda_diagnostics_A.mjs', args);

ok('T16 تشخيص λ: الحد الأدنى والأقصى والمتوسط والوسيط وعدد التجاوزات مطابقة للحساب اليدوي', () => {
  const r = diagRun([diagA]);
  assert.equal(r.status, 0, r.stderr);
  const j = JSON.parse(r.stdout);
  assert.equal(j.rows, 4);
  assert.deepEqual([j.lh.min, j.lh.max, j.lh.mean, j.lh.median], [2, 7, 4, 3.5]);
  assert.deepEqual([j.lh.gt4, j.lh.gt5, j.lh.gt6], [1, 1, 1]);
  assert.deepEqual([j.la.min, j.la.max, j.la.mean, j.la.median], [1, 6, 3.75, 4]);
  assert.deepEqual([j.la.gt4, j.la.gt5, j.la.gt6], [2, 1, 0]);
});

ok('T17 تشخيص λ: عدد المباريات التي يتجاوز فيها أحد الفريقين كل سقف، وعدد λ المتغيرة', () => {
  const j = JSON.parse(diagRun([diagA]).stdout);
  assert.deepEqual(j.matches.anyTeamAbove, { cap4: 2, cap5: 1, cap6: 1 });
  assert.deepEqual(j.lambdaChanged.lh, { cap4: 1, cap5: 1, cap6: 1 });
  assert.deepEqual(j.lambdaChanged.la, { cap4: 2, cap5: 1, cap6: 0 });
  assert.deepEqual(j.lambdaChanged.matchesWithAnyChange, j.matches.anyTeamAbove);
});

ok('T18 تشخيص λ يرفض أي صف من B قبل أي حساب (في JSON وفي Markdown)', () => {
  const mixedDiag = writeJ('diagMixed.jsonl', [
    diagRow('D1', '2026-09-11T18:00:00.000Z', 5, 4, 6, 3),
    diagRow('Bx', '2026-11-02T18:00:00.000Z', 9, 9, 9, 9),
  ]);
  const r1 = diagRun([mixedDiag]);
  assert.equal(r1.status, 4, r1.stderr);
  assert.equal(r1.stdout.trim(), '', 'لا يجب أن يُطبع أي إحصاء عند رفض B');
  const r2 = diagRun([mixedDiag, '--md']);
  assert.equal(r2.status, 4, r2.stderr);
  assert.equal(r2.stdout.trim(), '');
});

ok('T19 تشخيص Markdown يعرض الأرقام الصحيحة ولا يحتوي معرّفات B', () => {
  const r = diagRun([diagA, '--md']);
  assert.equal(r.status, 0, r.stderr);
  const out = r.stdout;
  assert.ok(out.includes('| lh | 4 | 2.000 | 7.000 | 4.000 | 3.500 | 1 | 1 | 1 |'), 'صف lh غير صحيح');
  assert.ok(out.includes('| la | 4 | 1.000 | 6.000 | 3.750 | 4.000 | 2 | 1 | 0 |'), 'صف la غير صحيح');
  assert.ok(out.includes('| 4 | 2 | 1 | 2 |'), 'صف السقف 4 غير صحيح');
  assert.ok(out.includes('| 5 | 1 | 1 | 1 |'), 'صف السقف 5 غير صحيح');
  assert.ok(out.includes('| 6 | 1 | 1 | 0 |'), 'صف السقف 6 غير صحيح');
  assert.equal(/\bB[a-z0-9]*\b/.test(out.replace(/[A-Z]{2,}/g, '')), false);
});

ok('T20 تشخيص ملف فارغ لا يتعطل ويُبلغ عن عدم وجود قيم', () => {
  const empty = join(tmp, 'empty.jsonl'); writeFileSync(empty, '');
  const r = diagRun([empty]);
  assert.equal(r.status, 0, r.stderr);
  const j = JSON.parse(r.stdout);
  assert.equal(j.rows, 0);
  assert.equal(j.lh.n, 0);
  assert.equal(j.lh.median, null);
  assert.deepEqual(j.matches.anyTeamAbove, { cap4: 0, cap5: 0, cap6: 0 });
});

function mkdirSync2(p) { spawnSync('mkdir', ['-p', p]); }
console.log(`\nنجحت ${passed}/20 اختبارات ختم B (بيانات اصطناعية للكود فقط).`);
