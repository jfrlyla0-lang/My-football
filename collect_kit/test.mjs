// اختبارات بلا إنترنت. node test.mjs  (عينات ESPN اختيارية عبر متغير SAMPLES)
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { mkdirSync, mkdtempSync, readFileSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { LEAGUES, score90, history, predict, score } from './walkforward.mjs';

const comp = (h, a, status = 'STATUS_FULL_TIME', extra = [{}, {}]) => ({
  status: { type: { name: status } },
  competitors: [
    { homeAway: 'home', team: { id: '1' }, score: String(h), ...extra[0] },
    { homeAway: 'away', team: { id: '2' }, score: String(a), ...extra[1] }]
});
const goal = (team, min, extra = {}) => ({ scoringPlay: true, shootout: false, team: { id: team }, clock: { displayValue: min }, ...extra });

// الوقت بدل الضائع ضمن 90، والإضافي والترجيح خارجها
let r = score90(comp(3, 1, 'x'), 'STATUS_FINAL_AET', [goal('1', "45'+2'"), goal('1', "90'+7'"), goal('2', "91'"), goal('1', "105'+1'"),
  goal('1', "120'", { shootout: true })]);
assert.deepEqual(r.score, [2, 0]);
// قائمة أهداف ناقصة
assert.equal(score90(comp(3, 1), 'STATUS_FINAL_AET', [goal('1', "10'")]).reason, 'unproven-90');
// linescores تتعارض مع الأحداث
const lines = [{ linescores: [{ value: 0 }, { value: 0 }, { value: 1 }, { value: 0 }] }, { linescores: [{ value: 0 }, { value: 0 }, { value: 0 }, { value: 0 }] }];
assert.equal(score90(comp(1, 0, 'x', lines), 'STATUS_FINAL_AET', [goal('1', "80'")]).reason, 'sources-disagree');
assert.equal(score90(comp(0, 0), 'STATUS_FORFEIT').score, undefined);

// منع التسرب: تغيير الهدف وكل ما بعده لا يغيّر التاريخ
const ev = (id, date, h, a) => ({ id, date, competitions: [comp(h, a)] });
const past = [1, 2, 3, 4, 5, 6].map(i => ev('p' + i, `2026-09-0${i}T18:00Z`, i % 3, 1));
const target = { id: 't', date: '2026-09-10T18:00Z' };
const before = history({ events: past }, '1', target, () => null);
const after = history({ events: [...past, ev('t', target.date, 9, 9), ev('later', '2026-09-12T18:00Z', 9, 9),
  ev('same-time', target.date, 9, 9)] }, '1', target, () => null);
assert.deepEqual(after, before);
assert.equal(before.matches.length, 6);
assert.equal(before.matches[0].id, 'p6');
assert.equal(predict(before.matches.slice(0, 2), before.matches), null);
const p = predict(before.matches, before.matches);
assert.ok(Math.abs(p.p.reduce((a, b) => a + b) - 1) < 1e-12);

// خط الأساس لا يرى نتائج اليوم نفسه
const rows = [0, 1].map(i => ({ date: `2026-09-10T1${i}:00Z`, actual: [1, 0], home: before.matches, away: before.matches }));
const s = score(rows);
assert.deepEqual(s[0].baseline, s[1].baseline);

// تشغيل audit ثم evaluate على بيانات مصطنعة
const dir = mkdtempSync(join(tmpdir(), 'wf-'));
const sha = x => createHash('sha256').update(x).digest('hex');
mkdirSync(join(dir, 'raw'));
for (const team of ['1', '2']) {
  const url = `https://site.api.espn.com/apis/site/v2/sports/soccer/all/teams/${team}/schedule?season=2026`;
  const body = JSON.stringify({ events: past });
  writeFileSync(join(dir, 'raw', sha(url).slice(0, 24) + '.json'), JSON.stringify({ url, sha256: sha(body), body }));
}
writeFileSync(join(dir, 'manifest.json'), JSON.stringify({ from: '2026-09-10', to: '2026-09-10', files: [], failed: [],
  targets: [{ id: 't', date: target.date, league: LEAGUES[0], season: 2026, status: 'STATUS_FULL_TIME', homeId: '1', awayId: '2', comp: comp(2, 1) }] }));
const run = (...a) => spawnSync(process.execPath, [new URL('./walkforward.mjs', import.meta.url).pathname, ...a, '--out', dir], { encoding: 'utf8' });
assert.equal(run('audit').status, 0);
assert.equal(run('evaluate', '--approve', 'wrong').status, 1);
const fp = /بصمة dataset: (\w+)/.exec(readFileSync(join(dir, 'data_report.md'), 'utf8'))[1];
const out = run('evaluate', '--approve', fp);
assert.equal(out.status, 0, out.stderr);
assert.equal(JSON.parse(out.stdout).B, undefined);

// عينات ESPN الملتقطة
if (process.env.SAMPLES) {
  const d = JSON.parse(readFileSync(process.env.SAMPLES, 'utf8'));
  for (const e of d.events) {
    const c = e.competitions[0];
    console.log('عينة', e.id, c.status.type.name, JSON.stringify(score90(c, c.status.type.name, c.details)));
  }
}
console.log('كل الاختبارات نجحت');
