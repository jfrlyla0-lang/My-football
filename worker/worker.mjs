const ESPN_HOST = 'https://site.api.espn.com';
const GEMINI_HOST = 'https://generativelanguage.googleapis.com';

const LEAGUES = [
  'uefa.champions', 'uefa.europa', 'afc.champions',
  'eng.1', 'eng.2', 'esp.1', 'ita.1', 'ger.1', 'fra.1',
  'por.1', 'ned.1', 'tur.1', 'ksa.1', 'sco.1', 'bel.1', 'caf.nations'
];

// الحد الأدنى الموحّد: أربع مباريات مكتملة على الأقل لكل فريق (قرار المنتج).
// إذا كان العدد المتاح أقل من ذلك تبقى المعدلات null ولا تُكمَّل بقيم افتراضية.
const MIN_GOAL_SAMPLE = 10;

// حالات الانتهاء المعتمدة، بالأسماء نفسها المستخدمة في collect_kit/walkforward.mjs.
// FT: النتيجة النهائية = وقت أصلي. AET/PEN: تُحسب نتيجة 90 دقيقة فقط، وإلا تُستبعد.
const FINAL_REGULAR = new Set(['STATUS_FULL_TIME', 'STATUS_FINAL']);
const FINAL_EXTENDED = new Set(['STATUS_FINAL_AET', 'STATUS_FINAL_PEN']);

// حد تقديري لعدد طلبات الملخص لكل فريق عند البحث عن مباريات AET/PEN.
const MAX_SUMMARY_CALLS_PER_TEAM = 8;

const CORS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Methods': 'GET,POST,OPTIONS',
  'Access-Control-Allow-Headers': 'Content-Type',
  'Access-Control-Max-Age': '86400'
};

function json(data, status = 200, extra = {}) {
  return new Response(JSON.stringify(data), {
    status,
    headers: {
      'Content-Type': 'application/json; charset=utf-8',
      ...CORS,
      ...extra
    }
  });
}

function dateSyria(offset = 0) {
  const d = new Date(
    Date.now() + 3 * 60 * 60 * 1000 + offset * 86400000
  );

  return d.toISOString().slice(0, 10).replace(/-/g, '');
}

async function fetchJson(
  url,
  { timeoutMs = 8000, retries = 1, headers = {} } = {}
) {
  let lastError;

  for (let attempt = 0; attempt <= retries; attempt++) {
    const controller = new AbortController();

    const timer = setTimeout(
      () => controller.abort(),
      timeoutMs
    );

    try {
      const response = await fetch(url, {
        headers: {
          Accept: 'application/json',
          ...headers
        },
        signal: controller.signal
      });

      const body = await response.text();

      if (!response.ok) {
        throw new Error(
          `Upstream HTTP ${response.status}: ${body.slice(0, 180)}`
        );
      }

      let data;

      try {
        data = JSON.parse(body);
      } catch {
        throw new Error('Upstream returned invalid JSON');
      }

      return data;

    } catch (error) {
      lastError = error;

      if (attempt < retries) {
        await new Promise(resolve =>
          setTimeout(resolve, 250 * (attempt + 1))
        );
      }

    } finally {
      clearTimeout(timer);
    }
  }

  throw lastError || new Error('Upstream request failed');
}

async function mapLimit(items, limit, mapper) {
  const out = new Array(items.length);
  let next = 0;

  const workers = Array.from(
    { length: Math.min(limit, items.length) },
    async () => {
      while (true) {
        const index = next++;

        if (index >= items.length) return;

        try {
          out[index] = await mapper(items[index], index);
        } catch (error) {
          out[index] = {
            __error: String(error?.message || error)
          };
        }
      }
    }
  );

  await Promise.all(workers);

  return out;
}

