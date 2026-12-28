import { readFileSync, writeFileSync } from 'node:fs';
import { createHash } from 'node:crypto';
import { computeGridProbs } from '../ci_parity/poisson_reference.mjs';

const [aPath, bPath] = process.argv.slice(2);
if (!aPath || !bPath) {
  throw new Error('Usage: node test/calibrate_1x2_ab.mjs A.jsonl B.jsonl');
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

if (fingerprint(A) !== EXPECTED_A) {
  throw new Error('Dataset A fingerprint mismatch');
}
if (fingerprint(B) !== EXPECTED_B) {
  throw new Error('Dataset B fingerprint mismatch');
}

function validate(rows, period) {
  for (const r of rows) {
    if (!r.date || !Array.isArray(r.home) || !Array.isArray(r.away)) {
      throw new Error(`Invalid row: ${r.id}`);
    }

    const targetDate = Date.parse(r.date);
    if (!Number.isFinite(targetDate)) {
      throw new Error(`Invalid date: ${r.id}`);
    }

    const day = r.date.slice(0, 10);
    if (period === 'A' && day >= CUT) {
      throw new Error(`B data found in A: ${r.id}`);
    }
    if (period === 'B' && day < CUT) {
      throw new Error(`A data found in B: ${r.id}`);
    }

    for (const m of [...r.home, ...r.away]) {
      const matchDate = Date.parse(m.date);
      if (!Number.isFinite(matchDate) || matchDate >= targetDate) {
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

  return values.reduce((s, x) => s + x, 0) / values.length;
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

  const grid = computeGridProbs(lambdaHome, lambdaAway, {
    maxK: MAX_K
  });

  if (!grid) throw new Error(`Invalid grid: ${r.id}`);

  const p = [grid.home, grid.draw, grid.away]
    .map(x => Math.max(EPS, x / 100));

  const total = p.reduce((s, x) => s + x, 0);
  return p.map(x => x / total);
}

function outcome(r) {
  const [h, a] = r.actual;
  return h > a ? 0 : h === a ? 1 : 2;
}

const trainRows = train.map(r => ({
  p: predict(r),
  y: outcome(r)
}));

const testRows = test.map(r => ({
  p: predict(r),
  y: outcome(r)
}));

function softmaxTemperature(probabilities, beta) {
  const logits = probabilities.map(p => beta * Math.log(
    Math.max(EPS, p)
  ));

  const maxLogit = Math.max(...logits);
  const exps = logits.map(x => Math.exp(x - maxLogit));
  const sum = exps.reduce((s, x) => s + x, 0);

  return exps.map(x => x / sum);
}

function trainLoss(beta) {
  let loss = 0;

  for (const row of trainRows) {
    const p = softmaxTemperature(row.p, beta);
    loss -= Math.log(Math.max(EPS, p[row.y]));
  }

  return loss / trainRows.length;
}

// Golden-section search: fit beta using A only.
function fitTemperature() {
  let left = 0.05;
  let right = 5;
  const ratio = (Math.sqrt(5) - 1) / 2;

  let x1 = right - ratio * (right - left);
  let x2 = left + ratio * (right - left);
  let f1 = trainLoss(x1);
  let f2 = trainLoss(x2);

  for (let i = 0; i < 200; i++) {
    if (f1 < f2) {
      right = x2;
      x2 = x1;
      f2 = f1;
      x1 = right - ratio * (right - left);
      f1 = trainLoss(x1);
    } else {
      left = x1;
      x1 = x2;
      f1 = f2;
      x2 = left + ratio * (right - left);
      f2 = trainLoss(x2);
    }
  }

  return (left + right) / 2;
}

function evaluate(rows, transform) {
  let brier = 0;
  let logloss = 0;

  for (const row of rows) {
    const p = transform(row.p);

    if (
      p.length !== 3 ||
      p.some(x => !Number.isFinite(x) || x < 0) ||
      Math.abs(p.reduce((s, x) => s + x, 0) - 1) > 1e-9
    ) {
      throw new Error('Invalid calibrated 1X2 probabilities');
    }

    for (let i = 0; i < 3; i++) {
      brier += (p[i] - (row.y === i ? 1 : 0)) ** 2;
    }

    logloss -= Math.log(Math.max(EPS, p[row.y]));
  }

  return {
    n: rows.length,
    brier: brier / rows.length,
    logloss: logloss / rows.length
  };
}

const beta = fitTemperature();

const prevalence = [0, 0, 0];
for (const row of trainRows) prevalence[row.y]++;

for (let i = 0; i < 3; i++) {
  prevalence[i] /= trainRows.length;
}

const raw = evaluate(testRows, p => p);
const calibrated = evaluate(
  testRows,
  p => softmaxTemperature(p, beta)
);
const baselineFromA = evaluate(testRows, () => prevalence);

const report = {
  status: 'completed',
  method: '1X2 Temperature Scaling',
  calibrationTraining: 'A only',
  finalEvaluation: 'B only',
  cutoff: CUT,
  fingerprints: {
    A: fingerprint(A),
    B: fingerprint(B)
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
  beta,
  trainingLogLoss: trainLoss(beta),
  baselineFromA: {
    home: prevalence[0],
    draw: prevalence[1],
    away: prevalence[2]
  },
  B_results: {
    raw,
    calibrated,
    baselineFromA
  }
};

writeFileSync(
  'calibration_1x2_A_evaluation_B.json',
  JSON.stringify(report, null, 2)
);

console.log(JSON.stringify(report, null, 2));
