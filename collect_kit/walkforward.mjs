
#!/usr/bin/env node
// Walk-forward لمحرك poisson-v2 (بلا أوزان) على نتائج 90 دقيقة. لا تدريب ولا معايرة هنا.
// Node 18+ بلا أي حزم.
//   node walkforward.mjs collect  --from 2026-08-01 --to 2026-12-26 --out data
//   node walkforward.mjs audit    --out data
//   node walkforward.mjs evaluate --out data --approve <بصمة dataset> [--include-b]

import { createHash } from 'node:crypto';
import { mkdirSync, readFileSync, writeFileSync, existsSync, renameSync } from 'node:fs';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';

const BASE = 'https://site.api.espn.com/apis/site/v2/sports/soccer';

export const LEAGUES = [
  'uefa.champions', 'uefa.europa', 'afc.champions',
  'eng.1', 'eng.2', 'esp.1', 'ita.1', 'ger.1',
  'fra.1', 'por.1', 'ned.1', 'tur.1', 'ksa.1',
  'sco.1', 'bel.1', 'caf.nations'
];

export const CFG = {
  engine: 'poisson-v2',
  lastN: 10,
  minSample: 3,
  maxLambda: 6,
  maxGoals: 12,
  periodBStart: '2026-10-17',
  historyGapHours: 3
};

const REGULAR = new Set(['STATUS_FULL_TIME', 'STATUS_FINAL']);
const EXTENDED = new Set(['STATUS_FINAL_AET', 'STATUS_FINAL_PEN']);

const sha = s => createHash('sha256').update(s).digest('hex');

const int = v => {
  const raw = v && typeof v === 'object'
    ? (v.value ?? v.displayValue)
    : v;

  if (raw === null || raw === undefined || raw === '') return null;

  const n = Number(raw);
  return Number.isInteger(n) && n >= 0 ? n : null;
};

export const statusName = (event, comp) =>
  comp?.status?.type?.name ?? event?.status?.type?.name ?? '';

function sides(comp) {
  const home = comp?.competitors?.find(c => c.homeAway === 'home');
  const away = comp?.competitors?.find(c => c.homeAway === 'away');

  const id = c => String(c?.team?.id ?? c?.id ?? '');

  return home && away && id(home) && id(away)
    ? { home, away, homeId: id(home), awayId: id(away) }
    : null;
}

// نتيجة 90 دقيقة، أو {reason} إن تعذر إثباتها.
export function score90(comp, status, events) {
  const s = sides(comp);

  if (!s) return { reason: 'no-competitors' };

  const final = [int(s.home.score), int(s.away.score)];

  if (final.includes(null)) return { reason: 'no-score' };

  if (REGULAR.has(status)) {
    return { score: final, method: 'full-time' };
  }

  if (!EXTENDED.has(status)) {
    return { reason: `status:${status || 'unknown'}` };
  }

  // 1) أهداف كل شوط، فقط إذا طابق مجموعها النتيجة النهائية
  const lines = [s.home, s.away].map(c =>
    (c.linescores ?? []).map(l => int(l?.displayValue ?? l?.value))
  );

  let byLines = null;

  const complete = lines.every((l, i) =>
    l.length >= 2 && !l.includes(null)
  );

  if (complete && lines[0].length === lines[1].length) {
    let l = lines;

    // قد تُرسل ركلات الترجيح كفترة أخيرة
    const pens = [
      int(s.home.shootoutScore ?? s.home.score?.shootoutScore),
      int(s.away.shootoutScore ?? s.away.score?.shootoutScore)
    ];

    if (
      l[0].length % 2 &&
      l[0].at(-1) === pens[0] &&
      l[1].at(-1) === pens[1]
    ) {
      l = l.map(x => x.slice(0, -1));
    }

    if (
      l.every((x, i) =>
        x.reduce((a, b) => a + b, 0) === final[i]
      )
    ) {
      byLines = l.map(x => x[0] + x[1]);
    }
  }

  // 2) أحداث الأهداف، فقط إذا غطت كل أهداف المباراة
  let byEvents = null;

  if (Array.isArray(events)) {
    const all = [0, 0];
    const reg = [0, 0];
    let ok = true;

    for (const e of events) {
      if (e?.scoringPlay !== true || e.shootout === true) continue;

      const side = [s.homeId, s.awayId].indexOf(String(e.team?.id));
      const period = Number(e.period?.number);
      const minute = Number(
        /^\s*(\d+)/.exec(e.clock?.displayValue ?? '')?.[1] ?? NaN
      );

      if (side < 0 || (!period && !Number.isFinite(minute))) {
        ok = false;
        break;
      }

      all[side]++;

      if (period ? period <= 2 : minute <= 90) {
        reg[side]++;
      }
    }

    if (ok && all[0] === final[0] && all[1] === final[1]) {
      byEvents = reg;
    }
  }

  if (
    byLines &&
    byEvents &&
    String(byLines) !== String(byEvents)
  ) {
    return { reason: 'sources-disagree' };
  }

  if (byLines) return { score: byLines, method: 'linescores' };
  if (byEvents) return { score: byEvents, method: 'events' };

  return { reason: 'unproven-90' };
}

