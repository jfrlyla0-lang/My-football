// LIVE INTEGRATION TEST: uses real ESPN responses, not synthetic fixtures.
import assert from 'node:assert/strict';
import worker from '../worker/worker.mjs';

const ESPN = 'https://site.api.espn.com';
const LEAGUES = ['eng.1', 'esp.1', 'ita.1', 'ger.1', 'fra.1', 'por.1', 'ned.1', 'tur.1'];
const now = Date.now();
const ymd = date => date.toISOString().slice(0, 10).replaceAll('-', '');
const from = ymd(new Date(now));
const to = ymd(new Date(now + 21 * 86400000));

async function getJson(url) {
  const response = await fetch(url, { headers: { Accept: 'application/json' } });
  const body = await response.text();
  assert.equal(response.ok, true, `ESPN HTTP ${response.status}: ${body.slice(0, 160)}`);
  return JSON.parse(body);
}

const feeds = await Promise.all(LEAGUES.map(async league => {
  const url = `${ESPN}/apis/site/v2/sports/soccer/${league}/scoreboard?dates=${from}-${to}&limit=300`;
  try {
    const data = await getJson(url);
    assert.ok(Array.isArray(data.events), `${league}: scoreboard.events is not an array`);
    return data.events.map(event => ({ event, league }));
  } catch (error) {
    console.log(`WARN scoreboard ${league}: ${error.message}`);
    return [];
  }
}));

const candidates = feeds.flat()
  .filter(({ event }) => event?.id && Date.parse(event?.date) > now &&
    event?.competitions?.[0]?.competitors?.some(x => x.homeAway === 'home' && x.team?.id) &&
    event?.competitions?.[0]?.competitors?.some(x => x.homeAway === 'away' && x.team?.id))
  .sort((a, b) => Date.parse(a.event.date) - Date.parse(b.event.date));

assert.ok(candidates.length > 0, `No upcoming ESPN fixture found in ${LEAGUES.join(', ')} between ${from} and ${to}`);
console.log(`ESPN scoreboard OK: ${candidates.length} future fixtures discovered.`);

const failures = [];
for (const { event, league } of candidates.slice(0, 5)) {
  const url = `https://worker-live-test.invalid/predictions?fixture=${encodeURIComponent(event.id)}`;
  try {
    const response = await worker.fetch(new Request(url), {}, {});
    const body = await response.json();
    assert.equal(response.status, 200, `Worker /predictions returned HTTP ${response.status}`);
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
