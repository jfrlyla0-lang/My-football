import fs from 'node:fs/promises';

const FILE = 'data/elo-ratings.json';
const ESPN = 'https://site.api.espn.com/apis/site/v2/sports/soccer';

const LEAGUES = [
  'uefa.champions', 'uefa.europa', 'afc.champions',
  'eng.1', 'eng.2', 'esp.1', 'ita.1', 'ger.1', 'fra.1',
  'por.1', 'ned.1', 'tur.1', 'ksa.1', 'sco.1', 'bel.1', 'caf.nations'
];

const K = 20;
const HOME_ADVANTAGE = 100;
const CONCURRENCY = 6;
const MAX_ATTEMPTS = 4;

const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));

function utcDate(d) {
  return d.toISOString().slice(0, 10).replaceAll('-', '');
}

async function fetchJson(url) {
  let lastError;

  for (let attempt = 0; attempt < MAX_ATTEMPTS; attempt++) {
    try {
      const response = await fetch(url, {
        headers: { accept: 'application/json' },
        signal: AbortSignal.timeout(15000)
      });

      if (!response.ok) {
        const body = (await response.text()).slice(0, 300);
        throw new Error(`HTTP ${response.status}: ${url}; ${body}`);
      }

      return await response.json();
    } catch (error) {
      lastError = error;
      if (attempt < MAX_ATTEMPTS - 1) {
        await sleep(700 * (attempt + 1));
      }
    }
  }

  throw lastError;
}

async function mapLimit(items, limit, worker) {
  const output = new Array(items.length);
  let next = 0;

  const runners = Array.from(
    { length: Math.min(limit, items.length) },
    async () => {
      while (true) {
        const index = next++;
        if (index >= items.length) return;
        output[index] = await worker(items[index], index);
      }
    }
  );

  await Promise.all(runners);
  return output;
}

function readScore(value) {
  const raw = value && typeof value === 'object'
    ? (value.value ?? value.displayValue ?? value.score)
    : value;

  if (raw === null || raw === undefined || raw === '') return null;

  const n = Number(raw);
  return Number.isInteger(n) && n >= 0 ? n : null;
}

function parseEvent(event, league) {
  const comp = event?.competitions?.[0];
  const competitors = comp?.competitors ?? [];

  const home = competitors.find(x => x.homeAway === 'home');
  const away = competitors.find(x => x.homeAway === 'away');

  const status = comp?.status?.type?.name ?? event?.status?.type?.name ?? '';

  if (!['STATUS_FULL_TIME', 'STATUS_FINAL'].includes(status)) return null;
  if (!event?.id || !event?.date || !home || !away) return null;

  const homeId = String(home.team?.id ?? home.id ?? '');
  const awayId = String(away.team?.id ?? away.id ?? '');

  const homeGoals = readScore(home.score);
  const awayGoals = readScore(away.score);
  const timestamp = Date.parse(event.date);

  if (
    !homeId || !awayId || homeId === awayId ||
    homeGoals === null || awayGoals === null ||
    !Number.isFinite(timestamp)
  ) return null;

  return {
    id: String(event.id),
    date: event.date,
    timestamp,
    league,
    homeId,
    awayId,
    homeName: home.team?.displayName ?? home.team?.name ?? homeId,
    awayName: away.team?.displayName ?? away.team?.name ?? awayId,
    homeGoals,
    awayGoals
  };
}

function expectedHome(homeRating, awayRating) {
  return 1 / (
    1 + 10 ** ((awayRating - (homeRating + HOME_ADVANTAGE)) / 400)
  );
}

async function main() {
  const state = JSON.parse(await fs.readFile(FILE, 'utf8'));

  if (
    !state?.ratings || !state?.teamNames ||
    !Array.isArray(state?.processedEventIds) || !state?.model
  ) {
    throw new Error('Invalid Elo seed file; refusing to overwrite it.');
  }

  const now = new Date();
  const dates = [];

  const lastCheck = Date.parse(state.lastCheckedAt || '');
  const fallbackStart = now.getTime() - 7 * 86400000;

  const startTime = Number.isFinite(lastCheck)
    ? Math.min(lastCheck - 2 * 86400000, now.getTime())
    : fallbackStart;

  const startDate = new Date(startTime);
  startDate.setUTCHours(0, 0, 0, 0);

  for (
    let time = startDate.getTime();
    time <= now.getTime();
    time += 86400000
  ) {
    dates.push(utcDate(new Date(time)));
  }

  const tasks = dates.flatMap(date =>
    LEAGUES.map(league => ({ date, league }))
  );

  const responses = await mapLimit(
    tasks,
    CONCURRENCY,
    async task => {
      const url = `${ESPN}/${task.league}/scoreboard?dates=${task.date}`;
      const data = await fetchJson(url);

      if (!data || !Array.isArray(data.events)) {
        throw new Error(
          `Unexpected ESPN response for ${task.league} on ${task.date}`
        );
      }

      return { ...task, events: data.events };
    }
  );

  const known = new Set(state.processedEventIds.map(String));
  const unique = new Map();

  for (const response of responses) {
    for (const raw of response.events) {
      const event = parseEvent(raw, response.league);

      if (!event || known.has(event.id)) continue;

      const previous = unique.get(event.id);

      if (!previous || event.timestamp < previous.timestamp) {
        unique.set(event.id, event);
      }
    }
  }

  const ordered = [...unique.values()].sort((a, b) =>
    a.timestamp - b.timestamp || a.id.localeCompare(b.id)
  );

  for (const event of ordered) {
    const rh = Number(state.ratings[event.homeId] ?? 1500);
    const ra = Number(state.ratings[event.awayId] ?? 1500);

    if (!Number.isFinite(rh) || !Number.isFinite(ra)) {
      throw new Error(`Invalid rating for event ${event.id}`);
    }

    const expected = expectedHome(rh, ra);

    const actual = event.homeGoals > event.awayGoals ? 1 :
      event.homeGoals < event.awayGoals ? 0 : 0.5;

    const delta = K * (actual - expected);

    state.ratings[event.homeId] = Number((rh + delta).toFixed(6));
    state.ratings[event.awayId] = Number((ra - delta).toFixed(6));

    state.teamNames[event.homeId] = event.homeName;
    state.teamNames[event.awayId] = event.awayName;

    known.add(event.id);
  }

  state.processedEventIds = [...known].sort();
  state.generatedAt = now.toISOString();
  state.lastCheckedAt = now.toISOString();

  if (ordered.length) {
    const newest = ordered[ordered.length - 1];
    state.lastSuccessfulUpdateAt = newest.date;
    state.model.ratingEventsThrough = newest.date.slice(0, 10);
  }

  state.model.eloK = K;
  state.model.homeAdvantage = HOME_ADVANTAGE;

  state.update = {
    leaguesChecked: LEAGUES.length,
    datesChecked: dates.length,
    requestsChecked: responses.length,
    dateRange: `${dates[0]}-${dates[dates.length - 1]}`,
    newFinishedMatches: ordered.length,
    totalProcessedMatches: state.processedEventIds.length,
    teamCount: Object.keys(state.ratings).length
  };

  const tmp = `${FILE}.tmp`;

  await fs.writeFile(tmp, JSON.stringify(state));
  await fs.rename(tmp, FILE);

  console.log(JSON.stringify(state.update, null, 2));
}

main().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