export function history(schedule, teamId, target, details) {
  const cutoff =
    Date.parse(target.date) - CFG.historyGapHours * 3600e3;

  const past = (schedule?.events ?? [])
    .filter(e =>
      String(e.id) !== String(target.id) &&
      Date.parse(e.date) <= cutoff
    )
    .sort((a, b) => Date.parse(b.date) - Date.parse(a.date));

  const out = [];
  const skipped = [];

  for (const e of past) {
    if (out.length === CFG.lastN) break;

    const comp = e.competitions?.[0];
    const status = statusName(e, comp);

    if (!REGULAR.has(status) && !EXTENDED.has(status)) continue;

    const s = sides(comp);

    if (!s || ![s.homeId, s.awayId].includes(String(teamId))) {
      continue;
    }

    const d = EXTENDED.has(status)
      ? details(String(e.id))
      : null;

    const r = d
      ? score90(d.comp, status, d.events)
      : score90(comp, status);

    if (!r.score) {
      skipped.push({ id: e.id, reason: r.reason });
      continue;
    }

    const at = s.homeId === String(teamId) ? 0 : 1;

    out.push({
      id: String(e.id),
      date: e.date,
      league: e.league?.slug ?? '',
      venue: at === 0 ? 'home' : 'away',
      gf: r.score[at],
      ga: r.score[1 - at]
    });
  }

  return { matches: out, skipped };
}

export function predict(homeHist, awayHist, { venueAware = false } = {}) {
  if (
    homeHist.length < CFG.minSample ||
    awayHist.length < CFG.minSample
  ) {
    return null;
  }

  let h = homeHist;
  let a = awayHist;

  if (venueAware) {
    h = homeHist.filter(m => m.venue === 'home');
    a = awayHist.filter(m => m.venue === 'away');

    if (h.length < 2 || a.length < 2) return null;
  }

  const avg = (matches, key) =>
    Number((
      matches.reduce((s, m) => s + m[key], 0) / matches.length
    ).toFixed(3));

  const clamp = v =>
    Math.min(CFG.maxLambda, Math.max(0, v));

  const lh = clamp((avg(h, 'gf') + avg(a, 'ga')) / 2);
  const la = clamp((avg(a, 'gf') + avg(h, 'ga')) / 2);

  const pmf = l => {
    const p = [Math.exp(-l)];

    for (let k = 1; k <= CFG.maxGoals; k++) {
      p.push(p[k - 1] * l / k);
    }

    return p;
  };

  const x = pmf(lh);
  const y = pmf(la);

  const p = [0, 0, 0];
  let over25 = 0;
  let btts = 0;
  let total = 0;

  x.forEach((home, hg) =>
    y.forEach((away, ag) => {
      const q = home * away;

      total += q;
      p[hg > ag ? 0 : hg === ag ? 1 : 2] += q;

      if (hg + ag > 2) over25 += q;
      if (hg && ag) btts += q;
    })
  );

  return {
    lambdaHome: lh,
    lambdaAway: la,
    p: p.map(v => v / total),
    over25: over25 / total,
    btts: btts / total
  };
}

function store(out) {
  const raw = join(out, 'raw');

  mkdirSync(raw, { recursive: true });

  const path = url =>
    join(raw, sha(url).slice(0, 24) + '.json');

  return {
    path,
    read: url =>
      existsSync(path(url))
        ? JSON.parse(readFileSync(path(url), 'utf8'))
        : null
  };
}

