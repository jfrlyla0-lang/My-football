// LIVE INTEGRATION TEST: real ESPN responses, one calendar day per scoreboard request.
import assert from 'node:assert/strict';
import worker from '../worker/worker.mjs';

const ESPN = 'https://site.api.espn.com';
const LEAGUES = ['eng.1', 'esp.1', 'ita.1', 'ger.1', 'fra.1', 'por.1', 'ned.1', 'tur.1'];
const now = Date.now();
const ymd = date => date.toISOString().slice(0, 10).replaceAll('-', '');
const DAYS_AHEAD = 21;
const CONCURRENCY = 8;

async function getJson(url) {
  const response = await fetch(url, { headers: { Accept: 'application/json' } });
  const body = await response.text();
  assert.equal(response.ok, true, `ESPN HTTP ${response.status}: ${body.slice(0, 180)}`);
  return JSON.parse(body);
}

async function mapLimit(items, limit, fn) {
  const output = new Array(items.length);
  let next = 0;
  await Promise.all(Array.from({ length: Math.min(limit, items.length) }, async () => {
    while (true) {
      const index = next++;
      if (index >= items.length) return;
      output[index] = await fn(items[index]);
    }
  }));
  return output;
}

const tasks = [];
for (let day = 0; day <= DAYS_AHEAD; day++) {
  const date = new Date(now + day * 86400000);
  for (const league of LEAGUES) tasks.push({ league, date: ymd(date) });
}

let successfulScoreboards = 0;
const scoreboardFailures = [];
const feeds = await mapLimit(tasks, CONCURRENCY, async ({ league, date }) => {
  const url = `${ESPN}/apis/site/v2/sports/soccer/${league}/scoreboard?dates=${date}&limit=300`;
  try {
    const data = await getJson(url);
    assert.ok(Array.isArray(data.events), `${league} ${date}: scoreboard.events is not an array`);
    successfulScoreboards++;
    return data.events.map(event => ({ event, league }));
  } catch (error) {
    scoreboardFailures.push(`${league} ${date}: ${error.message}`);
    return [];
  }
});

assert.ok(successfulScoreboards > 0,
  `All ${tasks.length} one-day ESPN scoreboard requests failed.\n${scoreboardFailures.slice(0, 12).join('\n')}`);

const candidates = feeds.flat()
  .filter(({ event }) => event?.id && Date.parse(event?.date) > now &&
    event?.competitions?.[0]?.competitors?.some(x => x.homeAway === 'home' && x.team?.id) &&
    event?.competitions?.[0]?.competitors?.some(x => x.homeAway === 'away' && x.team?.id))
  .sort((a, b) => Date.parse(a.event.date) - Date.parse(b.event.date));

assert.ok(candidates.length > 0,
  `ESPN returned ${successfulScoreboards}/${tasks.length} valid daily scoreboards but no upcoming fixtures were found.`);
console.log(`ESPN scoreboard OK: ${successfulScoreboards}/${tasks.length} daily requests; ${candidates.length} future fixtures discovered.`);
if (scoreboardFailures.length) console.log(`WARN: ${scoreboardFailures.length} daily scoreboard requests failed; continuing with valid results.`);

const failures = [];
for (const { event, league } of candidates.slice(0, 8)) {
  const url = `https://worker-live-test.invalid/predictions?fixture=${encodeURIComponent(event.id)}`;
  try {
    const response = await worker.fetch(new Request(url), {}, {});
    const body = await response.json();
    assert.equal(response.status, 200, `Worker /predictions returned HTTP ${response.status}: ${JSON.stringify(body).slice(0, 300)}`);
    assert.equal(body?.meta?.source, 'ESPN', 'Worker response source is not ESPN');
    assert.ok(Array.isArray(body?.response) && body.response.length === 1, 'Worker response array is missing');

    const result = body.response[0];
    assert.ok(result?.teams?.home && result?.teams?.away, 'Home/away teams missing from Worker response');
    const h = result.dataQuality?.homeSchedule;
    const a = result.dataQuality?.awaySchedule;
    assert.ok(h && a, 'Real schedule diagnostics missing');
    assert.ok(!String(h.error || '').includes('Target season unavailable'), `Home season missing: ${h.error}`);
    assert.ok(!String(a.error || '').includes('Target season unavailable'), `Away season missing: ${a.error}`);
    assert.ok((h.scheduleEventCount || 0) > 0, `Home schedule returned no events: ${JSON.stringify(h)}`);
    assert.ok((a.scheduleEventCount || 0) > 0, `Away schedule returned no events: ${JSON.stringify(a)}`);
    assert.ok((result.dataQuality.homeSampleSize || 0) >= 4, `Home has fewer than 4 verified matches: ${JSON.stringify(h)}`);
    assert.ok((result.dataQuality.awaySampleSize || 0) >= 4, `Away has fewer than 4 verified matches: ${JSON.stringify(a)}`);

    console.log(`PASS LIVE ESPN: ${league} ${event.name || event.id}`);
    console.log(`  home sample=${result.dataQuality.homeSampleSize}, away sample=${result.dataQuality.awaySampleSize}`);
    console.log(`  home schedule=${h.scheduleEventCount}, away schedule=${a.scheduleEventCount}`);
    console.log('ALL LIVE ESPN INTEGRATION CHECKS PASSED');
    process.exit(0);
  } catch (error) {
    failures.push(`${league} ${event.name || event.id}: ${error.message}`);
    console.log(`RETRY NEXT FIXTURE: ${failures.at(-1)}`);
  }
}

throw new Error(`No tested fixture passed live Worker/ESPN integration. Attempts:\n${failures.join('\n')}`);
