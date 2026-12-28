
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const FILE = process.argv[2] || 'data/dataset_A.jsonl';
const BASE = 'https://football.shamsy1.workers.dev/predictions?fixture=';

const rows = readFileSync(FILE, 'utf8')
  .split('\n')
  .filter(Boolean)
  .map(JSON.parse);

const eligible = rows.filter(r =>
  Math.min(r.home?.length || 0, r.away?.length || 0) >= 4
);

const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));

const mean = (arr, key) =>
  Number((
    arr.reduce((sum, item) => sum + item[key], 0) / arr.length
  ).toFixed(3));

let next = 0;
let passed = 0;
let failed = 0;

const errors = [];

async function check(r) {
  let lastError;

  for (let attempt = 0; attempt < 4; attempt++) {
    try {
      const res = await fetch(
        BASE + encodeURIComponent(r.id),
        { signal: AbortSignal.timeout(60000) }
      );

      if (res.status === 429 || res.status >= 500) {
        throw new Error('HTTP ' + res.status);
      }

      assert.equal(res.status, 200);

      const body = await res.json();

      assert.equal(body?.meta?.source, 'ESPN');

      const x = body?.response?.[0];

      assert.ok(x, 'Missing prediction response');

      assert.equal(
        x.dataQuality?.goalsLast5Available,
        true,
        'Last-five goal data unavailable'
      );

      const checks = [
        [
          'home.gf',
          mean(r.home, 'gf'),
          x.teams?.home?.last_5?.goals?.for?.average
        ],
        [
          'home.ga',
          mean(r.home, 'ga'),
          x.teams?.home?.last_5?.goals?.against?.average
        ],
        [
          'away.gf',
          mean(r.away, 'gf'),
          x.teams?.away?.last_5?.goals?.for?.average
        ],
        [
          'away.ga',
          mean(r.away, 'ga'),
          x.teams?.away?.last_5?.goals?.against?.average
        ]
      ];

      for (const [name, expected, actual] of checks) {
        assert.notEqual(
          actual,
          null,
          `${name}: actual is null`
        );

        assert.notEqual(
          actual,
          undefined,
          `${name}: actual is undefined`
        );

        assert.equal(
          Number(actual),
          expected,
          `${name}: expected ${expected}, got ${actual}`
        );
      }

      assert.equal(
        x.dataQuality.homeSampleSize,
        r.home.length,
        'Home sample size mismatch'
      );

      assert.equal(
        x.dataQuality.awaySampleSize,
        r.away.length,
        'Away sample size mismatch'
      );

      return true;

    } catch (error) {
      lastError = error;
      await sleep(700 * (attempt + 1));
    }
  }

  errors.push({
    id: r.id,
    error: String(lastError)
  });

  return false;
}

await Promise.all(
  Array.from({ length: 3 }, async () => {
    while (true) {
      const i = next++;

      if (i >= eligible.length) return;

      if (await check(eligible[i])) {
        passed++;
      } else {
        failed++;
      }

      if ((passed + failed) % 25 === 0) {
        console.log(
          `Progress ${passed + failed}/${eligible.length} | PASS ${passed} | FAIL ${failed}`
        );
      }
    }
  })
);

const report = {
  datasetA: rows.length,
  eligible: eligible.length,
  skippedBelow4: rows.length - eligible.length,
  passed,
  failed,
  errors: errors.slice(0, 30)
};

console.log(JSON.stringify(report, null, 2));

if (failed > 0) {
  process.exit(1);
}