function parseElapsed(status) {
  const candidates = [
    status?.displayClock,
    status?.clock,
    status?.detail,
    status?.shortDetail
  ];

  for (const value of candidates) {
    if (
      typeof value === 'number' &&
      Number.isFinite(value)
    ) {
      continue;
    }

    if (typeof value !== 'string') continue;

    // "45+2:00" أو "45+2'" دقيقة أساسية 45 وليس وقت الإضافة.
    const stoppage = value.match(/^\s*(\d{1,3})\+\d+/);
    if (stoppage) return Number(stoppage[1]);

    const mmss = value.match(
      /(?:^|\D)(\d{1,3}):(\d{2})(?:\D|$)/
    );

    if (mmss) return Number(mmss[1]);

    const minute = value.match(
      /(\d{1,3})(?:\+\d+)?\s*(?:'|min|minute)/i
    );

    if (minute) return Number(minute[1]);

    if (/half.?time|halftime/i.test(value)) return 45;
  }

  return null;
}

function normalizeStatus(event) {
  const type = event?.status?.type || {};
  const state = String(type.state || '').toLowerCase();

  const label = `
    ${type.detail || ''}
    ${type.shortDetail || ''}
    ${type.name || ''}
  `.toLowerCase();

  // التأجيل والإلغاء والتعليق لا تُعتبر نتيجة ولا تُعامل كمباراة لم تبدأ.
  if (/postpon|cancel|abandon|suspend/.test(label)) {
    if (/postpon/.test(label)) return { short: 'PST', elapsed: null };
    if (/cancel/.test(label)) return { short: 'CANC', elapsed: null };
    if (/abandon/.test(label)) return { short: 'ABD', elapsed: null };
    return { short: 'SUSP', elapsed: null };
  }

  if (state === 'post' || type.completed === true) {
    return { short: 'FT', elapsed: 90 };
  }

  if (state !== 'in') {
    return { short: 'NS', elapsed: null };
  }

  let short = 'LIVE';

  if (/half.?time|halftime|half time/.test(label)) {
    short = 'HT';
  } else if (/2nd half|second half/.test(label)) {
    short = '2H';
  } else if (/1st half|first half/.test(label)) {
    short = '1H';
  } else if (/extra time|extra-time|overtime/.test(label)) {
    short = 'ET';
  } else if (/penalt/.test(label)) {
    short = 'P';
  }

  return {
    short,
    elapsed: parseElapsed(event.status)
  };
}

function mapFixture(event, leagueName) {
  const competition = event?.competitions?.[0];
  const competitors = competition?.competitors || [];

  const home = competitors.find(
    x => x.homeAway === 'home'
  );

  const away = competitors.find(
    x => x.homeAway === 'away'
  );

  if (
    !event?.id ||
    !event?.date ||
    !home?.team?.id ||
    !away?.team?.id
  ) {
    return null;
  }

  const status = normalizeStatus(event);

  const score = item => {
    if (status.short === 'NS') return null;

    const raw =
      item?.score && typeof item.score === 'object'
        ? (item.score.value ?? item.score.displayValue)
        : item?.score;

    const n = Number(raw);

    return (
      raw !== null &&
      raw !== undefined &&
      raw !== '' &&
      Number.isFinite(n)
    ) ? n : null; // النتيجة المفقودة تبقى null ولا تتحول إلى 0
  };

  return {
    fixture: {
      id: Number(event.id),
      date: event.date,
      status
    },

    league: {
      name: leagueName || 'غير معروف'
    },

    teams: {
      home: {
        id: Number(home.team.id),
        name: home.team.displayName || home.team.name || 'Home',
        logo: home.team.logo || ''
      },

      away: {
        id: Number(away.team.id),
        name: away.team.displayName || away.team.name || 'Away',
        logo: away.team.logo || ''
      }
    },

    goals: {
      home: score(home),
      away: score(away)
    }
  };
}

// استخراج بيانات المباراة من أشكال ESPN المختلفة
function eventCompetition(event) {
  const competitions = event?.competitions;

  if (Array.isArray(competitions)) {
    return competitions[0] || null;
  }

  if (Array.isArray(competitions?.items)) {
    return competitions.items[0] || null;
  }

  if (
    competitions &&
    Array.isArray(competitions.competitors)
  ) {
    return competitions;
  }

  if (Array.isArray(event?.competitors)) {
    return event;
  }

  return null;
}

// قراءة النتيجة سواء كانت رقماً أو كائناً
function readScore(score) {
  const value =
    score && typeof score === 'object'
      ? (
          score.value ??
          score.displayValue ??
          score.score
        )
      : score;

  if (
    value === null ||
    value === undefined ||
    value === ''
  ) {
    return null;
  }

  const number = Number(value);

  return Number.isFinite(number) ? number : null;
}

// قراءة عدد صحيح غير سالب، كما في walkforward.mjs (int)
function readInt(value) {
  const raw =
    value && typeof value === 'object'
      ? (value.value ?? value.displayValue)
      : value;

  if (raw === null || raw === undefined || raw === '') return null;

  const n = Number(raw);

  return Number.isInteger(n) && n >= 0 ? n : null;
}

// استبعاد المباراة الحالية وأي حدث في موعدها أو بعده، والحدث الذي لا يمكن التحقق من تاريخه.
function isCurrentOrLaterEvent(event, options = {}) {
  const { excludeEventId = null, beforeDate = null } = options || {};

  if (
    excludeEventId !== null &&
    String(event?.id) === String(excludeEventId)
  ) {
    return true;
  }

  const cutoff = beforeDate ? new Date(beforeDate).getTime() : NaN;

  // إذا تعذر تحديد موعد المباراة المستهدفة، نستبعد التاريخ غير القابل للتحقق
  // بدلاً من السماح بإدخال مباراة قد تكون مستقبلية.
  if (!Number.isFinite(cutoff)) return true;

  const when = new Date(event?.date ?? event?.gameDate ?? '').getTime();

  if (!Number.isFinite(when)) return true;

  return when >= cutoff;
}

// نتيجة 90 دقيقة لمباراة AET/PEN، منقولة من score90() في collect_kit/walkforward.mjs.
// ترجع { score: [home, away], method } أو { reason } إن تعذر إثباتها.
// المصدر الأول linescores، والثاني keyEvents، ويُرفض أي تعارض بينهما.
function score90FromSummary(summary) {
  const comp = summary?.header?.competitions?.[0];

  if (!comp) return { reason: 'no-competitors' };

  const competitors = comp.competitors || [];
  const home = competitors.find(c => c.homeAway === 'home');
  const away = competitors.find(c => c.homeAway === 'away');

  if (!home || !away) return { reason: 'no-competitors' };

  const homeId = String(home.team?.id ?? home.id ?? '');
  const awayId = String(away.team?.id ?? away.id ?? '');

  if (!homeId || !awayId) return { reason: 'no-competitors' };

  const status = comp.status?.type?.name ?? summary?.header?.status?.type?.name ?? '';

  const final = [readInt(home.score), readInt(away.score)];

  if (final.includes(null)) return { reason: 'no-score' };

  if (FINAL_REGULAR.has(status)) return { score: final, method: 'full-time' };

  if (!FINAL_EXTENDED.has(status)) return { reason: `status:${status || 'unknown'}` };

  // 1) أهداف كل شوط، فقط إذا طابق مجموعها النتيجة النهائية
  const lines = [home, away].map(c =>
    (c.linescores ?? []).map(l => readInt(l?.displayValue ?? l?.value))
  );

  let byLines = null;
  const complete = lines.every(l => l.length >= 2 && !l.includes(null));

  if (complete && lines[0].length === lines[1].length) {
    let l = lines;

    // قد تُرسل ركلات الترجيح كفترة أخيرة
    const pens = [
      readInt(home.shootoutScore ?? home.score?.shootoutScore),
      readInt(away.shootoutScore ?? away.score?.shootoutScore)
    ];

    if (l[0].length % 2 && l[0].at(-1) === pens[0] && l[1].at(-1) === pens[1]) {
      l = l.map(x => x.slice(0, -1));
    }

    if (l.every((x, i) => x.reduce((a, b) => a + b, 0) === final[i])) {
      byLines = l.map(x => x[0] + x[1]);
    }
  }

  // 2) أحداث الأهداف، فقط إذا غطت كل أهداف المباراة
  let byEvents = null;
  const events = summary.keyEvents ?? [];
  const all = [0, 0];
  const reg = [0, 0];
  let ok = true;

  for (const e of events) {
    if (e?.scoringPlay !== true || e.shootout === true) continue;

    const side = [homeId, awayId].indexOf(String(e.team?.id));
    const period = Number(e.period?.number);
    // "90'+3'" دقيقتها الأساسية 90، فهي ضمن الوقت الأصلي
    const minute = Number(/^\s*(\d+)/.exec(e.clock?.displayValue ?? '')?.[1] ?? NaN);

    if (side < 0 || (!period && !Number.isFinite(minute))) { ok = false; break; }

    all[side]++;
    if (period ? period <= 2 : minute <= 90) reg[side]++;
  }

  if (ok && all[0] === final[0] && all[1] === final[1]) byEvents = reg;

  if (byLines && byEvents && String(byLines) !== String(byEvents)) {
    return { reason: 'sources-disagree' };
  }

  if (byLines) return { score: byLines, method: 'linescores' };
  if (byEvents) return { score: byEvents, method: 'events' };

  return { reason: 'unproven-90' };
}

function summaryTeamIds(summary) {
  const comp = summary?.header?.competitions?.[0];
  const competitors = comp?.competitors || [];
  const home = competitors.find(c => c.homeAway === 'home');
  return home ? String(home.team?.id ?? home.id ?? '') : null;
}

// ملخص المباراة مع كاش قصير (30 ثانية) داخل الـisolate. يُخزَّن النجاح فقط.
const SUMMARY_TTL_MS = 30000;
const summaryCache = new Map();

async function getSummary(id) {
  const key = String(id);
  const hit = summaryCache.get(key);

  if (hit && Date.now() - hit.at < SUMMARY_TTL_MS) {
    return hit.data;
  }

  const data = await fetchJson(
    `${ESPN_HOST}/apis/site/v2/sports/soccer/all/summary?event=${encodeURIComponent(key)}`,
    { timeoutMs: 9000, retries: 1 }
  );

  summaryCache.set(key, { at: Date.now(), data });
  return data;
}

function scheduleEvents(schedule) {
  if (Array.isArray(schedule?.events)) return schedule.events;
  if (Array.isArray(schedule?.items)) return schedule.items;
  if (Array.isArray(schedule?.schedule)) return schedule.schedule;
  if (Array.isArray(schedule?.content?.events)) return schedule.content.events;
  return [];
}

// دمج جدول الموسم السابق والحالي حسب معرّف المباراة.
// عند تكرار المعرّف، تكون بيانات الموسم الحالي هي المعتمدة.
function mergeScheduleEvents(previous, current) {
  const byId = new Map();

  for (const event of previous || []) {
    if (event?.id !== null && event?.id !== undefined) {
      byId.set(String(event.id), event);
    }
  }

  for (const event of current || []) {
    if (event?.id !== null && event?.id !== undefined) {
      byId.set(String(event.id), event);
    }
  }

  return [...byId.values()];
}

// آخر خمس مباريات مكتملة للفريق، بالترتيب من الأحدث إلى الأقدم.
// - تُستبعد المباراة الحالية والمستقبلية والتي لا يمكن التحقق من تاريخها.
// - FT: النتيجة النهائية.
// - AET/PEN: نتيجة 90 دقيقة فقط، وإن تعذر إثباتها تُستبعد وتنتقل النافذة إلى الأقدم.
// - أي حالة أخرى لا تُعد مباراة مكتملة.
async function collectTeamMatches(schedule, teamId, options = {}) {
  const events = scheduleEvents(schedule)
    .slice()
    .sort((a, b) => new Date(b?.date ?? 0).getTime() - new Date(a?.date ?? 0).getTime());

  const matches = [];
  let teamEventsFound = 0;
  let completedEventsFound = 0;
  let excludedUnprovenExtended = 0;
  let summaryCalls = 0;

  for (const event of events) {
    if (matches.length >= 10) break;
    if (isCurrentOrLaterEvent(event, options)) continue;

    const competition = eventCompetition(event);
    const competitors = competition?.competitors || [];

    if (competitors.length < 2) continue;

    const team = competitors.find(
      item => String(item?.team?.id ?? item?.id) === String(teamId)
    );

    if (!team) continue;

    teamEventsFound++;

    const opponent = competitors.find(item => item !== team);

    if (!opponent) continue;

    const statusName =
      competition?.status?.type?.name ??
      event?.status?.type?.name ??
      '';

    const isRegular = FINAL_REGULAR.has(statusName);
    const isExtended = FINAL_EXTENDED.has(statusName);

    if (!isRegular && !isExtended) continue;

    completedEventsFound++;

    let scored;
    let conceded;

    if (isRegular) {
      scored = readScore(team.score);
      conceded = readScore(opponent.score);
    } else {
      if (summaryCalls >= MAX_SUMMARY_CALLS_PER_TEAM) {
        excludedUnprovenExtended++;
        continue;
      }

      summaryCalls++;

      let summary;

      try {
        summary = await getSummary(event.id);
      } catch (_) {
        excludedUnprovenExtended++;
        continue;
      }

      const s90 = score90FromSummary(summary);

      if (!s90.score) {
        excludedUnprovenExtended++;
        continue;
      }

      // ترتيب s90.score هو [المضيف، الضيف] في الملخص، نحوّله إلى [الفريق، الخصم]
      const isHome = summaryTeamIds(summary) === String(teamId);
      const pair = s90.score;

      scored = isHome ? pair[0] : pair[1];
      conceded = isHome ? pair[1] : pair[0];
    }

    if (scored === null || conceded === null || scored === undefined || conceded === undefined) continue;

    matches.push({
      date: event.date || competition?.date || '',
      scored,
      conceded,
      result: scored > conceded ? 'W' : scored < conceded ? 'L' : 'D',
      status: isRegular ? 'FT' : statusName
    });
  }

  return {
    matches,

    diagnostics: {
      scheduleEventCount: events.length,
      teamEventsFound,
      completedEventsFound,
      scoredMatchesFound: matches.length,
      excludedUnprovenExtended,
      summaryCalls
    }
  };
}

async function getLastTenGoalStats(teamId, options = {}) {
  if (!teamId) {
    return {
      available: false,
      sampleSize: 0,
      matches: [],
      diagnostics: { error: 'Missing team id' }
    };
  }

  const season = Number(options.season);

  if (!Number.isInteger(season) || season < 1) {
    return {
      available: false,
      sampleSize: 0,
      matches: [],
      diagnostics: {
        error: 'Target season unavailable; history not guessed'
      }
    };
  }

  const base =
    `${ESPN_HOST}/apis/site/v2/sports/soccer/all/teams/${encodeURIComponent(teamId)}/schedule`;

  // نجلب الموسم الحالي والسابق كما يفعل collect_kit/walkforward.mjs.
  const [previous, current] = await Promise.all([
    fetchJson(`${base}?season=${season - 1}`, {
      timeoutMs: 9000,
      retries: 1
    }),
    fetchJson(`${base}?season=${season}`, {
      timeoutMs: 9000,
      retries: 1
    })
  ]);

  const schedule = {
    events: mergeScheduleEvents(
      scheduleEvents(previous),
      scheduleEvents(current)
    )
  };

  const extracted = await collectTeamMatches(schedule, teamId, options);
  const matches = extracted.matches;
  const diagnostics = extracted.diagnostics;

  if (matches.length < MIN_GOAL_SAMPLE) {
    return {
      available: false,
      sampleSize: matches.length,
      matches,
      diagnostics
    };
  }

  const scored =
    matches.reduce((sum, match) => sum + match.scored, 0) / matches.length;

  const conceded =
    matches.reduce((sum, match) => sum + match.conceded, 0) / matches.length;

  return {
    available: true,
    sampleSize: matches.length,
    goalsForAverage: Number(scored.toFixed(3)),
    goalsAgainstAverage: Number(conceded.toFixed(3)),
    form: matches.map(match => match.result).join('-'),
    matches,
    diagnostics
  };
}

function americanOddsProbability(value) {
  const odds = Number(value);

  if (!Number.isFinite(odds) || odds === 0) {
    return null;
  }

  return odds < 0
    ? (-odds / (-odds + 100))
    : (100 / (odds + 100));
}

// جلب مباريات ثلاثة أيام
async function handleFixtures(url) {
  const dates = [0, 1, 2].map(dateSyria);

  const tasks = dates.flatMap(date =>
    LEAGUES.map(league => ({
      date,
      league
    }))
  );

  const results = await mapLimit(
    tasks,
    6,
    async task => {
      const endpoint =
        `${ESPN_HOST}/apis/site/v2/sports/soccer/${task.league}/scoreboard?dates=${task.date}`;

      const data = await fetchJson(endpoint, {
        timeoutMs: 8000,
        retries: 0
      });

      const leagueName =
        data?.leagues?.[0]?.name || task.league;

      return (data?.events || [])
        .map(event => mapFixture(event, leagueName))
        .filter(Boolean);
    }
  );

  const failedDetails = results
    .map((result, index) => ({
      result,
      task: tasks[index]
    }))
    .filter(item =>
      item.result && !Array.isArray(item.result)
    )
    .map(item => ({
      date: item.task.date,
      league: item.task.league,
      error: String(
        item.result.__error || 'Unknown upstream error'
      )
    }));

  const matches = results
    .filter(Array.isArray)
    .flat();

  const unique = Array.from(
    new Map(
      matches.map(match => [
        match.fixture.id,
        match
      ])
    ).values()
  );

  unique.sort(
    (a, b) =>
      new Date(a.fixture.date) -
      new Date(b.fixture.date)
  );

  return json({
    response: unique,

    meta: {
      source: 'ESPN',
      requestedDates: dates,
      leaguesRequested: LEAGUES.length,
      tasks: tasks.length,
      successfulTasks: tasks.length - failedDetails.length,
      failedTasks: failedDetails.length,
      complete: failedDetails.length === 0,
      failedDetails
    }
  });
}

async function handleSummary(url) {
  const id = url.searchParams.get('fixture');

  if (!id || !/^\d+$/.test(id)) {
    return json({
      error: { message: 'fixture must be a numeric ESPN event id' }
    }, 400);
  }

  return getSummary(id);
}

function injuryTeamBlocks(payload) {
  if (!payload || typeof payload !== 'object') return [];
  if (Array.isArray(payload.injuries)) return payload.injuries;
  if (Array.isArray(payload.teams)) return payload.teams;
  if (Array.isArray(payload.items)) return payload.items;
  const leagues = (payload.sports || []).flatMap(s => s.leagues || []);
  if (Array.isArray(payload.sports)) return leagues.flatMap(league => league.teams || []);
  return null;
}

function normalizeInjuryRows(blocks, allowedTeamIds = null) {
  const rows = [];
  for (const block of blocks || []) {
    const team = block?.team || block;
    const teamId = team?.id == null ? null : String(team.id);
    if (allowedTeamIds && teamId && !allowedTeamIds.has(teamId)) continue;
    const teamName = team?.displayName || team?.name || block?.team?.displayName || '';
    const entries = Array.isArray(block?.injuries) ? block.injuries :
      (Array.isArray(block?.athletes) ? block.athletes.flatMap(a =>
        (a?.injuries || []).map(injury => ({...injury, athlete: injury.athlete || a.athlete || a}))
      ) : ((block?.athlete || block?.player || block?.displayName || block?.fullName) ? [block] : []));
    for (const item of entries) {
      const athlete = item?.athlete || item?.player || item;
      const name = athlete?.displayName || athlete?.fullName || athlete?.name;
      if (!name) continue;
      rows.push({
        player: { name },
        team: { id: teamId && /^\d+$/.test(teamId) ? Number(teamId) : null, name: teamName },
        status: item?.status || item?.type?.description || item?.type || null,
        details: item?.details || item?.longComment || item?.shortComment || null
      });
    }
  }
  return rows;
}

async function handleInjuries(url) {
  const data = await handleSummary(url);
  if (data instanceof Response) return data;

  const competition = data.header?.competitions?.[0];
  const competitors = competition?.competitors || [];
  const allowedTeamIds = new Set(competitors
    .map(item => item?.team?.id)
    .filter(id => id != null)
    .map(String));

  const leagueSlug = data.header?.leagues?.[0]?.slug ||
    data.header?.leagues?.[0]?.abbreviation || 'all';

  let sourceAvailable = false;
  let list = [];
  try {
    const injuryData = await fetchJson(
      `${ESPN_HOST}/apis/site/v2/sports/soccer/${encodeURIComponent(leagueSlug)}/injuries`,
      { timeoutMs: 9000, retries: 1 }
    );
    const blocks = injuryTeamBlocks(injuryData);
    sourceAvailable = blocks !== null;
    if (sourceAvailable) list = normalizeInjuryRows(blocks, allowedTeamIds);
  } catch (_) {
    // نستخدم ملخص المباراة كبديل فقط؛ لا نحوّل فشل المصدر إلى إصابات صفرية.
  }

  if (!sourceAvailable && Array.isArray(data.injuries)) {
    list = normalizeInjuryRows(data.injuries, allowedTeamIds);
    sourceAvailable = true;
  }

  const unique = Array.from(new Map(list.map(item => [
    `${item.team?.id || ''}:${item.player?.name || ''}`,
    item
  ])).values());

  return json({
    response: unique,
    meta: {
      source: 'ESPN',
      available: sourceAvailable,
      teamIds: [...allowedTeamIds],
      count: unique.length
    }
  });
}

function readTeamStatistic(teamBlock, aliases) {
  const stats = Array.isArray(teamBlock?.statistics) ? teamBlock.statistics : [];
  for (const stat of stats) {
    const keys = [stat?.name, stat?.abbreviation, stat?.displayName, stat?.label]
      .filter(Boolean).map(value => String(value).toLowerCase().replace(/[^a-z]/g, ''));
    if (!keys.some(key => aliases.includes(key))) continue;
    const raw = stat?.value ?? stat?.displayValue ?? stat?.display_value;
    const value = Number(raw);
    if (Number.isFinite(value)) return value;
  }
  return null;
}

// نتيجة مباراة واحدة لتسوية التوقعات المحفوظة، حتى لو خرجت المباراة من نافذة الجلب.
// يقرأ من نقطة summary الموجودة، ولا يغيّر أي مسار آخر.
async function handleResult(url) {
  const id = url.searchParams.get('fixture');

  if (!id || !/^\d+$/.test(id)) {
    return json({
      error: { message: 'fixture must be a numeric ESPN event id' }
    }, 400);
  }

  const data = await handleSummary(url);
  if (data instanceof Response) return data;

  const comp = data.header?.competitions?.[0];

  if (!comp) {
    return json({
      response: null,
      meta: { source: 'ESPN', available: false, fixtureId: id }
    });
  }

  const event = {
    id: data.header?.id ?? id,
    date: comp.date ?? data.header?.date,
    status: comp.status || {},
    competitions: [comp]
  };

  const fixture = mapFixture(event, data.header?.leagues?.[0]?.name);

  if (!fixture) {
    return json({
      response: null,
      meta: { source: 'ESPN', available: false, fixtureId: id }
    });
  }

  const status = fixture.fixture.status.short;
  const { home, away } = fixture.goals;

  // النتيجة صالحة فقط إذا كانت المباراة منتهية، وكان الهدفان عددين صحيحين غير سالبين.
  const validGoal = value => Number.isInteger(value) && value >= 0;
  const goalsValid = validGoal(home) && validGoal(away);
  const available = status === 'FT' && goalsValid;

  return json({
    response: {
      fixtureId: Number(id),
      status,
      goals: available ? { home, away } : null
    },
    meta: {
      source: 'ESPN',
      available,
      fixtureId: id
    }
  });
}

async function handleMatchStats(url) {
  const data = await handleSummary(url);
  if (data instanceof Response) return data;

  const competition = data.header?.competitions?.[0];
  const competitors = competition?.competitors || [];
  const home = competitors.find(item => item.homeAway === 'home');
  const away = competitors.find(item => item.homeAway === 'away');
  const teamBlocks = data.boxscore?.teams || data.boxscore?.teamStats || [];

  const statsFor = competitor => {
    if (!competitor) return { corners: null, yellowCards: null, redCards: null };
    const block = teamBlocks.find(item =>
      String(item.team?.id || item.id || '') === String(competitor.team?.id || '')
    ) || teamBlocks.find(item => item.homeAway === competitor.homeAway);
    return {
      corners: readTeamStatistic(block, ['woncorners', 'corners', 'cornerkicks']),
      yellowCards: readTeamStatistic(block, ['yellowcards', 'yellowcard']),
      redCards: readTeamStatistic(block, ['redcards', 'redcard'])
    };
  };

  const homeStats = statsFor(home);
  const awayStats = statsFor(away);
  const available = [homeStats, awayStats].some(team =>
    team.corners !== null || team.yellowCards !== null || team.redCards !== null
  );

  return json({
    response: { home: homeStats, away: awayStats },
    meta: { source: 'ESPN', available, eventId: url.searchParams.get('fixture') }
  });
}
const ELO_RATINGS_URL =
  'https://raw.githubusercontent.com/jfrlyla0-lang/My-football/main/data/elo-ratings.json';

let eloSnapshotCache = null;
let eloSnapshotFetchedAt = 0;

async function handleElo(url) {
  const homeId = url.searchParams.get('home');
  const awayId = url.searchParams.get('away');

  if (
    !homeId || !awayId ||
    !/^\d+$/.test(homeId) ||
    !/^\d+$/.test(awayId) ||
    homeId === awayId
  ) {
    return json({
      error: { message: 'Valid home and away team IDs are required' }
    }, 400);
  }

  const now = Date.now();

  if (
    !eloSnapshotCache ||
    now - eloSnapshotFetchedAt > 5 * 60 * 1000
  ) {
    const data = await fetchJson(ELO_RATINGS_URL, {
      timeoutMs: 10000,
      retries: 1
    });

    if (
      !data?.ratings ||
      !data?.model ||
      data.model.eloK !== 20 ||
      data.model.homeAdvantage !== 100 ||
      data.model.predictionCoefficient !== 0.44
    ) {
      throw new Error('Elo snapshot validation failed');
    }

    eloSnapshotCache = data;
    eloSnapshotFetchedAt = now;
  }

  const snapshot = eloSnapshotCache;
  const homeRating = snapshot.ratings[homeId];
  const awayRating = snapshot.ratings[awayId];

  const validRating = value =>
    typeof value === 'number' && Number.isFinite(value);

  if (!validRating(homeRating) || !validRating(awayRating)) {
    return json({
      response: null,
      meta: {
        source: 'ESPN Elo',
        available: false,
        homeId,
        awayId,
        reason: 'One or both team ratings are unavailable'
      }
    });
  }

  return json({
    response: {
      homeId,
      awayId,
      homeRating,
      awayRating,
      ratingDifference: homeRating - awayRating
    },
    meta: {
      source: 'ESPN Elo',
      available: true,
      generatedAt: snapshot.generatedAt,
      ratingEventsThrough: snapshot.model.ratingEventsThrough,
      predictionCoefficient: snapshot.model.predictionCoefficient
    }
  });
}

async function handlePredictions(url) {
  const data = await handleSummary(url);
  // خطأ المعرّف غير الصالح يُرجع كما هو بشكل الخطأ الموحّد.
  if (data instanceof Response) return data;

  const competition = data.header?.competitions?.[0];
  const competitors = competition?.competitors || [];

  const home = competitors.find(x => x.homeAway === 'home');
  const away = competitors.find(x => x.homeAway === 'away');

  if (!home || !away) {
    return json({
      response: [],

      meta: {
        source: 'ESPN',
        error: 'Teams not found in event summary'
      }
    });
  }

  // منع تسرب المباراة الحالية (ونتائج ما بعدها) إلى آخر خمس مباريات.
  const kickoff = Date.parse(
    competition?.date || data.header?.date || ''
  );

  // مطابقة historyGapHours=3 في walkforward: لا نستخدم أي مباراة
  // وقعت خلال الساعات الثلاث السابقة لموعد المباراة المستهدفة أو بعدها.
  const beforeDate = Number.isFinite(kickoff)
    ? new Date(kickoff - 3 * 60 * 60 * 1000).toISOString()
    : null;

  const leakGuard = {
    excludeEventId: url.searchParams.get('fixture'),
    beforeDate,
    season: Number(
      data.header?.season?.year ?? competition?.season?.year
    )
  };

  const [homeStats, awayStats] = await Promise.all([
    getLastTenGoalStats(home.team?.id, leakGuard).catch(error => ({
      available: false,
      sampleSize: 0,
      matches: [],
      diagnostics: { error: String(error?.message || error) }
    })),

    getLastTenGoalStats(away.team?.id, leakGuard).catch(error => ({
      available: false,
      sampleSize: 0,
      matches: [],
      diagnostics: { error: String(error?.message || error) }
    }))
  ]);

  const getForm = teamId => {
    const form = (data.boxscore?.form || []).find(
      x => String(x.team?.id) === String(teamId)
    );

    return (form?.events || [])
      .filter(x => !isCurrentOrLaterEvent(x, leakGuard))
      .slice(0, 5)
      .map(x => String(x.gameResult || '').toUpperCase())
      .filter(x => ['W', 'D', 'L'].includes(x))
      .join('-');
  };

  const h2hEvents = (data.headToHeadGames?.[0]?.events || [])
    .filter(event => !isCurrentOrLaterEvent(event, leakGuard))
    .slice(0, 5);

  let hH2hWins = 0;
  let aH2hWins = 0;

  const h2hText = h2hEvents
    .map(event => {
      const h2hCompetition = eventCompetition(event);
      const h2hCompetitors = h2hCompetition?.competitors || [];

      const h = h2hCompetitors.find(x => String(x.team?.id) === String(home.team?.id));
      const a = h2hCompetitors.find(x => String(x.team?.id) === String(away.team?.id));

      const homeScore = readScore(h?.score);
      const awayScore = readScore(a?.score);

      if (h && a && homeScore !== null && awayScore !== null) {
        if (homeScore > awayScore) hH2hWins++;
        if (awayScore > homeScore) aH2hWins++;
      }

      return event.summary || event.name || '';
    })
    .filter(Boolean)
    .slice(0, 3)
    .join(' | ');

  const odds = data.pickcenter?.[0] || {};

  const marketHome = americanOddsProbability(odds.homeTeamOdds?.moneyLine);
  const marketAway = americanOddsProbability(odds.awayTeamOdds?.moneyLine);
  const marketDraw = americanOddsProbability(
    odds.drawTeamOdds?.moneyLine ?? odds.tieTeamOdds?.moneyLine
  );

  let market = null;

  if (marketHome !== null && marketDraw !== null && marketAway !== null) {
    const sum = marketHome + marketDraw + marketAway;

    if (sum > 0) {
      market = {
        home: marketHome / sum,
        draw: marketDraw / sum,
        away: marketAway / sum
      };
    }
  }

  // سجل الموسم لا يتحول إلى معدل أهداف.
  const record = item =>
    item?.record?.find(x => x.type === 'total')?.summary || null;

  const result = {
    h2h: h2hText,

    hH2hWins,
    aH2hWins,

    homeForm: homeStats?.form || getForm(home.team?.id),
    awayForm: awayStats?.form || getForm(away.team?.id),

    homeRecord: record(home),
    awayRecord: record(away),

    isKnockout: Number(data.header?.season?.type) === 3,

    marketHomeProb: market?.home ?? null,
    marketDrawProb: market?.draw ?? null,
    marketAwayProb: market?.away ?? null,

    teams: {
      home: {
        last_10: {
          goals: {
            for: { average: homeStats?.available ? homeStats.goalsForAverage : null },
            against: { average: homeStats?.available ? homeStats.goalsAgainstAverage : null }
          }
        }
      },

      away: {
        last_10: {
          goals: {
            for: { average: awayStats?.available ? awayStats.goalsForAverage : null },
            against: { average: awayStats?.available ? awayStats.goalsAgainstAverage : null }
          }
        }
      }
    },

    dataQuality: {
      goalsLast10Available: Boolean(homeStats?.available && awayStats?.available),

      homeSampleSize: homeStats?.sampleSize ?? 0,
      awaySampleSize: awayStats?.sampleSize ?? 0,

      minimumSampleSize: MIN_GOAL_SAMPLE,

      marketThreeWayAvailable: market !== null,

      formAvailable: Boolean(
        homeStats?.form ||
        awayStats?.form ||
        getForm(home.team?.id) ||
        getForm(away.team?.id)
      ),

      // معلومات تشخيصية لمعرفة سبب نقص المباريات
      homeSchedule: homeStats?.diagnostics || null,
      awaySchedule: awayStats?.diagnostics || null,

      note:
        'Averages use the last completed matches before kickoff (up to 10). FT uses the final score; AET/PEN use the 90-minute score only and are excluded when it cannot be proven. Averages are null when fewer than 4 verified matches exist for a team.'
    }
  };

  return json({
    response: [result],
    meta: { source: 'ESPN' }
  });
}

async function handleAi(request) {
  if (request.method !== 'POST') {
    return json({
      error: { message: 'POST required' }
    }, 405);
  }

  let body;

  try {
    body = await request.json();
  } catch {
    return json({
      error: { message: 'Request body must be valid JSON' }
    }, 400);
  }

  const key = String(body?.apiKey || '').trim();
  const geminiRequest = body?.request;

  if (!key) {
    return json({
      error: { message: 'Gemini API key is missing from the app settings' }
    }, 400);
  }

  if (!geminiRequest || !Array.isArray(geminiRequest.contents)) {
    return json({
      error: { message: 'Invalid Gemini request payload' }
    }, 400);
  }

  const model = 'gemini-3.5-flash-lite';

  // مهلة 25 ثانية حتى لا يبقى التطبيق معلّقاً على طلب Gemini.
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), 25000);

  let response;
  let text;

  try {
    response = await fetch(
      `${GEMINI_HOST}/v1beta/models/${model}:generateContent`,
      {
        method: 'POST',

        headers: {
          'Content-Type': 'application/json',
          'x-goog-api-key': key
        },

        body: JSON.stringify(geminiRequest),
        signal: controller.signal
      }
    );

    text = await response.text();
  } catch (error) {
    // لا نعيد نص الخطأ الخام لأنه قد يحتوي تفاصيل من الطلب.
    const timedOut = error?.name === 'AbortError';
    return json({
      error: {
        message: timedOut ? 'Gemini request timed out' : 'Gemini request failed'
      }
    }, timedOut ? 504 : 502);
  } finally {
    clearTimeout(timer);
  }

  return new Response(text, {
    status: response.status,

    headers: {
      'Content-Type': 'application/json; charset=utf-8',
      ...CORS
    }
  });
}

