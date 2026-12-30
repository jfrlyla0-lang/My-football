import { readFileSync, writeFileSync } from 'node:fs';
import { computeGridProbs } from '../ci_parity/poisson_reference.mjs';

const [inputPath] = process.argv.slice(2);
if (!inputPath) {
  throw new Error('Usage: node test/calibrate_1x2_rolling.mjs dataset.jsonl');
}

const MIN_SAMPLE = 4;
const MAX_K = 12;
const LAMBDA_CAP = 6;
const EPS = 1e-12;
const FOLDS = 5;
const MIN_TRAIN = 150;
const MIN_TEST = 50;

const rows = readFileSync(inputPath, 'utf8')
  .split('\n')
  .filter(Boolean)
  .map(JSON.parse);

if (rows.length === 0) throw new Error('Empty dataset');

function dateOf(r) {
  const t = Date.parse(r.date);
  if (!Number.isFinite(t)) throw new Error(`Invalid date: ${r.id}`);
  return t;
}

for (const r of rows) {
  const targetDate = dateOf(r);

  if (!Array.isArray(r.home) || !Array.isArray(r.away)) {
    throw new Error(`Invalid history: ${r.id}`);
  }

  for (const m of [...r.home, ...r.away]) {
    const historyDate = Date.parse(m.date);
    if (!Number.isFinite(historyDate) || historyDate >= targetDate) {
      throw new Error(`Temporal leakage: ${r.id}`);
    }
  }
}

rows.sort((a, b) => dateOf(a) - dateOf(b));

function avg(arr, key) {
  if (!arr.length) throw new Error(`Empty history: ${key}`);
  const values = arr.map(m => Number(m[key]));
  if (!values.every(Number.isFinite)) {
    throw new Error(`Invalid values: ${key}`);
  }
  return values.reduce((s, x) => s + x, 0) / values.length;
}

function eligible(r) {
  return r.home.length >= MIN_SAMPLE &&
    r.away.length >= MIN_SAMPLE &&
    Array.isArray(r.actual) &&
    r.actual.length === 2 &&
    r.actual.every(x => Number.isFinite(x) && x >= 0);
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
  const sum = p.reduce((s, x) => s + x, 0);
  return p.map(x => x / sum);
}

function outcome(r) {
  const [h, a] = r.actual;
  return h > a ? 0 : h === a ? 1 : 2;
}

function softmaxTemperature(p, beta) {
  const logits = p.map(x => beta * Math.log(Math.max(EPS, x)));
  const max = Math.max(...logits);
  const exps = logits.map(x => Math.exp(x - max));
  const sum = exps.reduce((s, x) => s + x, 0);
  return exps.map(x => x / sum);
}

function evaluate(data, transform) {
  let brier = 0;
  let logloss = 0;

  for (const row of data) {
    const p = transform(row.p);

    if (p.length !== 3 ||
        p.some(x => !Number.isFinite(x) || x < 0) ||
        Math.abs(p.reduce((s, x) => s + x, 0) - 1) > 1e-9) {
      throw new Error('Invalid probabilities');
    }

    for (let i = 0; i < 3; i++) {
      brier += (p[i] - (row.y === i ? 1 : 0)) ** 2;
    }
    logloss -= Math.log(Math.max(EPS, p[row.y]));
  }

  return {
    n: data.length,
    brier: brier / data.length,
    logloss: logloss / data.length
  };
}

function fitBeta(train) {
  function loss(beta) {
    let total = 0;
    for (const row of train) {
      const p = softmaxTemperature(row.p, beta);
      total -= Math.log(Math.max(EPS, p[row.y]));
    }
    return total / train.length;
  }

  let left = 0.05;
  let right = 5;
  const ratio = (Math.sqrt(5) - 1) / 2;
  let x1 = right - ratio * (right - left);
  let x2 = left + ratio * (right - left);
  let f1 = loss(x1);
  let f2 = loss(x2);

  for (let i = 0; i < 200; i++) {
    if (f1 < f2) {
      right = x2;
      x2 = x1;
      f2 = f1;
      x1 = right - ratio * (right - left);
      f1 = loss(x1);
    } else {
      left = x1;
      x1 = x2;
      f1 = f2;
      x2 = left + ratio * (right - left);
      f2 = loss(x2);
    }
  }

  return (left + right) / 2;
}

const eligibleRows = rows.filter(eligible);
const uniqueDates = [...new Set(eligibleRows.map(r => r.date.slice(0, 10)))]
  .sort();

const initialDates = Math.floor(uniqueDates.length * 0.5);
const remainingDates = uniqueDates.length - initialDates;
const foldSize = Math.floor(remainingDates / FOLDS);

if (eligibleRows.length < MIN_TRAIN + MIN_TEST ||
    initialDates < 2 || foldSize < 1) {
  throw new Error('Not enough chronological data for rolling evaluation');
}

const folds = [];
const pooledRaw = [];
const pooledCalibrated = [];

for (let i = 0; i < FOLDS; i++) {
  const startIndex = initialDates + i * foldSize;
  const endIndex = i === FOLDS - 1
    ? uniqueDates.length
    : Math.min(uniqueDates.length, startIndex + foldSize);

  const testDates = new Set(uniqueDates.slice(startIndex, endIndex));
  if (!testDates.size) continue;

  const firstTestDate = uniqueDates[startIndex];

  const trainRows = eligibleRows
    .filter(r => r.date.slice(0, 10) < firstTestDate)
    .map(r => ({ p: predict(r), y: outcome(r) }));

  const testRows = eligibleRows
    .filter(r => testDates.has(r.date.slice(0, 10)))
    .map(r => ({ p: predict(r), y: outcome(r) }));

  if (trainRows.length < MIN_TRAIN || testRows.length < MIN_TEST) {
    throw new Error(
      `Fold ${i + 1} too small: train=${trainRows.length}, test=${testRows.length}`
    );
  }

  const beta = fitBeta(trainRows);

  const raw = evaluate(testRows, p => p);
  const calibrated = evaluate(
    testRows,
    p => softmaxTemperature(p, beta)
  );

  pooledRaw.push(...testRows);
  pooledCalibrated.push(...testRows.map(row => ({
    p: softmaxTemperature(row.p, beta),
    y: row.y
  })));

  folds.push({
    fold: i + 1,
    trainingPeriod: {
      from: uniqueDates[0],
      to: uniqueDates[startIndex - 1]
    },
    testingPeriod: {
      from: uniqueDates[startIndex],
      to: uniqueDates[endIndex - 1]
    },
    trainingMatches: trainRows.length,
    testingMatches: testRows.length,
    beta,
    raw,
    calibrated
  });
}

function evaluatePrepared(data) {
  return evaluate(data, p => p);
}

const report = {
  status: 'completed',
  method: 'Expanding-window Rolling 1X2 Temperature Scaling',
  trainingRule: 'Past data only; expanding training window',
  evaluationRule: 'Each test period is later than its training period',
  engine: 'poisson-v2',
  folds: folds.length,
  totalRows: rows.length,
  eligibleRows: eligibleRows.length,
  pooledTestingMatches: pooledRaw.length,
  pooledRaw: evaluatePrepared(pooledRaw),
  pooledCalibrated: evaluatePrepared(pooledCalibrated),
  foldResults: folds
};

writeFileSync(
  'calibration_1x2_rolling_report.json',
  JSON.stringify(report, null, 2)
);

console.log(JSON.stringify(report, null, 2));
