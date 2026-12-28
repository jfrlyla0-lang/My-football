// SYNTHETIC: اختبارات منطق الدوال فقط. البيانات هنا مصطنعة ولا تمثل شكل ESPN الحقيقي.
import worker from '../worker/worker.mjs';
import assert from 'node:assert/strict';
const routes = new Map();
const calls = [];
globalThis.fetch = async (url) => {
  calls.push(String(url));
  const exact = String(url);
  const parsed = new URL(exact);
  const base = `${parsed.origin}${parsed.pathname}`;
  const body = routes.has(exact) ? routes.get(exact) : routes.get(base);
  if (body === undefined) return new Response('{"error":"no route"}', { status: 404 });
  return new Response(JSON.stringify(body), { status: 200 });
};

const comp = (date, status, home, away, extra = {}) => ({
  date, status: { type: { name: status } }, ...extra,
  competitors: [
    { homeAway: 'home', team: { id: home.id }, score: String(home.score), ...(home.extra || {}) },
    { homeAway: 'away', team: { id: away.id }, score: String(away.score), ...(away.extra || {}) }
  ]
});
const ev = (id, date, status, home, away, extra) => ({ id: String(id), date, competitions: [comp(date, status, home, away, extra)] });
const sched = teamId => `https://site.api.espn.com/apis/site/v2/sports/soccer/all/teams/${teamId}/schedule`;
const summ = id => `https://site.api.espn.com/apis/site/v2/sports/soccer/all/summary?event=${id}`;

function fixtureSummary(id, homeId, awayId, date) {
  routes.set(summ(id), { header: { id: String(id), season: { year: 2026 }, competitions: [{ date, status: { type: { name: 'STATUS_SCHEDULED' } },
    competitors: [{ homeAway: 'home', team: { id: String(homeId) } }, { homeAway: 'away', team: { id: String(awayId) } }] }] } });
}

async function predict(fixtureId) {
  const res = await worker.fetch(new Request(`https://w.test/predictions?fixture=${fixtureId}`), {}, {});
  return (await res.json()).response[0];
}

// ---------- سيناريو 1: حد العينة 4، FT، AET بنتيجة 90 دقيقة، عدم استدعاء ملخص لـFT ----------
fixtureSummary(999, 1, 2, '2026-10-20T18:00:00Z');
routes.set(sched(1), { events: [
  ev(101, '2026-10-01T18:00:00Z', 'STATUS_FULL_TIME', { id: 1, score: 2 }, { id: 50, score: 0 }),
  ev(102, '2026-10-03T18:00:00Z', 'STATUS_FULL_TIME', { id: 1, score: 1 }, { id: 51, score: 1 }),
  ev(103, '2026-10-05T18:00:00Z', 'STATUS_FINAL_AET', { id: 1, score: 3 }, { id: 52, score: 2 }),
  ev(104, '2026-10-07T18:00:00Z', 'STATUS_FULL_TIME', { id: 1, score: 0 }, { id: 53, score: 1 }),
  ev(105, '2026-10-09T18:00:00Z', 'STATUS_FULL_TIME', { id: 1, score: 4 }, { id: 54, score: 0 }),
  ev(106, '2026-10-25T18:00:00Z', 'STATUS_FULL_TIME', { id: 1, score: 5 }, { id: 55, score: 5 }), // مستقبلية
  ev(999, '2026-10-20T18:00:00Z', 'STATUS_SCHEDULED', { id: 1, score: null }, { id: 2, score: null }) // المباراة الحالية
]});
routes.set(summ(103), { header: { id: '103', competitions: [{ date: '2026-10-05T18:00:00Z',
  status: { type: { name: 'STATUS_FINAL_AET' } },
  competitors: [
    { homeAway: 'home', team: { id: '1' }, score: '3', linescores: [{ value: 1 }, { value: 0 }, { value: 1 }, { value: 1 }] },
    { homeAway: 'away', team: { id: '52' }, score: '2', linescores: [{ value: 0 }, { value: 1 }, { value: 0 }, { value: 1 }] }
  ] }] } });
routes.set(sched(2), { events: [
  ev(201, '2026-10-02T18:00:00Z', 'STATUS_FULL_TIME', { id: 60, score: 0 }, { id: 2, score: 1 }),
  ev(202, '2026-10-04T18:00:00Z', 'STATUS_FULL_TIME', { id: 61, score: 2 }, { id: 2, score: 2 }),
  ev(203, '2026-10-06T18:00:00Z', 'STATUS_FULL_TIME', { id: 62, score: 3 }, { id: 2, score: 0 }),
  ev(204, '2026-10-08T18:00:00Z', 'STATUS_FULL_TIME', { id: 63, score: 1 }, { id: 2, score: 1 })
]});

