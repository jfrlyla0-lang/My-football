import { readFileSync, writeFileSync } from 'node:fs';
import { createHash } from 'node:crypto';
import { computeGridProbs } from '../ci_parity/poisson_reference.mjs';

const [aPath, bPath] = process.argv.slice(2);
if (!aPath || !bPath) {
  throw new Error('Usage: node test/calibrate_and_evaluate_ab.mjs A.jsonl B.jsonl');
}

const CUT = '2026-10-17';
const EXPECTED_A = '05c60d9de92e05375e2b2d5c5cfbd24b572341281afd8ae1f6b6319ded77693d';
const EXPECTED_B = '09ad838fb9fa97a5f91de2c7db5f6ec3d0abb4a7a4758b7e2c357c9409411813';
const MIN_SAMPLE = 4;
const MAX_K = 12;
const LAMBDA_CAP = 6;
const EPS = 1e-12;

function load(path) {
  return readFileSync(path, 'utf8')
    .split('\n')
    .filter(Boolean)
    .map(JSON.parse);
}

const A = load(aPath);
const B = load(bPath);

const fingerprint = rows =>
  createHash('sha256').update(JSON.stringify(rows)).digest('hex');

const fpA = fingerprint(A);
const fpB = fingerprint(B);

if (fpA !== EXPECTED_A) {
  throw new Error(`A fingerprint mismatch: ${fpA}`);
}
if (fpB !== EXPECTED_B) {
  throw new Error(`B fingerprint mismatch: ${fpB}`);
}

function validate(rows, period) {
  for (const r of rows) {
    if (!r.date || !Array.isArray(r.home) || !Array.isArray(r.away)) {
      throw new Error(`Invalid row: ${r.id}`);
    }

    const date = Date.parse(r.date);
    if (!Number.isFinite(date)) {
      throw new Error(`Invalid target date: ${r.id}`);
    }

    const day = r.date.slice(0, 10);
    if (period === 'A' && day >= CUT) {
      throw new Error(`B row found inside A: ${r.id}`);
    }
    if (period === 'B' && day < CUT) {
      throw new Error(`A row found inside B: ${r.id}`);
    }

    for (const m of [...r.home, ...r.away]) {
      const matchDate = Date.parse(m.date);
      if (!Number.isFinite(matchDate) || matchDate >= date) {
        throw new Error(`Temporal leakage: ${r.id}`);
      }
    }
  }
}

validate(A, 'A');
validate(B, 'B');

function avg(arr, key) {
  if (!arr.length) throw new Error(`Empty history: ${key}`);

  const values = arr.map(m => Number(m[key]));
  if (!values.every(Number.isFinite)) {
    throw new Error(`Invalid values: ${key}`);
  }

  return Number(
    (values.reduce((s, x) => s + x, 0) / values.length).toFixed(3)
  );
}

function eligible(rows) {
  return rows.filter(r =>
    r.home.length >= MIN_SAMPLE &&
    r.away.length >= MIN_SAMPLE &&
    Array.isArray(r.actual) &&
    r.actual.length === 2 &&
    r.actual.every(x => Number.isFinite(x) && x >= 0)
  );
}

const train = eligible(A);
const test = eligible(B);

if (!train.length || !test.length) {
  throw new Error('No eligible rows');
}

function predict(r) {
  const hGf = avg(r.home, 'gf');
  const hGa = avg(r.home, 'ga');
  const aGf = avg(r.away, 'gf');
  const aGa = avg(r.away, 'ga');

  const lambdaHome = Math.max(
    0, Math.min(LAMBDA_CAP, (hGf + aGa) / 2)
  );

  const lambdaAway = Math.max(
    0, Math.min(LAMBDA_CAP, (aGf + hGa) / 2)
  );

  const g = computeGridProbs(lambdaHome, lambdaAway, {
    maxK: MAX_K
  });

  if (!g) throw new Error(`Invalid grid: ${r.id}`);

  return {
    'Home win': g.home / 100,
    'Draw': g.draw / 100,
    'Away win': g.away / 100,
    'Over 1.5': g.over15 / 100,
    'Over 2.5': g.over25 / 100,
    'Over 3.5': g.over35 / 100,
    'Over 4.5': g.over45 / 100,
    'BTTS': g.btts / 100
  };
}

function actuals(r) {
  const [h, a] = r.actual;
  const total = h + a;

  return {
    'Home win': h > a ? 1 : 0,
    'Draw': h === a ? 1 : 0,
    'Away win': h < a ? 1 : 0,
    'Over 1.5': total > 1 ? 1 : 0,
    'Over 2.5': total > 2 ? 1 : 0,
    'Over 3.5': total > 3 ? 1 : 0,
    'Over 4.5': total > 4 ? 1 : 0,
    'BTTS': h > 0 && a > 0 ? 1 : 0
  };
}

const trainRows = train.map(r => ({
  pred: predict(r),
  actual: actuals(r)
}));

const testRows = test.map(r => ({
  pred: predict(r),
  actual: actuals(r)
}));