async function get(st, url, log) {
  let rec = st.read(url);

  if (!rec) {
    let body;
    let error;

    for (let i = 0; i < 3; i++) {
      try {
        const r = await fetch(url, {
          headers: { Accept: 'application/json' },
          signal: AbortSignal.timeout(20000)
        });

        if (!r.ok) throw new Error('HTTP ' + r.status);

        body = await r.text();
        JSON.parse(body);
        break;
      } catch (e) {
        body = undefined;
        error = String(e.message || e);

        await new Promise(s =>
          setTimeout(s, 1500 * (i + 1))
        );
      }
    }

    if (body === undefined) {
      log.failed.push({ url, error });
      return null;
    }

    rec = {
      url,
      fetchedAt: new Date().toISOString(),
      sha256: sha(body),
      body
    };

    writeFileSync(
      st.path(url) + '.tmp',
      JSON.stringify(rec)
    );

    renameSync(
      st.path(url) + '.tmp',
      st.path(url)
    );

    await new Promise(s => setTimeout(s, 250));
  }

  log.files.push({
    url,
    fetchedAt: rec.fetchedAt,
    sha256: rec.sha256
  });

  return JSON.parse(rec.body);
}

const day = d =>
  d.toISOString().slice(0, 10).replaceAll('-', '');

const scheduleUrl = (team, season) =>
  `${BASE}/all/teams/${team}/schedule?season=${season}`;

const summaryUrl = id =>
  `${BASE}/all/summary?event=${id}`;

const detailsFrom = summary =>
  summary && {
    comp: summary.header?.competitions?.[0],
    events: summary.keyEvents
  };

async function collect(out, from, to) {
  if (
    !/^\d{4}-\d{2}-\d{2}$/.test(from ?? '') ||
    !/^\d{4}-\d{2}-\d{2}$/.test(to ?? '')
  ) {
    throw new Error('--from و --to بصيغة YYYY-MM-DD');
  }

  const st = store(out);
  const log = { files: [], failed: [] };
  const targets = new Map();

  // يوم زيادة من الطرفين لأن تجميع ESPN للأيام قد يختلف عن UTC
  for (
    let t = Date.parse(from) - 864e5;
    t <= Date.parse(to) + 864e5;
    t += 864e5
  ) {
    for (const league of LEAGUES) {
      const data = await get(
        st,
        `${BASE}/${league}/scoreboard?dates=${day(new Date(t))}`,
        log
      );

      for (const e of data?.events ?? []) {
        const d = String(e.date).slice(0, 10);
        const comp = e.competitions?.[0];
        const s = sides(comp);
        const season =
          e.season?.year ?? data.leagues?.[0]?.season?.year;

        if (
          d >= from &&
          d <= to &&
          s &&
          season &&
          e.competitions?.[0]
        ) {
          targets.set(String(e.id), {
            id: String(e.id),
            date: e.date,
            league,
            season,
            status: statusName(e, comp),
            homeId: s.homeId,
            awayId: s.awayId,
            comp
          });
        }
      }
    }

    process.stderr.write(
      `\r${day(new Date(t))}  مباريات: ${targets.size}   `
    );
  }

  const keys = new Set(
    [...targets.values()].flatMap(m => [
      `${m.homeId}:${m.season}`,
      `${m.awayId}:${m.season}`,
      `${m.homeId}:${Number(m.season) - 1}`,
      `${m.awayId}:${Number(m.season) - 1}`
    ])
  );

  const extended = new Set(
    [...targets.values()]
      .filter(m => EXTENDED.has(m.status))
      .map(m => m.id)
  );

  let n = 0;

  for (const key of keys) {
    const data = await get(
      st,
      scheduleUrl(...key.split(':')),
      log
    );

    for (const e of data?.events ?? []) {
      if (
        EXTENDED.has(
          statusName(e, e.competitions?.[0])
        )
      ) {
        extended.add(String(e.id));
      }
    }

    process.stderr.write(
      `\rجداول الفرق ${++n}/${keys.size}   `
    );
  }

  for (const id of extended) {
    await get(st, summaryUrl(id), log);
  }

  const manifest = {
    collectedAt: new Date().toISOString(),
    from,
    to,
    config: CFG,
    leagues: LEAGUES,
    targets: [...targets.values()],
    files: log.files,
    failed: log.failed
  };

  writeFileSync(
    join(out, 'manifest.json'),
    JSON.stringify(manifest, null, 1)
  );

  console.log(
    `\nتم. الملفات: ${log.files.length}، الفاشلة: ${log.failed.length}. شغّل الآن: audit`
  );
}

