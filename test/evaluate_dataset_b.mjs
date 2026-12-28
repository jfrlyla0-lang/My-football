
import { readFileSync, writeFileSync } from 'node:fs';
import { createHash } from 'node:crypto';
import { computeGridProbs } from '../ci_parity/poisson_reference.mjs';

const file = process.argv[2] || 'data/dataset_B.jsonl';
const rows = readFileSync(file, 'utf8')
  .split('\n')
  .filter(Boolean)
  .map(JSON.parse);

const CUT = '2026-10-17';
const EPS = 1e-15;
const MIN_SAMPLE = 4;
const MAX_K = 12;
const LAMBDA_CAP = 6;

if (!rows.length) {
  throw new Error('B dataset is empty');
}

// Verify that every row belongs to the sealed B period
for (const r of rows) {
  if (!r.date || r.date.slice(0, 10) < CUT) {
    throw new Error(`A row found or invalid date: ${r.id}`);
  }

  if (!Array.isArray(r.home) || !Array.isArray(r.away)) {
    throw new Error(`Invalid history arrays: ${r.id}`);
  }

  for (const m of [...r.home, ...r.away]) {
    const matchDate = Date.parse(m.date);
    const targetDate = Date.parse(r.date);

    if (!Number.isFinite(matchDate) || !Number.isFinite(targetDate)) {
      throw new Error(`Invalid match date: ${r.id}`);
    }

    if (matchDate >= targetDate) {
      throw new Error(`Temporal leakage: ${r.id}`);
    }
  }
}

// Average goals, rounded exactly like the Worker and dataset exporter
const avg = (arr, key) => {
  if (!arr.length) throw new Error(`Empty history for ${key}`);

  const values = arr.map(m => Number(m[key]));
  if (!values.every(Number.isFinite)) {
    throw new Error(`Invalid history values for ${key}`);
  }

  return Number(
    (values.reduce((sum, value) => sum + value, 0) / values.length)
      .toFixed(3)
  );
};

const eligible = rows.filter(r =>
  r.home.length >= MIN_SAMPLE &&
  r.away.length >= MIN_SAMPLE &&
  Array.isArray(r.actual) &&
  r.actual.length === 2 &&
  r.actual.every(Number.isFinite) &&
  r.actual.every(x => x >= 0)
);

if (!eligible.length) {
  throw new Error('No eligible B matches');
}

const markets = {
  '1X2': { n: 0, brier: 0, logloss: 0 },
  'Over 1.5': { n: 0, brier: 0, logloss: 0 },
  'Over 2.5': { n: 0, brier: 0, logloss: 0 },
  'Over 3.5': { n: 0, brier: 0, logloss: 0 },
  'Over 4.5': { n: 0, brier: 0, logloss: 0 },
  'BTTS': { n: 0, brier: 0, logloss: 0 }
};

function addBinary(name, probability, actual) {
  const p = Math.max(EPS, Math.min(1 - EPS, probability));
  const y = actual ? 1 : 0;
  const metric = markets[name];

  metric.n++;
  metric.brier += (p - y) ** 2;
  metric.logloss += -(y ? Math.log(p) : Math.log(1 - p));
}

for (const r of eligible) {
  const hGf = avg(r.home, 'gf');
  const hGa = avg(r.home, 'ga');
  const aGf = avg(r.away, 'gf');
  const aGa = avg(r.away, 'ga');

  const lambdaHome = Math.max(
    0,
    Math.min(LAMBDA_CAP, (hGf + aGa) / 2)
  );

  const lambdaAway = Math.max(
    0,
    Math.min(LAMBDA_CAP, (aGf + hGa) / 2)
  );

  const grid = computeGridProbs(lambdaHome, lambdaAway, {
    maxK: MAX_K
  });

  if (!grid) {
    throw new Error(`Invalid probabilities: ${r.id}`);
  }

  const [homeGoals, awayGoals] = r.actual;
  const totalGoals = homeGoals + awayGoals;

  const outcome =
    homeGoals > awayGoals ? 0 :
    homeGoals === awayGoals ? 1 : 2;

  const probabilities = [
    grid.home,
    grid.draw,
    grid.away
  ].map(x => Math.max(EPS, Math.min(1 - EPS, x / 100)));

  const oneXTwo = markets['1X2'];
  oneXTwo.n++;

  oneXTwo.brier += probabilities.reduce(
    (sum, probability, index) =>
      sum + (probability - (index === outcome ? 1 : 0)) ** 2,
    0
  );

  oneXTwo.logloss += -Math.log(probabilities[outcome]);

  addBinary('Over 1.5', grid.over15 / 100, totalGoals > 1);
  addBinary('Over 2.5', grid.over25 / 100, totalGoals > 2);
  addBinary('Over 3.5', grid.over35 / 100, totalGoals > 3);
  addBinary('Over 4.5', grid.over45 / 100, totalGoals > 4);
  addBinary(
    'BTTS',
    grid.btts / 100,
    homeGoals > 0 && awayGoals > 0
  );
}

// Convert accumulated scores to averages
for (const metric of Object.values(markets)) {
  if (!metric.n) {
    throw new Error('A market has no evaluated matches');
  }

  metric.brier /= metric.n;
  metric.logloss /= metric.n;
}

// Fingerprint of the exact B rows evaluated
const bFingerprint = createHash('sha256')
  .update(rows.map(r => JSON.stringify(r)).join('\n'))
  .digest('hex');

const report = {
  period: 'B',
  cutoff: CUT,
  datasetFingerprint: bFingerprint,
  totalRows: rows.length,
  eligibleRows: eligible.length,
  skippedRows: rows.length - eligible.length,
  minimumSample: MIN_SAMPLE,
  engine: 'poisson-v2',
  maxK: MAX_K,
  lambdaCap: LAMBDA_CAP,
  metrics: markets
};

writeFileSync(
  'dataset_B_evaluation.json',
  JSON.stringify(report, null, 2)
);

console.log(JSON.stringify(report, null, 2));