const p1 = await predict(999);
// الفريق 1: FT (2,1,0,4) + AET بـ90 دقيقة (1-1) + FT (1,0)... المتوقع: (2+1+1+0+4)/5 = 1.6 و(0+1+1+1+0)/5 = 0.6
assert.equal(p1.teams.home.last_5.goals.for.average, 1.6, 'home GF must use 90-minute AET score (1), not 3');
assert.equal(p1.teams.home.last_5.goals.against.average, 0.6, 'home GA must use 90-minute AET score (1), not 2');
assert.equal(p1.dataQuality.homeSampleSize, 5);
assert.equal(p1.teams.away.last_5.goals.for.average, 1.0);
assert.equal(p1.teams.away.last_5.goals.against.average, 1.5);
assert.equal(p1.dataQuality.awaySampleSize, 4);
assert.ok(!calls.some(u => u.includes('summary?event=101')), 'FT must not request a summary');
assert.ok(calls.some(u => u.includes('summary?event=103')), 'AET must request a summary');
console.log('PASS 1: FT uses final score; AET uses 90-min; future/current excluded; min sample 4 accepted');

// ---------- سيناريو 2: AET غير مُثبتة تُستبعد وتنتقل النافذة إلى الأقدم ----------
fixtureSummary(998, 3, 2, '2026-10-20T18:00:00Z');
routes.set(sched(3), { events: [
  ev(301, '2026-10-14T18:00:00Z', 'STATUS_FINAL_AET', { id: 3, score: 2 }, { id: 70, score: 1 }),
  ev(302, '2026-10-12T18:00:00Z', 'STATUS_FULL_TIME', { id: 3, score: 1 }, { id: 71, score: 0 }),
  ev(303, '2026-10-10T18:00:00Z', 'STATUS_FULL_TIME', { id: 3, score: 0 }, { id: 72, score: 0 }),
  ev(304, '2026-10-08T18:00:00Z', 'STATUS_FULL_TIME', { id: 3, score: 2 }, { id: 73, score: 1 }),
  ev(305, '2026-10-06T18:00:00Z', 'STATUS_FULL_TIME', { id: 3, score: 3 }, { id: 74, score: 0 }),
  ev(306, '2026-10-04T18:00:00Z', 'STATUS_FULL_TIME', { id: 3, score: 1 }, { id: 75, score: 1 }),
  ev(307, '2026-10-02T18:00:00Z', 'STATUS_FULL_TIME', { id: 3, score: 0 }, { id: 76, score: 2 })
]});
routes.set(summ(301), { header: { id: '301', competitions: [{ date: '2026-10-14T18:00:00Z',
  status: { type: { name: 'STATUS_FINAL_AET' } },
  competitors: [{ homeAway: 'home', team: { id: '3' }, score: '2' }, { homeAway: 'away', team: { id: '70' }, score: '1' }] }] }, keyEvents: [] });
const p2 = await predict(998);
// أول خمس FT مؤهلة: 1-0، 0-0، 2-1، 3-0، 1-1 => GF=(1+0+2+3+1)/5=1.4، GA=(0+0+1+0+1)/5=0.4
assert.equal(p2.teams.home.last_5.goals.for.average, 1.4);
assert.equal(p2.teams.home.last_5.goals.against.average, 0.4);
assert.equal(p2.dataQuality.homeSampleSize, 5);
console.log('PASS 2: unproven AET excluded; window continues to older FT matches');

// ---------- سيناريو 3: PEN تُحسب من keyEvents (بدون linescores)، وركلات الترجيح مستبعدة ----------
fixtureSummary(996, 5, 2, '2026-10-20T18:00:00Z');
routes.set(sched(5), { events: [
  ev(401, '2026-10-12T18:00:00Z', 'STATUS_FINAL_PEN', { id: 5, score: 1 }, { id: 80, score: 1 }),
  ev(402, '2026-10-10T18:00:00Z', 'STATUS_FULL_TIME', { id: 5, score: 2 }, { id: 81, score: 0 }),
  ev(403, '2026-10-08T18:00:00Z', 'STATUS_FULL_TIME', { id: 5, score: 0 }, { id: 82, score: 0 }),
  ev(404, '2026-10-06T18:00:00Z', 'STATUS_FULL_TIME', { id: 5, score: 1 }, { id: 83, score: 2 }),
  ev(405, '2026-10-04T18:00:00Z', 'STATUS_FULL_TIME', { id: 5, score: 3 }, { id: 84, score: 1 })
]});
routes.set(summ(401), { header: { id: '401', competitions: [{ date: '2026-10-12T18:00:00Z',
  status: { type: { name: 'STATUS_FINAL_PEN' } },
  competitors: [
    { homeAway: 'home', team: { id: '5' }, score: '1', shootoutScore: 4 },
    { homeAway: 'away', team: { id: '80' }, score: '1', shootoutScore: 3 }] }] },
  keyEvents: [
    { scoringPlay: true, shootout: false, team: { id: '5' }, period: { number: 1 }, clock: { displayValue: "30'" } },
    { scoringPlay: true, shootout: false, team: { id: '80' }, period: { number: 2 }, clock: { displayValue: "80'" } },
    { scoringPlay: true, shootout: true, team: { id: '5' }, period: { number: 5 }, clock: { displayValue: "" } }
  ] });