// ---------------- التوثيق ----------------
export function buildDataset(manifest, read) {
  const json = url => {
    const r = read(url);

    if (!r) return null;

    if (sha(r.body) !== r.sha256) {
      throw new Error('ملف خام تغيّر: ' + url);
    }

    return JSON.parse(r.body);
  };

  const details = id =>
    detailsFrom(json(summaryUrl(id))) || { comp: null };

  // جدول الموسم الحالي + السابق (بدون تكرار حسب المعرّف)
  const withPrior = (team, season) => {
    const cur = json(scheduleUrl(team, season));

    if (!cur) return null;

    const prev = json(
      scheduleUrl(team, Number(season) - 1)
    );

    priorSeen.set(`${team}:${season}`, !!prev);

    const byId = new Map();

    for (const e of [
      ...(prev?.events ?? []),
      ...(cur.events ?? [])
    ]) {
      byId.set(String(e.id), e);
    }

    return { events: [...byId.values()] };
  };

  const rows = [];
  const excluded = {};
  const historySkipped = {};
  const methods = {};
  const leagues = {};
  const extEx = {};
  const targetsByLeague = {};
  const priorSeen = new Map();

  let friendlies = 0;
  let used = 0;

  const count = (o, k) => {
    o[k] = (o[k] ?? 0) + 1;
  };

  for (
    const m of [...manifest.targets].sort(
      (a, b) =>
        Date.parse(a.date) - Date.parse(b.date) ||
        a.id.localeCompare(b.id)
    )
  ) {
    const d = EXTENDED.has(m.status)
      ? details(m.id)
      : null;

    count(targetsByLeague, m.league);

    const actual = d
      ? score90(d.comp, m.status, d.events)
      : score90(m.comp, m.status);

    if (!actual.score) {
      count(excluded, 'target ' + actual.reason);

      if (EXTENDED.has(m.status)) {
        count(extEx, actual.reason);
      }

      continue;
    }

    const hs = withPrior(m.homeId, m.season);
    const as = withPrior(m.awayId, m.season);

    if (!hs || !as) {
      count(excluded, 'missing-schedule');
      continue;
    }

    const h = history(hs, m.homeId, m, details);
    const a = history(as, m.awayId, m, details);

    for (const x of [...h.skipped, ...a.skipped]) {
      count(historySkipped, x.reason);
    }

    if (
      h.matches.length < CFG.minSample ||
      a.matches.length < CFG.minSample
    ) {
      count(excluded, 'sample<3');
      continue;
    }

    for (const x of [...h.matches, ...a.matches]) {
      used++;

      if (/friendly/.test(x.league)) {
        friendlies++;
      }
    }

    count(methods, actual.method);
    count(leagues, m.league);

    rows.push({
      id: m.id,
      date: m.date,
      league: m.league,
      season: m.season,
      actual: actual.score,
      method: actual.method,
      home: h.matches,
      away: a.matches
    });
  }

  const priorVals = [...priorSeen.values()];

  const priorSeason = {
    present: priorVals.filter(Boolean).length,
    missing: priorVals.filter(v => !v).length
  };

  return {
    rows,
    excluded,
    historySkipped,
    methods,
    leagues,
    friendlies,
    used,
    extEx,
    targetsByLeague,
    priorSeason
  };
}

function load(out) {
  const manifest = JSON.parse(
    readFileSync(join(out, 'manifest.json'), 'utf8')
  );

  const data = buildDataset(manifest, store(out).read);

  return {
    manifest,
    data,
    fingerprint: sha(JSON.stringify(data.rows))
  };
}

