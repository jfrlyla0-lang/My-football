// دراسة سقف λ (v6): مدخل A فقط. المرجع الأساسي = مسار الحفظ الفعلي بسقف 6.
// maxK يُمرَّر منفصلاً (12 أو 20)، ولا يُغيَّر إعداد التطبيق.
// الاستخدام: node cap_study.mjs <dataset_A.jsonl> --maxk 12 --approve <بصمة A> [--expect lambda_inputs_A.json]
import { readFileSync, writeFileSync, existsSync } from 'node:fs';
import { createHash } from 'node:crypto';
import { computeGridProbs } from './poisson_reference.mjs';

const args = process.argv.slice(2);
const file = args[0];
const opt = k => { const i = args.indexOf('--' + k); return i >= 0 ? args[i + 1] : undefined; };
const MAXK = Number(opt('maxk') ?? 12);
const MIN = Number(opt('min') ?? 4);
const APPROVE = opt('approve');
const EXPECT = opt('expect');
const PERIOD_B = '2026-10-17';
const BASE = 6;
const CAPS = [BASE, 4, 5, null]; // null = غير مقيّد
const capKey = c => (c === null ? 'none' : String(c));
const BASEKEY = capKey(BASE);
const EPS = 1e-15;

if (!file || !existsSync(file)) { console.error('ملف A غير موجود'); process.exit(2); }
const rows = readFileSync(file, 'utf8').split('\n').filter(Boolean).map(l => JSON.parse(l));

// حارس فترة B: قبل أي شيء آخر
const inB = rows.filter(r => r.date.slice(0, 10) >= PERIOD_B).length;
if (inB) { console.error(`مرفوض: الملف يحتوي ${inB} صفاً من فترة B`); process.exit(4); }

// موافقة على البصمة قبل أي تقييم
const reportFile = file.replace(/[^/]*$/, 'data_report_A.md');
const written = existsSync(reportFile) ? /بصمة dataset: (\w+)/.exec(readFileSync(reportFile, 'utf8'))?.[1] : undefined;
const actual = createHash('sha256').update(JSON.stringify(rows)).digest('hex');
if (!APPROVE || APPROVE !== actual || APPROVE !== written) { console.error('بصمة A غير معتمدة. البصمة الحالية: ' + actual); process.exit(3); }

// تحقق زمني
let leaks = 0;
for (const r of rows) for (const m of [...r.home, ...r.away]) if (Date.parse(m.date) >= Date.parse(r.date)) leaks++;
if (leaks) { console.error(`فشل التحقق الزمني: ${leaks}`); process.exit(1); }

// مطابقة λ مع ملف التصدير (اختياري، ويُفعَّل في CI)
let expect = null;
if (EXPECT) {
  const E = JSON.parse(readFileSync(EXPECT, 'utf8'));
  if (E.fingerprint !== actual) { console.error('ملف التصدير لا يطابق بصمة A'); process.exit(5); }
  expect = new Map(E.rows.map(x => [x.id, x]));
  if (expect.size !== rows.length) { console.error('عدد صفوف التصدير لا يطابق A'); process.exit(5); }
}

const lam = (h, a) => {
  const avg = (arr, k) => Number((arr.reduce((s, m) => s + m[k], 0) / arr.length).toFixed(3));
  return { lh: (avg(h, 'gf') + avg(a, 'ga')) / 2, la: (avg(a, 'gf') + avg(h, 'ga')) / 2 };
};
const outcome = ([h, a]) => (h > a ? 0 : h === a ? 1 : 2);
const losses = (p, y) => ({
  brier: p.reduce((s, v, i) => s + (v - (i === y ? 1 : 0)) ** 2, 0),
  logloss: -Math.log(Math.max(p[y], EPS)),
});

function evaluate(subset) {
  return subset.map(r => {
    const raw = lam(r.home, r.away);
    if (expect) {
      const e = expect.get(String(r.id));
      if (!e || Math.abs(e.expH - raw.lh) > 1e-12 || Math.abs(e.expA - raw.la) > 1e-12) throw new Error(`λ غير مطابقة للتصدير لـ ${r.id}`);
    }
    const y = outcome(r.actual);
    const out = { day: r.date.slice(0, 10), byCap: {} };
    for (const cap of CAPS) {
      const lh = cap === null ? raw.lh : Math.min(cap, raw.lh);
      const la = cap === null ? raw.la : Math.min(cap, raw.la);
      const g = computeGridProbs(lh, la, { maxK: MAXK });
      if (!g) throw new Error(`احتمالات غير صالحة لـ ${r.id}`);
      const p = [g.home, g.draw, g.away].map(v => v / 100);
      if (Math.abs(p.reduce((s, v) => s + v, 0) - 1) > 1e-9) throw new Error(`مجموع 1X2 ≠ 1 لـ ${r.id}`);
      out.byCap[capKey(cap)] = losses(p, y);
    }
    return out;
  });
}

function diffCI(res, key, metric) {
  const byDay = {};
  for (const r of res) (byDay[r.day] ??= []).push(r.byCap[key][metric] - r.byCap[BASEKEY][metric]);
  const days = Object.values(byDay);
  let seed = 12345;
  const rnd = () => (seed = (seed * 48271) % 2147483647) / 2147483647;
  const boot = [];
  for (let i = 0; i < 4000; i++) {
    let s = 0, n = 0;
    for (let j = 0; j < days.length; j++) for (const v of days[Math.floor(rnd() * days.length)]) { s += v; n++; }
    boot.push(s / n);
  }
  boot.sort((a, b) => a - b);
  return [boot[100], boot[3899]];
}

function summarize(res) {
  const mean = (k, m) => res.reduce((s, r) => s + r.byCap[k][m], 0) / res.length;
  const out = {};
  for (const cap of CAPS) {
    const key = capKey(cap);
    out[key] = { n: res.length, brier: mean(key, 'brier'), logloss: mean(key, 'logloss') };
    if (key !== BASEKEY) {
      const ll = diffCI(res, key, 'logloss');
      out[key].dLogloss_vs_base6 = mean(key, 'logloss') - mean(BASEKEY, 'logloss');
      out[key].dLogloss_CI95 = ll;
      out[key].logloss_significant = ll[0] > 0 || ll[1] < 0;
      const br = diffCI(res, key, 'brier');
      out[key].dBrier_vs_base6 = mean(key, 'brier') - mean(BASEKEY, 'brier');
      out[key].dBrier_CI95 = br;
      out[key].brier_significant = br[0] > 0 || br[1] < 0;
    }
  }
  return out;
}

const sub = rs => rs.filter(r => Math.min(r.home.length, r.away.length) >= 4);
const eligible = rows.filter(r => Math.min(r.home.length, r.away.length) >= MIN);
const report = {
  note: 'الفترة A فقط. المرجع الأساسي = مسار الحفظ بسقف 6. B غير مستخدمة.',
  maxK: MAXK, minSample: MIN, baseline: BASEKEY,
  rowsA: rows.length,
  periodA_all: summarize(evaluate(eligible)),
  periodA_sample4plus: summarize(evaluate(sub(rows))),
};
const outFile = file.replace(/\.jsonl$/, '') + `.cap_study.maxk${MAXK}.json`;
writeFileSync(outFile, JSON.stringify(report, null, 2));
console.log('حُفظ في', outFile);