const p3 = await predict(996);
// PEN: 90 دقيقة = 1-1، الترجيح مستبعد. الأربع FT: 2,0,1,3 و0,2,... المحسوب: GF=(1+2+0+1+3)/5=1.4، GA=(1+0+0+2+1)/5=0.8
assert.equal(p3.teams.home.last_5.goals.for.average, 1.4);
assert.equal(p3.teams.home.last_5.goals.against.average, 0.8);
console.log('PASS 3: PEN uses 90-minute score from keyEvents; shootout excluded');

// ---------- سيناريو 4: حد العينة 3 يُرفض (المعدلات null) ----------
fixtureSummary(997, 4, 2, '2026-10-20T18:00:00Z');
routes.set(sched(4), { events: [
  ev(501, '2026-10-01T18:00:00Z', 'STATUS_FULL_TIME', { id: 4, score: 2 }, { id: 90, score: 0 }),
  ev(502, '2026-10-03T18:00:00Z', 'STATUS_FULL_TIME', { id: 4, score: 1 }, { id: 91, score: 0 }),
  ev(503, '2026-10-05T18:00:00Z', 'STATUS_FULL_TIME', { id: 4, score: 0 }, { id: 92, score: 0 })
]});
const p4 = await predict(997);
assert.equal(p4.teams.home.last_5.goals.for.average, null, 'sample 3 must yield null averages');
assert.equal(p4.dataQuality.homeSampleSize, 3);
assert.equal(p4.dataQuality.minimumSampleSize, 4);
console.log('PASS 4: sample of 3 rejected (averages null)');


// ---------- سيناريو 5: دمج الموسم السابق والحالي، إزالة التكرار، وحد الثلاث ساعات ----------
fixtureSummary(995, 7, 8, '2026-10-20T18:00:00Z');
const prev7 = [
  ev(701, '2025-05-01T12:00:00Z', 'STATUS_FULL_TIME', { id: 7, score: 1 }, { id: 80, score: 0 }),
  ev(702, '2025-05-03T12:00:00Z', 'STATUS_FULL_TIME', { id: 7, score: 2 }, { id: 81, score: 0 }),
  ev(703, '2025-05-05T12:00:00Z', 'STATUS_FULL_TIME', { id: 7, score: 3 }, { id: 82, score: 0 })
];
const curr7 = [
  ev(703, '2025-05-05T12:00:00Z', 'STATUS_FULL_TIME', { id: 7, score: 4 }, { id: 82, score: 0 }), // تكرار؛ الحالي له الأولوية
  ev(704, '2026-10-10T12:00:00Z', 'STATUS_FULL_TIME', { id: 7, score: 0 }, { id: 83, score: 1 }),
  ev(705, '2026-10-20T14:59:00Z', 'STATUS_FULL_TIME', { id: 7, score: 1 }, { id: 84, score: 0 }), // قبل الحد بدقيقة: مقبولة
  ev(706, '2026-10-20T15:00:00Z', 'STATUS_FULL_TIME', { id: 7, score: 9 }, { id: 85, score: 0 }) // عند الحد تماماً: مستبعدة
];
routes.set(`${sched(7)}?season=2025`, { events: prev7 });
routes.set(`${sched(7)}?season=2026`, { events: curr7 });
// الفريق الضيف: خمس مباريات متاحة موزعة على الموسمين.
routes.set(`${sched(8)}?season=2025`, { events: [
  ev(801, '2025-05-01T12:00:00Z', 'STATUS_FULL_TIME', { id: 90, score: 0 }, { id: 8, score: 1 }),
  ev(802, '2025-05-03T12:00:00Z', 'STATUS_FULL_TIME', { id: 91, score: 0 }, { id: 8, score: 2 })
] });
routes.set(`${sched(8)}?season=2026`, { events: [
  ev(803, '2026-10-10T12:00:00Z', 'STATUS_FULL_TIME', { id: 92, score: 0 }, { id: 8, score: 0 }),
  ev(804, '2026-10-18T12:00:00Z', 'STATUS_FULL_TIME', { id: 93, score: 0 }, { id: 8, score: 1 })
] });
const p5 = await predict(995);
assert.equal(p5.dataQuality.homeSampleSize, 5, 'previous and current seasons merge, duplicate counted once');
assert.equal(p5.teams.home.last_5.goals.for.average, 1.6, 'current-season duplicate overrides previous-season duplicate; 3h boundary enforced');
assert.ok(calls.some(u => u.includes('/schedule?season=2025')), 'previous season schedule requested');
assert.ok(calls.some(u => u.includes('/schedule?season=2026')), 'current season schedule requested');
console.log('PASS 5: seasons merged, duplicate removed, current data wins, 3-hour cutoff enforced');

console.log('ALL SYNTHETIC FUNCTION TESTS PASSED');
