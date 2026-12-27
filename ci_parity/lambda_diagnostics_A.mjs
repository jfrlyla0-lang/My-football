// تشخيص توزيع λ الخام على ملف A فقط. لا يقيس الدقة، ولا يغيّر أي حساب، ولا يحتوي أي محتوى مباريات.
// يرفض أي صف بتاريخ >= 2026-10-17 قبل أي حساب.
// الاستخدام: node lambda_diagnostics_A.mjs <dataset_A.jsonl> [--md]
//   بدون --md: JSON على stdout. مع --md: جدول Markdown مناسب لـGITHUB_STEP_SUMMARY.
import { readFileSync, existsSync } from 'node:fs';

const CUT = '2026-10-17';
const CAPS = [4, 5, 6];
const args = process.argv.slice(2);
const file = args.find(a => !a.startsWith('--'));
const asMd = args.includes('--md');

if (!file || !existsSync(file)) { console.error('الاستخدام: node lambda_diagnostics_A.mjs <dataset_A.jsonl> [--md]'); process.exit(2); }

const rows = readFileSync(file, 'utf8').split('\n').filter(Boolean).map(l => JSON.parse(l));
if (rows.some(r => r.date.slice(0, 10) >= CUT)) { console.error('مرفوض: الملف يحتوي صفوفاً من فترة B'); process.exit(4); }

// المتوسط كما في cap_study: مُقرّب إلى 3 منازل، ولا تُقرّب λ نفسها
const avg = (arr, k) => Number((arr.reduce((s, m) => s + m[k], 0) / arr.length).toFixed(3));
const lh = [], la = [];
for (const r of rows) {
  lh.push((avg(r.home, 'gf') + avg(r.away, 'ga')) / 2);
  la.push((avg(r.away, 'gf') + avg(r.home, 'ga')) / 2);
}

const stats = v => {
  const s = [...v].sort((a, b) => a - b);
  const n = s.length;
  const median = n === 0 ? null : (n % 2 ? s[(n - 1) / 2] : (s[n / 2 - 1] + s[n / 2]) / 2);
  const out = { n, min: n ? s[0] : null, max: n ? s[n - 1] : null, mean: n ? s.reduce((a, b) => a + b, 0) / n : null, median };
  for (const c of CAPS) out[`gt${c}`] = v.filter(x => x > c).length;
  return out;
};
const matchesAbove = c => rows.reduce((n, _, i) => n + (lh[i] > c || la[i] > c ? 1 : 0), 0);

const report = {
  source: 'A',
  rows: rows.length,
  lh: stats(lh),
  la: stats(la),
  matches: {
    total: rows.length,
    anyTeamAbove: Object.fromEntries(CAPS.map(c => [`cap${c}`, matchesAbove(c)])),
  },
  // λ تتغير بعد السقف c إذا وفقط إذا كانت القيمة الخام أكبر من c
  lambdaChanged: {
    lh: Object.fromEntries(CAPS.map(c => [`cap${c}`, lh.filter(x => x > c).length])),
    la: Object.fromEntries(CAPS.map(c => [`cap${c}`, la.filter(x => x > c).length])),
    matchesWithAnyChange: Object.fromEntries(CAPS.map(c => [`cap${c}`, matchesAbove(c)])),
  },
};

if (!asMd) {
  console.log(JSON.stringify(report, null, 2));
} else {
  const f = x => (x === null ? '-' : Number(x).toFixed(3));
  const row = (name, s) => `| ${name} | ${s.n} | ${f(s.min)} | ${f(s.max)} | ${f(s.mean)} | ${f(s.median)} | ${s.gt4} | ${s.gt5} | ${s.gt6} |`;
  const lines = [
    '## تشخيص λ الخام (الفترة A فقط، لا قياس دقة)',
    '',
    `الصفوف: ${report.rows}`,
    '',
    '| المتغير | العدد | الحد الأدنى | الحد الأعلى | المتوسط | الوسيط | >4 | >5 | >6 |',
    '|---|---|---|---|---|---|---|---|---|',
    row('lh', report.lh),
    row('la', report.la),
    '',
    '| السقف | مباريات يتجاوز فيها أحد الفريقين | λH تتغير | λA تتغير |',
    '|---|---|---|---|',
    ...CAPS.map(c => `| ${c} | ${report.matches.anyTeamAbove[`cap${c}`]} | ${report.lambdaChanged.lh[`cap${c}`]} | ${report.lambdaChanged.la[`cap${c}`]} |`),
    '',
  ];
  console.log(lines.join('\n'));
}