const binaryMarkets = [
  'Over 1.5',
  'Over 2.5',
  'Over 3.5',
  'Over 4.5',
  'BTTS'
];

const logit = p => {
  const q = Math.max(EPS, Math.min(1 - EPS, p));
  return Math.log(q / (1 - q));
};

const sigmoid = x =>
  1 / (1 + Math.exp(-Math.max(-30, Math.min(30, x))));

function fitPlatt(samples) {
  let a = 0;
  let b = 1;

  // Small L2 regularization prevents unstable coefficients.
  const regularization = 1e-4;

  function loss(intercept, slope) {
    let value = regularization *
      (intercept * intercept + (slope - 1) ** 2);

    for (const s of samples) {
      const q = Math.max(
        EPS,
        Math.min(1 - EPS, sigmoid(intercept + slope * logit(s.p)))
      );
      value -= s.y * Math.log(q) +
        (1 - s.y) * Math.log(1 - q);
    }
    return value;
  }

  for (let iter = 0; iter < 150; iter++) {
    let g0 = 2 * regularization * a;
    let g1 = 2 * regularization * (b - 1);
    let h00 = 2 * regularization;
    let h01 = 0;
    let h11 = 2 * regularization;

    for (const s of samples) {
      const x = logit(s.p);
      const q = sigmoid(a + b * x);
      const w = Math.max(EPS, q * (1 - q));

      g0 += q - s.y;
      g1 += (q - s.y) * x;
      h00 += w;
      h01 += w * x;
      h11 += w * x * x;
    }

    const det = h00 * h11 - h01 * h01;
    if (!Number.isFinite(det) || det <= 1e-14) break;

    const da = (h11 * g0 - h01 * g1) / det;
    const db = (-h01 * g0 + h00 * g1) / det;

    const oldLoss = loss(a, b);
    let scale = 1;
    let accepted = false;

    for (let attempt = 0; attempt < 20; attempt++) {
      const na = a - scale * da;
      const nb = b - scale * db;

      if (
        Number.isFinite(na) &&
        Number.isFinite(nb) &&
        loss(na, nb) <= oldLoss
      ) {
        a = na;
        b = nb;
        accepted = true;
        break;
      }
      scale *= 0.5;
    }

    if (!accepted) break;
    if (scale * (Math.abs(da) + Math.abs(db)) < 1e-8) break;
  }

  return { intercept: a, slope: b };
}

function score(rows, market, transform) {
  let brier = 0;
  let logloss = 0;

  for (const row of rows) {
    const p = Math.max(
      EPS,
      Math.min(1 - EPS, transform(row.pred[market]))
    );
    const y = row.actual[market];

    brier += (p - y) ** 2;
    logloss -= y ? Math.log(p) : Math.log(1 - p);
  }

  return {
    n: rows.length,
    brier: brier / rows.length,
    logloss: logloss / rows.length
  };
}

const results = {};
const calibrators = {};

for (const market of binaryMarkets) {
  const samples = trainRows.map(row => ({
    p: row.pred[market],
    y: row.actual[market]
  }));

  const prevalence =
    samples.reduce((s, x) => s + x.y, 0) / samples.length;

  const params = fitPlatt(samples);
  calibrators[market] = params;

  const calibrated = p =>
    sigmoid(params.intercept + params.slope * logit(p));

  results[market] = {
    raw: score(testRows, market, p => p),
    calibrated: score(testRows, market, calibrated),
    baselineFromA: score(testRows, market, () => prevalence),
    trainedOnA: {
      prevalence,
      intercept: params.intercept,
      slope: params.slope
    }
  };
}

let oneBrier = 0;
let oneLogloss = 0;

for (const row of testRows) {
  const keys = ['Home win', 'Draw', 'Away win'];
  const probabilities = keys.map(k => row.pred[k]);
  const actual = keys.map(k => row.actual[k]);
  const outcome = actual.indexOf(1);

  oneBrier += probabilities.reduce(
    (sum, p, i) => sum + (p - actual[i]) ** 2,
    0
  );

  oneLogloss -= Math.log(
    Math.max(EPS, probabilities[outcome])
  );
}

const report = {
  status: 'completed',
  calibrationTraining: 'A only',
  finalEvaluation: 'B only',
  cutoff: CUT,
  fingerprints: {
    A: fpA,
    B: fpB
  },
  rows: {
    A_total: A.length,
    A_eligible: train.length,
    B_total: B.length,
    B_eligible: test.length
  },
  engine: 'poisson-v2',
  maxK: MAX_K,
  lambdaCap: LAMBDA_CAP,
  method: 'Regularized Platt logistic calibration',
  markets: results,
  '1X2_unchanged': {
    n: testRows.length,
    brier: oneBrier / testRows.length,
    logloss: oneLogloss / testRows.length
  },
  calibrators
};

writeFileSync(
  'calibration_A_evaluation_B.json',
  JSON.stringify(report, null, 2)
);

console.log(JSON.stringify(report, null, 2));
