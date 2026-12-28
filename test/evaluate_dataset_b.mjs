import { readFileSync, writeFileSync } from 'node:fs';
import { computeGridProbs } from '../ci_parity/poisson_reference.mjs';

const file = process.argv[2] || 'data/dataset_B.jsonl';
const rows = readFileSync(file, 'utf8')
  .split('\n').filter(Boolean).map(JSON.parse);

const CUT = '2026-10-17';
if (!rows.length) throw new Error('B dataset is empty');

for (const r of rows) {
  if (r.date.slice(0, 10) < CUT) throw new Error(`A row found: ${r.id}`);
  for (const m of [...r.home, ...r.away]) {
    if (Date.parse(m.date) >= Date.parse(r.date))
      throw new Error(`Temporal leakage: ${r.id}`);
  }
}

const avg = (arr, k) =>
  Number((arr.reduce((s, m) => s + m[k], 0) / arr.length).toFixed(3));

const eligible = rows.filter(r =>
  r.home?.length >= 4 && r.away?.length >= 4 &&
  Array.isArray(r.actual) && r.actual.length === 2 &&
  r.actual.every(Number.isFinite)
);

if (!eligible.length) throw new Error('No eligible B matches');

const markets = {
  '1X2': { n: 0, brier: 0, logloss: 0 },
  'Over 1.5': { n: 0, brier: 0, logloss: 0 },
  'Over 2.5': { n: 0, brier: 0, logloss: 0 },
  'Over 3.5': { n: 0, brier: 0, logloss: 0 },
  'Over 4.5': { n: 0, brier: 0, logloss: 0 },
  'BTTS': { n: 0, brier: 0, logloss: 0 }
};

const EPS = 1e-15;

function addBinary(name, probability, actual) {
  const p = Math.max(EPS, Math.min(1 - EPS, probability));
  const y = actual ? 1 : 0;
  const m = markets[name];
  m.n++;
  m.brier += (p - y) ** 2;
  m.logloss += -(y ? Math.log(p) : Math.log(1 - p));
}

for (const r of eligible) {
  const hGf = avg(r.home, 'gf');
  const hGa = avg(r.home, 'ga');
  const aGf = avg(r.away, 'gf');
  const aGa = avg(r.away, 'ga');

  const lh = Math.max(0, Math.min(6, (hGf + aGa) / 2));
  const la = Math.max(0, Math.min(6, (aGf + hGa) / 2));

  const g = computeGridProbs(lh, la, { maxK: 12 });
  if (!g) throw new Error(`Invalid probabilities: ${r.id}`);

  const [hg, ag] = r.actual;
  const total = hg + ag;
  const outcome = hg > ag ? 0 : hg === ag ? 1 : 2;
  const p = [g.home, g.draw, g.away].map(x =>
    Math.max(EPS, Math.min(1 - EPS, x / 100))
  );

  const m = markets['1X2'];
  m.n++;
  m.brier += p.reduce((s, x, i) =>
    s + (x - (i === outcome ? 1 : 0)) ** 2, 0);
  m.logloss += -Math.log(p[outcome]);

  addBinary('Over 1.5', g.over15 / 100, total > 1);
  addBinary('Over 2.5', g.over25 / 100, total > 2);
  addBinary('Over 3.5', g.over35 / 100, total > 3);
  addBinary('Over 4.5', g.over45 / 100, total > 4);
  addBinary('BTTS', g.btts / 100, hg > 0 && ag > 0);
}

for (const m of Object.values(markets)) {
  m.brier /= m.n;
  m.logloss /= m.n;
}

const report = {
  period: 'B',
  cutoff: CUT,
  totalRows: rows.length,
  eligibleRows: eligible.length,
  skippedRows: rows.length - eligible.length,
  engine: 'poisson-v2',
  maxK: 12,
  lambdaCap: 6,
  metrics: markets
};

writeFileSync('dataset_B_evaluation.json',
  JSON.stringify(report, null, 2));

console.log(JSON.stringify(report, null, 2));
