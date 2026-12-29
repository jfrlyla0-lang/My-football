const BASE = 'https://football.shamsy1.workers.dev';
const ESPN = 'https://site.api.espn.com/apis/site/v2/sports/soccer/all';
const TARGET_FIXTURES = 30;
const HISTORY_LIMIT = 5;
const CUTOFF_HOURS = 3;

async function get(url) {
  const response = await fetch(url);
  if (!response.ok) {
    throw new Error(`HTTP ${response.status}: ${url}`);
  }
  return response.json();
}

function eventsOf(data) {
  if (Array.isArray(data?.events)) return data.events;
  if (Array.isArray(data?.items)) return data.items;
  if (Array.isArray(data?.schedule)) return data.schedule;
  return [];
}

function scoreOf(item) {
  const raw = item?.score?.value ??
    item?.score?.displayValue ??
    item?.score;

  if (raw === null || raw === undefined || raw === '') return null;

  const value = Number(raw);
  return Number.isInteger(value) && value >= 0 ? value : null;
}

function statusOf(event, competition) {
  return competition?.status?.type?.name ??
    event?.status?.type?.name ?? '';
}

function extractHistory(schedule, teamId, cutoff) {
  const rows = [];

  for (const event of eventsOf(schedule)) {
    const date = Date.parse(event?.date || '');
    if (!Number.isFinite(date) || date >= cutoff) continue;

    const competition = event.competitions?.[0] || event;
    const competitors = competition?.competitors || [];

    const team = competitors.find(item =>
      String(item.team?.id ?? item.id) === String(teamId)
    );

    if (!team) continue;

    const opponent = competitors.find(item => item !== team);
    if (!opponent) continue;

    const status = statusOf(event, competition);
    if (!['STATUS_FULL_TIME', 'STATUS_FINAL'].includes(status)) {
      continue;
    }

    const scored = scoreOf(team);
    const conceded = scoreOf(opponent);

    if (scored === null || conceded === null) continue;

    const opponentId = opponent.team?.id ?? opponent.id;
    const opponentName =
      opponent.team?.displayName ?? opponent.team?.name ?? null;

    const teamName =
      team.team?.displayName ?? team.team?.name ?? null;

    const venue = team.homeAway;

    rows.push({
      eventId: String(event.id),
      date: event.date,
      teamId: String(teamId),
      teamName,
      opponentId: opponentId == null ? null : String(opponentId),
      opponentName,
      isHome: venue === 'home'
        ? true
        : venue === 'away'
          ? false
          : null,
      scored,
      conceded,
      result: scored > conceded ? 'W' :
        scored < conceded ? 'L' : 'D'
    });
  }

  const unique = new Map();
  for (const row of rows) {
    if (!unique.has(row.eventId)) unique.set(row.eventId, row);
  }

  return [...unique.values()]
    .sort((a, b) => Date.parse(b.date) - Date.parse(a.date))
    .slice(0, HISTORY_LIMIT);
}

async function getTeamHistory(teamId, kickoff) {
  const season = new Date(kickoff).getUTCFullYear();
  const url = `${ESPN}/teams/${encodeURIComponent(teamId)}/schedule`;

  const responses = await Promise.all([
    get(`${url}?season=${season - 1}`),
    get(`${url}?season=${season}`)
  ]);

  const merged = new Map();

  for (const response of responses) {
    for (const event of eventsOf(response)) {
      if (event?.id != null) {
        merged.set(String(event.id), event);
      }
    }
  }

  return extractHistory(
    { events: [...merged.values()] },
    teamId,
    kickoff - CUTOFF_HOURS * 60 * 60 * 1000
  );
}

async function main() {
  const fixtureData = await get(`${BASE}/fixtures`);
  const now = Date.now();

  const upcoming = (fixtureData.response || [])
    .filter(item => {
      const kickoff = Date.parse(item.fixture?.date || '');
      return Number.isFinite(kickoff) &&
        kickoff > now &&
        item.teams?.home?.id &&
        item.teams?.away?.id;
    })
    .sort((a, b) =>
      Date.parse(a.fixture.date) - Date.parse(b.fixture.date)
    )
    .slice(0, TARGET_FIXTURES);

  if (upcoming.length === 0) {
    throw new Error('No upcoming fixtures with valid team IDs');
  }

  const historyCache = new Map();

  async function historyFor(teamId, kickoff) {
    const key = `${teamId}:${new Date(kickoff).getUTCFullYear()}`;

    if (!historyCache.has(key)) {
      historyCache.set(
        key,
        getTeamHistory(teamId, kickoff)
      );
    }

    return historyCache.get(key);
  }

  const results = [];

  for (const fixture of upcoming) {
    const kickoff = Date.parse(fixture.fixture.date);

    const sides = [
      { side: 'home', team: fixture.teams.home },
      { side: 'away', team: fixture.teams.away }
    ];

    const teams = [];

    for (const side of sides) {
      try {
        const history = await historyFor(side.team.id, kickoff);

        const checks = {
          fiveMatches: history.length === HISTORY_LIMIT,
          opponentIds: history.every(x => Boolean(x.opponentId)),
          opponentNames: history.every(x => Boolean(x.opponentName)),
          teamNames: history.every(x => Boolean(x.teamName)),
          venue: history.every(x => typeof x.isHome === 'boolean'),
          validScores: history.every(x =>
            Number.isInteger(x.scored) &&
            Number.isInteger(x.conceded)
          ),
          uniqueEvents: new Set(history.map(x => x.eventId)).size ===
            history.length,
          beforeCutoff: history.every(x =>
            Date.parse(x.date) <
            kickoff - CUTOFF_HOURS * 60 * 60 * 1000
          )
        };

        teams.push({
          side: side.side,
          team: side.team.name,
          teamId: String(side.team.id),
          sampleSize: history.length,
          checks,
          history
        });
      } catch (error) {
        teams.push({
          side: side.side,
          team: side.team.name,
          teamId: String(side.team.id),
          sampleSize: 0,
          error: String(error.message || error),
          checks: {}
        });
      }
    }

    results.push({
      fixtureId: String(fixture.fixture.id),
      kickoff: fixture.fixture.date,
      home: teams[0],
      away: teams[1]
    });
  }

  const allTeams = results.flatMap(item => [
    item.home,
    item.away
  ]);

  const checkNames = [
    'fiveMatches',
    'opponentIds',
    'opponentNames',
    'teamNames',
    'venue',
    'validScores',
    'uniqueEvents',
    'beforeCutoff'
  ];

  const summary = {};

  for (const name of checkNames) {
    const passed = allTeams.filter(team =>
      team.checks?.[name] === true
    ).length;

    summary[name] = {
      passed,
      total: allTeams.length,
      percentage: allTeams.length
        ? Number((passed / allTeams.length * 100).toFixed(2))
        : 0
    };
  }

  const report = {
    source: 'ESPN',
    generatedAt: new Date().toISOString(),
    requestedFixtures: TARGET_FIXTURES,
    checkedFixtures: results.length,
    checkedTeams: allTeams.length,
    summary,
    fixtures: results
  };

  console.log(JSON.stringify(report, null, 2));
}

main().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
