import fs from 'node:fs/promises';
import path from 'node:path';
import { computeGridProbs } from '../ci_parity/poisson_reference.mjs';

const LEAGUES = new Set([
  'uefa.champions', 'uefa.europa', 'afc.champions',
  'eng.1', 'eng.2', 'esp.1', 'ita.1', 'ger.1', 'fra.1',
  'por.1', 'ned.1', 'tur.1', 'ksa.1', 'sco.1', 'bel.1',
  'caf.nations'
]);

const K = 20;
const HOME_ADVANTAGE = 100;
const ELO_COEFFICIENT = 0.44;
const GAP_MS = 3 * 60 * 60 * 1000;
const MIN_SAMPLE = 4;
const LAST_N = 10;
const MAX_K = 12;
const LAMBDA_CAP = 6;
const EPS = 1e-15;

function scoreValue(value) {
  const raw = value && typeof value === 'object'
    ? (value.value ?? value.displayValue ?? value.score)
    : value;
  if (raw === null || raw === undefined || raw === '') return null;
  const n = Number(raw);
  return Number.isInteger(n) && n >= 0 ? n : null;
}

function parseFinishedEvent(event, leagueFromFile = '') {
  const comp = event?.competitions?.[0];
  const competitors = comp?.competitors ?? [];
  const home = competitors.find(x => x.homeAway === 'home');
  const away = competitors.find(x => x.homeAway === 'away');
  const status = comp?.status?.type?.name ?? event?.status?.type?.name ?? '';
  const league = event?.league?.slug ?? leagueFromFile;

  if (!['STATUS_FULL_TIME', 'STATUS_FINAL'].includes(status)) return null;
  if (!LEAGUES.has(league) || !event?.id || !event?.date || !home || !away) return null;

  const homeId = String(home.team?.id ?? home.id ?? '');
  const awayId = String(away.team?.id ?? away.id ?? '');
  const homeGoals = scoreValue(home.score);
  const awayGoals = scoreValue(away.score);
  const timestamp = Date.parse(event.date);

  if (!homeId || !awayId || homeId === awayId ||
      homeGoals === null || awayGoals === null ||
      !Number.isFinite(timestamp)) return null;

  return {
    id: String(event.id), date: event.date, timestamp, league,
    homeId, awayId, homeGoals, awayGoals
  };
}