function audit(out) {
  const { manifest, data, fingerprint } = load(out);

  const a = data.rows.filter(
    r => r.date.slice(0, 10) < CFG.periodBStart
  ).length;

  writeFileSync(
    join(out, 'dataset.jsonl'),
    data.rows.map(r => JSON.stringify(r)).join('\n') + '\n'
  );

  const report = [
    '# توثيق البيانات',
    `المصدر: ${BASE}`,
    `الجمع: ${manifest.collectedAt}`,
    `المجال: ${manifest.from} إلى ${manifest.to}`,
    `الإعدادات: ${JSON.stringify(CFG)}`,
    `مباريات مرشحة: ${manifest.targets.length}`,
    `مباريات صالحة: ${data.rows.length} (A: ${a}، B: ${data.rows.length - a})`,
    `المستبعدة: ${JSON.stringify(data.excluded)}`,
    `مستبعدة من تاريخ الفرق: ${JSON.stringify(data.historySkipped)}`,
    `طريقة نتيجة 90: ${JSON.stringify(data.methods)}`,
    `الدوريات (مباريات صالحة): ${JSON.stringify(data.leagues)}`,
    `مرشحة لكل دوري: ${JSON.stringify(data.targetsByLeague)}`,
    `دوريات الـ16 بلا أي مباراة صالحة: ${JSON.stringify(LEAGUES.filter(l => !data.leagues[l]))}`,
    `استبعاد AET/PEN لعدم إثبات 90 دقيقة: ${JSON.stringify(data.extEx)}`,
    `جداول الموسم السابق للفرق (موجود/مفقود): ${JSON.stringify(data.priorSeason)}`,
    `نسبة الوديات داخل العينات: ${data.used ? (100 * data.friendlies / data.used).toFixed(1) : 0}%`,
    `ملفات خام: ${manifest.files.length}، طلبات فاشلة: ${manifest.failed.length}`,
    `بصمة dataset: ${fingerprint}`
  ].join('\n\n');

  writeFileSync(
    join(out, 'data_report.md'),
    report + '\n'
  );

  console.log(report);
}

export function score(rows, lastN = CFG.lastN) {
  const seen = [0, 0, 0];
  const res = [];

  const ordered = [...rows].sort(
    (a, b) => Date.parse(a.date) - Date.parse(b.date)
  );

  let queue = [];

  for (const r of ordered) {
    const today = r.date.slice(0, 10);

    for (const q of queue.filter(q => q.day < today)) {
      seen[q.y]++;
    }

    queue = queue.filter(q => q.day >= today);

    const y =
      r.actual[0] > r.actual[1]
        ? 0
        : r.actual[0] === r.actual[1] ? 1 : 2;

    const n = seen[0] + seen[1] + seen[2];

    const base = seen.map(c => (c + 1) / (n + 3));

    const m = predict(
      r.home.slice(0, lastN),
      r.away.slice(0, lastN)
    );

    queue.push({ day: today, y });

    const metrics = p => ({
      logLoss: -Math.log(Math.max(p[y], 1e-15)),
      brier: p.reduce(
        (s, v, i) => s + (v - (i === y)) ** 2,
        0
      ),
      hit: Number(
        p.indexOf(Math.max(...p)) === y
      )
    });

    res.push({
      day: today,
      model: metrics(m.p),
      baseline: metrics(base)
    });
  }

  return res;
}

export function summarize(res) {
  if (!res.length) return { n: 0 };

  const mean = (who, k) =>
    res.reduce((s, r) => s + r[who][k], 0) / res.length;

  // bootstrap على مستوى اليوم، ببذرة ثابتة
  const days = Object.values(
    res.reduce((o, r) => {
      (o[r.day] ??= []).push(
        r.model.logLoss - r.baseline.logLoss
      );

      return o;
    }, {})
  );

  let seed = 12345;

  const rnd = () =>
    (seed = (seed * 48271) % 2147483647) / 2147483647;

  const boot = [];

  for (let i = 0; i < 4000; i++) {
    let s = 0;
    let n = 0;

    for (let j = 0; j < days.length; j++) {
      for (
        const v of days[
          Math.floor(rnd() * days.length)
        ]
      ) {
        s += v;
        n++;
      }
    }

    boot.push(s / n);
  }

  boot.sort((a, b) => a - b);

  const pick = who => ({
    logLoss: mean(who, 'logLoss'),
    brier: mean(who, 'brier'),
    accuracy: mean(who, 'hit')
  });

  return {
    n: res.length,
    model: pick('model'),
    baseline: pick('baseline'),
    logLossDiffCI95: [
      boot[100],
      boot[3899]
    ]
  };
}

