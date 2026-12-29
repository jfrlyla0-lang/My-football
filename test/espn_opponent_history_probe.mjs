const BASE = 'https://football.shamsy1.workers.dev';
const ESPN = 'https://site.api.espn.com/apis/site/v2/sports/soccer/all';

async function get(url) {
  const r = await fetch(url);
  if (!r.ok) throw new Error(`HTTP ${r.status}: ${url}`);
  return r.json();
}

function eventsOf(data) {
  return data?.events || data?.items || data?.schedule || [];
}

function scoreOf(x) {
  const n = Number(x?.score?.value ?? x?.score?.displayValue ?? x?.score);
  return Number.isInteger(n) && n >= 0 ? n : null;
}

function statusOf(event, competition) {
  return competition?.status?.type?.name ??
    event?.status?.type?.name ?? '';
}

function extractHistory(schedule, teamId, cutoff) {
  return eventsOf(schedule)
    .filter(event => {
      const date = Date.parse(event.date || '');
      return Number.isFinite(date) && date < cutoff;
    })
    .map(event => {
      const comp = event.competitions?.[0] || event;
      const teams = comp.competitors || [];
      const team = teams.find(x =>
        String(x.team?.id ?? x.id) === String(teamId)
      );
      const opponent = teams.find(x => x !== team);

      if (!team || !opponent) return null;

      const status = statusOf(event, comp);
      if (!['STATUS_FULL_TIME', 'STATUS_FINAL'].includes(status)) {
        return null;
      }

      const scored = scoreOf(team);
      const conceded = scoreOf(opponent);
      if (scored === null || conceded === null) return null;

      return {
        date: event.date,
        teamId: String(team.team?.id ?? team.id),
        teamName: team.team?.displayName ?? team.team?.name ?? null,
        opponentId: String(opponent.team?.id ?? opponent.id),
        opponentName: opponent.team?.displayName ?? opponent.team?.name ?? null,
        isHome: team.homeAway === 'home',
        scored,
        conceded,
        result: scored > conceded ? 'W' : scored < conceded ? 'L' : 'D',
        league: event.season?.name ?? comp?.series?.name ?? null,
        eventId: String(event.id)
      };
    })
    .filter(Boolean)
    .sort((a, b) => Date.parse(b.date) - Date.parse(a.date))
    .slice(0, 5);
}

async function main() {
  const fixturesData = await get(`${BASE}/fixtures`);
  const fixtures = fixturesData.response || [];

  const now = Date.now();
  const target = fixtures.find(x =>
    Date.parse(x.fixture?.date || '') > now &&
    x.teams?.home?.id && x.teams?.away?.id
  );

  if (!target) throw new Error('No upcoming fixture with team IDs');

  const kickoff = Date.parse(target.fixture.date);
  const cutoff = kickoff - 3 * 60 * 60 * 1000;
  const season = new Date(kickoff).getUTCFullYear();

  const teams = [
    { side: 'home', team: target.teams.home },
    { side: 'away', team: target.teams.away }
  ];

  const output = [];

  for (const item of teams) {
    const id = item.team.id;
    const url = `${ESPN}/teams/${encodeURIComponent(id)}/schedule`;

    const [previous, current] = await Promise.all([
      get(`${url}?season=${season - 1}`),
      get(`${url}?season=${season}`)
    ]);

    const merged = new Map();
    for (const e of [...eventsOf(previous), ...eventsOf(current)]) {
      if (e?.id != null) merged.set(String(e.id), e);
    }

    const history = extractHistory(
      { events: [...merged.values()] },
      id,
      cutoff
    );

    output.push({
      side: item.side,
      team: item.team.name,
      teamId: String(id),
      sampleSize: history.length,
      history
    });
  }

  const report = {
    source: 'ESPN',
    targetFixture: target.fixture.id,
    kickoff: target.fixture.date,
    home: output[0],
    away: output[1],
    checks: {
      bothTeamsFound: output.every(x => x.teamId),
      opponentIdsPresent: output.every(x =>
        x.history.every(m => m.opponentId)
      ),
      venuePresent: output.every(x =>
        x.history.every(m => typeof m.isHome === 'boolean')
      ),
      noFutureMatches: output.every(x =>
        x.history.every(m => Date.parse(m.date) < cutoff)
      )
    }
  };

  console.log(JSON.stringify(report, null, 2));

  if (!Object.values(report.checks).every(Boolean)) {
    process.exitCode = 1;
  }
}

main().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