async function loadEvents(rawDir) {
  const files = (await fs.readdir(rawDir))
    .filter(name => name.endsWith('.json'));
  const unique = new Map();
  let parsedFiles = 0;

  for (const name of files) {
    let record;
    try {
      record = JSON.parse(await fs.readFile(path.join(rawDir, name), 'utf8'));
    } catch {
      continue;
    }

    if (typeof record?.body !== 'string') continue;

    let body;
    try {
      body = JSON.parse(record.body);
    } catch {
      continue;
    }

    if (!Array.isArray(body?.events)) continue;
    parsedFiles++;

    // league.slug موجود عادة داخل الحدث. اسم الدوري من URL احتياطي.
    const match = String(record.url ?? '').match(/\/soccer\/([^/]+)\//);
    const leagueFromFile = match?.[1] ?? '';

    for (const raw of body.events) {
      const event = parseFinishedEvent(raw, leagueFromFile);
      if (!event) continue;

      const previous = unique.get(event.id);
      if (!previous || event.timestamp < previous.timestamp) {
        unique.set(event.id, event);
      }
    }
  }

  const events = [...unique.values()].sort(
    (a, b) => a.timestamp - b.timestamp || a.id.localeCompare(b.id)
  );

  return { events, rawFiles: files.length, parsedFiles };
}

function expectedHome(homeRating, awayRating) {
  return 1 / (
    1 + 10 ** ((awayRating - (homeRating + HOME_ADVANTAGE)) / 400)
  );
}

function applyEvent(ratings, event) {
  const rh = Number(ratings[event.homeId] ?? 1500);
  const ra = Number(ratings[event.awayId] ?? 1500);

  const expected = expectedHome(rh, ra);
  const actual = event.homeGoals > event.awayGoals ? 1
    : event.homeGoals < event.awayGoals ? 0 : 0.5;
  const delta = K * (actual - expected);

  ratings[event.homeId] = Number((rh + delta).toFixed(6));
  ratings[event.awayId] = Number((ra - delta).toFixed(6));
}

function average(matches, key) {
  return Number((
    matches.reduce((sum, item) => sum + Number(item[key]), 0) /
    matches.length
  ).toFixed(3));
}

function getLambdas(row) {
  const home = row.home.slice(0, LAST_N);
  const away = row.away.slice(0, LAST_N);

  const homeLambda = Math.min(LAMBDA_CAP, Math.max(
    0, (average(home, 'gf') + average(away, 'ga')) / 2
  ));
  const awayLambda = Math.min(LAMBDA_CAP, Math.max(
    0, (average(away, 'gf') + average(home, 'ga')) / 2
  ));

  return { homeLambda, awayLambda };
}

function getProbabilities(homeLambda, awayLambda) {
  const result = computeGridProbs(homeLambda, awayLambda, { maxK: MAX_K });
  if (!result) return null;

  const values = [result.home, result.draw, result.away].map(x => x / 100);
  const total = values.reduce((a, b) => a + b, 0);
  return values.map(x => x / total);
}

function getActualIndex(row) {
  if (row.actual[0] > row.actual[1]) return 0;
  if (row.actual[0] === row.actual[1]) return 1;
  return 2;
}

function metrics(rows, key) {
  if (!rows.length) return { n: 0 };

  let brier = 0;
  let logloss = 0;
  let correct = 0;

  for (const row of rows) {
    const p = row[key];
    const y = row.actualIndex;

    brier += p.reduce(
      (sum, value, i) => sum + (value - (i === y ? 1 : 0)) ** 2,
      0
    );
    logloss -= Math.log(Math.max(p[y], EPS));

    const predicted = p.indexOf(Math.max(...p));
    if (predicted === y) correct++;
  }

  return {
    n: rows.length,
    brier: Number((brier / rows.length).toFixed(8)),
    logloss: Number((logloss / rows.length).toFixed(8)),
    accuracy: Number((100 * correct / rows.length).toFixed(4))
  };
}

function makeFolds(rows) {
  const dates = [...new Set(rows.map(r => r.date.slice(0, 10)))].sort();
  const firstTestDateIndex = Math.floor(dates.length * 0.5);
  const testDates = dates.slice(firstTestDateIndex);
  const folds = [];

  for (let i = 0; i < 5; i++) {
    const start = Math.floor(i * testDates.length / 5);
    const end = Math.floor((i + 1) * testDates.length / 5);
    const windowDates = testDates.slice(start, end);
    if (!windowDates.length) continue;

    folds.push({
      fold: i + 1,
      from: windowDates[0],
      to: windowDates[windowDates.length - 1],
      rows: rows.filter(r => {
        const date = r.date.slice(0, 10);
        return date >= windowDates[0] && date <= windowDates[windowDates.length - 1];
      })
    });
  }

  return folds;
}

async function main() {
  const [datasetPath, rawDir] = process.argv.slice(2);
  if (!datasetPath || !rawDir) {
    throw new Error(
      'Usage: node test/evaluate_elo_rolling.mjs <dataset.jsonl> <raw-directory>'
    );
  }

  const lines = (await fs.readFile(datasetPath, 'utf8'))
    .split(/\r?\n/).filter(Boolean);
  const dataset = lines.map(line => JSON.parse(line));

  const { events, rawFiles, parsedFiles } = await loadEvents(rawDir);
  if (!events.length) throw new Error('No eligible historical Elo events found.');

  const ratings = {};
  const evaluated = [];
  let eventIndex = 0;
  let targetsWithRatings = 0;
  let skippedSample = 0;
  let skippedMissingEloEvent = 0;

  const orderedTargets = [...dataset].sort(
    (a, b) => Date.parse(a.date) - Date.parse(b.date) ||
      String(a.id).localeCompare(String(b.id))
  );

  for (const row of orderedTargets) {
    const targetTime = Date.parse(row.date);
    if (!Number.isFinite(targetTime)) continue;

    const cutoff = targetTime - GAP_MS;

    // لا نستخدم أي مباراة انتهت بعد 3 ساعات قبل موعد المباراة المستهدفة.
    while (eventIndex < events.length && events[eventIndex].timestamp <= cutoff) {
      applyEvent(ratings, events[eventIndex]);
      eventIndex++;
    }

    if (!Array.isArray(row.home) || !Array.isArray(row.away) ||
        row.home.length < MIN_SAMPLE || row.away.length < MIN_SAMPLE) {
      skippedSample++;
      continue;
    }

    const homeId = String(row.home[0]?.teamId ?? '');
    const awayId = String(row.away[0]?.teamId ?? '');

    // dataset الحالي لا يخزن teamId داخل history؛ نستخرج الفريقين
    // من أحداث المباراة المستهدفة ضمن الأرشيف.
    const targetEvent = events.find(e => e.id === String(row.id));
    if (!targetEvent) {
      skippedMissingEloEvent++;
      continue;
    }

    const hId = targetEvent.homeId;
    const aId = targetEvent.awayId;
    const homeRating = Number(ratings[hId] ?? 1500);
    const awayRating = Number(ratings[aId] ?? 1500);

    const { homeLambda, awayLambda } = getLambdas(row);
    const poisson = getProbabilities(homeLambda, awayLambda);

    const difference = homeRating + HOME_ADVANTAGE - awayRating;
    const factor = Math.exp(ELO_COEFFICIENT * difference / 400);

    const eloHomeLambda = Math.min(LAMBDA_CAP, Math.max(0, homeLambda * factor));
    const eloAwayLambda = Math.min(LAMBDA_CAP, Math.max(0, awayLambda / factor));
    const elo = getProbabilities(eloHomeLambda, eloAwayLambda);

    if (!poisson || !elo) continue;

    evaluated.push({
      id: String(row.id),
      date: row.date,
      actualIndex: getActualIndex(row),
      poisson,
      elo,
      homeRating: Number(homeRating.toFixed(3)),
      awayRating: Number(awayRating.toFixed(3))
    });
    targetsWithRatings++;
  }

  const folds = makeFolds(evaluated);
  const pooled = folds.flatMap(f => f.rows);
  const foldResults = folds.map(f => ({
    fold: f.fold,
    testingPeriod: { from: f.from, to: f.to },
    testingMatches: f.rows.length,
    poisson: metrics(f.rows, 'poisson'),
    elo: metrics(f.rows, 'elo')
  }));

  const report = {
    status: 'completed',
    method: 'Chronological Elo reconstruction; no calibration',
    rules: {
      leagues: [...LEAGUES],
      eloK: K,
      homeAdvantage: HOME_ADVANTAGE,
      predictionCoefficient: ELO_COEFFICIENT,
      historyGapHours: 3,
      lastN: LAST_N,
      minimumSample: MIN_SAMPLE,
      maxK: MAX_K,
      lambdaCap: LAMBDA_CAP,
      initialRating: 1500,
      eloEvents: 'STATUS_FULL_TIME and STATUS_FINAL only',
      noLookAhead: true
    },
    coverage: {
      datasetRows: dataset.length,
      rawFiles: rawFiles,
      parsedScheduleFiles: parsedFiles,
      eligibleEloEvents: events.length,
      eventsUsedBeforeLastTarget: eventIndex,
      targetsWithRatings,
      skippedSample,
      skippedMissingEloEvent
    },
    pooled: {
      n: pooled.length,
      poisson: metrics(pooled, 'poisson'),
      elo: metrics(pooled, 'elo')
    },
    folds: foldResults,
    notes: [
      'The test compares raw Poisson and raw Poisson+Elo on identical held-out fixtures.',
      'No calibration parameter is fitted or changed.',
      'Elo events are restricted to the exact 16 leagues used by scripts/update-elo-ratings.mjs.',
      'Ratings start at 1500 and are reconstructed chronologically from the archived schedule events.'
    ]
  };

  const output = 'elo_rolling_evaluation_report.json';
  await fs.writeFile(output, JSON.stringify(report, null, 2) + '\n');

  console.log(JSON.stringify({
    output,
    coverage: report.coverage,
    pooled: report.pooled,
    folds: report.folds
  }, null, 2));
}

main().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
