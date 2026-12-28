import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const FILE = process.argv[2] || 'data/dataset_A.jsonl';
const BASE = 'https://football.shamsy1.workers.dev/predictions?fixture=';
const rows = readFileSync(FILE, 'utf8').split('\n').filter(Boolean).map(JSON.parse);
const eligible = rows.filter(r => Math.min(r.home?.length || 0, r.away?.length || 0) >= 4);
const sleep = ms => new Promise(r => setTimeout(r, ms));
const mean = (a, k) => Number((a.reduce((s, x) => s + x[k], 0) / a.length).toFixed(3));

let next = 0, passed = 0, failed = 0;
const errors = [];

async function check(r) {
  let last;
  for (let attempt = 0; attempt < 4; attempt++) {
    try {
      const res = await fetch(BASE + encodeURIComponent(r.id), {
        signal: AbortSignal.timeout(60000)
      });
      if (res.status === 429 || res.status >= 500) throw Error('HTTP ' + res.status);
      assert.equal(res.status, 200);
      const body = await res.json();
      assert.equal(body?.meta?.source, 'ESPN');
      const x = body?.response?.[0];
      assert.ok(x);
      assert.equal(x.dataQuality?.goalsLast5Available, true);

      const checks = [
        ['home.gf', mean(r.home, 'gf'), x.teams?.home?.last_5?.goals?.for?.average],
        ['home.ga', mean(r.home, 'ga'), x.teams?.home?.last_5?.goals?.against?.average],
        ['away.gf', mean(r.away, 'gf'), x.teams?.away?.last_5?.goals?.for?.average],
        ['away.ga', mean(r.away, 'ga'), x.teams?.away?.last_5?.goals?.against?.average]
      ];

      for (const [name, expected, actual] of checks) {
        assert.equal(Number(actual), expected,
          `${name}: expected ${expected}, got ${actual}`);
      }

      assert.ok(x.dataQuality.homeSampleSize >= 4);
      assert.ok(x.dataQuality.awaySampleSize >= 4);
      return true;
    } catch (e) {
      last = e;
      await sleep(700 * (attempt + 1));
    }
  }
  errors.push({ id: r.id, error: String(last) });
  return false;
}

await Promise.all(Array.from({ length: 3 }, async () => {
  while (true) {
    const i = next++;
    if (i >= eligible.length) return;
    if (await check(eligible[i])) passed++;
    else failed++;

    if ((passed + failed) % 25 === 0)
      console.log(`Progress ${passed + failed}/${eligible.length} | PASS ${passed} | FAIL ${failed}`);
  }
}));

console.log(JSON.stringify({
  datasetA: rows.length,
  eligible: eligible.length,
  skippedBelow4: rows.length - eligible.length,
  passed,
  failed,
  errors: errors.slice(0, 30)
}, null, 2));

if (failed) process.exit(1);