export default {
  async fetch(request, env, ctx) {
    const url = new URL(request.url);

    if (request.method === 'OPTIONS') {
      return new Response(null, {
        status: 204,
        headers: CORS
      });
    }

    try {
      if (url.pathname === '/status') {
        const probe = await fetchJson(
          `${ESPN_HOST}/apis/site/v2/sports/soccer/eng.1/scoreboard?limit=1`,
          {
            timeoutMs: 5000,
            retries: 0
          }
        );

        return json({
          ok: true,

          providers: {
            espn: {
              ok: true,

              eventsReturned:
                Array.isArray(probe.events)
                  ? probe.events.length
                  : 0
            }
          },

          timestamp: new Date().toISOString()
        });
      }

      if (url.pathname === '/fixtures') {
        return await handleFixtures(url);
      }

      if (url.pathname === '/injuries') {
        return await handleInjuries(url);
      }

      if (url.pathname === '/match-stats') {
        return await handleMatchStats(url);
      }

      if (url.pathname === '/result') {
        return await handleResult(url);
      }

      if (url.pathname === '/elo') {
        return await handleElo(url);
      }
      
      if (url.pathname === '/predictions') {
        return await handlePredictions(url);
      }

      if (url.pathname === '/ai') {
        return await handleAi(request);
      }

      return json({
        error: { message: 'Not found' },

        routes: [
          '/status',
          '/fixtures',
          '/injuries?fixture=ID',
          '/match-stats?fixture=ID',
          '/elo?home=HOME_ID&away=AWAY_ID',
          '/predictions?fixture=ID',
          '/result?fixture=ID',
          '/ai'
        ]
      }, 404);

    } catch (error) {
      return json({
        error: { message: String(error?.message || error) },
        route: url.pathname
      }, 502);
    }
  }
};