function scoreVenueComparison(rows) {
  const ordered = [...rows].sort(
    (a, b) => Date.parse(a.date) - Date.parse(b.date)
  );

  const results = [];

  for (const r of ordered) {
    const actual =
      r.actual[0] > r.actual[1]
        ? 0
        : r.actual[0] === r.actual[1] ? 1 : 2;

    const baseline = predict(r.home, r.away);

    const separated = predict(
      r.home,
      r.away,
      { venueAware: true }
    );

    // إذا لم تتوفر مباراتان أرض ومباراتان خارج، نستخدم baseline.
    const eligible = separated !== null;
    const venue = eligible ? separated : baseline;

    const metrics = p => ({
      logLoss: -Math.log(
        Math.max(p[actual], 1e-15)
      ),
      brier: p.reduce(
        (sum, value, i) =>
          sum + (value - (i === actual ? 1 : 0)) ** 2,
        0
      ),
      accuracy: Number(
        p.indexOf(Math.max(...p)) === actual
      )
    });

    results.push({
      day: r.date.slice(0, 10),
      baseline: metrics(baseline.p),
      venue: metrics(venue.p),
      eligible
    });
  }

  return results;
}

function summarizeVenueComparison(rows) {
  if (!rows.length) return { n: 0 };

  const mean = (model, key) =>
    rows.reduce(
      (sum, r) => sum + r[model][key],
      0
    ) / rows.length;

  const baseline = {
    logLoss: mean('baseline', 'logLoss'),
    brier: mean('baseline', 'brier'),
    accuracy: mean('baseline', 'accuracy')
  };

  const venue = {
    logLoss: mean('venue', 'logLoss'),
    brier: mean('venue', 'brier'),
    accuracy: mean('venue', 'accuracy')
  };

  return {
    n: rows.length,
    eligible: rows.filter(r => r.eligible).length,
    fallback: rows.filter(r => !r.eligible).length,
    baseline,
    venue,
    differenceVenueMinusBaseline: {
      logLoss: venue.logLoss - baseline.logLoss,
      brier: venue.brier - baseline.brier,
      accuracy: venue.accuracy - baseline.accuracy
    }
  };
}

function evaluate(out, approve, includeB) {
  const { data, fingerprint } = load(out);

  if (approve !== fingerprint) {
    throw new Error(
      'راجع data_report.md أولاً، ثم مرّر --approve بالبصمة المكتوبة فيه.'
    );
  }

  // التقييم والاختيار على الفترة A فقط.
  const aRows = data.rows.filter(
    r => r.date.slice(0, 10) < CFG.periodBStart
  );

  const baselineResults = score(aRows);

  const windowComparison = {};

  for (const n of [5, 8, 10]) {
    windowComparison[`last${n}`] =
      summarize(score(aRows, n));
  }

  const venueResults = scoreVenueComparison(aRows);

  const result = {
    engine: CFG.engine,
    fingerprint,
    A: {
      baseline: summarize(baselineResults),
      windowComparison,
      venueComparison:
        summarizeVenueComparison(venueResults)
    }
  };

  // اختبار B مستقل: لا يغيّر اختيار إعدادات A.
  // نحسب baseline ومقارنة آخر 5 و8 و10 مباريات على B.
  if (includeB) {
    const bRows = data.rows.filter(
      r => r.date.slice(0, 10) >= CFG.periodBStart
    );

    const bWindowComparison = {};

    for (const n of [5, 8, 10]) {
      bWindowComparison[`last${n}`] =
        summarize(score(bRows, n));
    }

    result.B = {
      baseline: summarize(score(bRows)),
      windowComparison: bWindowComparison
    };
  }

  writeFileSync(
    join(out, 'results_A.json'),
    JSON.stringify(result, null, 1)
  );

  console.log(
    JSON.stringify(result, null, 1)
  );
}

if (
  process.argv[1] &&
  import.meta.url === pathToFileURL(process.argv[1]).href
) {
  const [cmd, ...rest] = process.argv.slice(2);

  const opt = k => {
    const i = rest.indexOf('--' + k);
    return i >= 0 ? rest[i + 1] : undefined;
  };

  const out = opt('out') ?? 'data';

  try {
    if (cmd === 'collect') {
      await collect(out, opt('from'), opt('to'));
    } else if (cmd === 'audit') {
      audit(out);
    } else if (cmd === 'evaluate') {
      evaluate(
        out,
        opt('approve'),
        rest.includes('--include-b')
      );
    } else {
      console.log(
        'الأوامر: collect | audit | evaluate'
      );
    }
  } catch (e) {
    console.error(e.message);
    process.exitCode = 1;
  }
}
