// مراجعة مستقلة لبيانات الجمع الحقيقية. لا تعتمد على نجاح test.mjs.
// الاستخدام: node review_dataset.mjs <مجلد data>
import { readFileSync, existsSync } from 'node:fs';
import { join } from 'node:path';
import { createHash } from 'node:crypto';

const dir = process.argv[2] ?? 'data';
const LEAGUES = ['uefa.champions','uefa.europa','afc.champions','eng.1','eng.2','esp.1','ita.1','ger.1','fra.1','por.1','ned.1','tur.1','ksa.1','sco.1','bel.1','caf.nations'];
const need = f => { if (!existsSync(join(dir, f))) { console.error('مفقود: ' + join(dir, f)); process.exit(2); } return join(dir, f); };
const manifest = JSON.parse(readFileSync(need('manifest.json'), 'utf8'));
const rows = readFileSync(need('dataset.jsonl'), 'utf8').split('\n').filter(Boolean).map(l => JSON.parse(l));
const report = readFileSync(need('data_report.md'), 'utf8');
const fails = [], warns = [];
const ok = [];

// 1) تكرار المباريات
const ids = rows.map(r => r.id);
const dup = ids.length - new Set(ids).size;
(dup ? fails : ok).push(`تكرار المباريات في dataset: ${dup}`);

// 2) تحقق زمني: كل تاريخ قبل موعد الهدف
let future = 0;
for (const r of rows) for (const m of [...r.home, ...r.away]) if (Date.parse(m.date) >= Date.parse(r.date)) future++;
(future ? fails : ok).push(`مباريات تاريخية ليست قبل موعد الهدف: ${future}`);

// 3) بصمة dataset مطابقة لما في التقرير
const fp = createHash('sha256').update(JSON.stringify(rows)).digest('hex');
const written = /بصمة dataset: (\w+)/.exec(report)?.[1];
(written === fp ? ok : fails).push(`البصمة: ${fp}  (مكتوبة في التقرير: ${written ?? 'غير موجودة'})`);

// 4) تغطية الدوريات الـ16
const validBy = {}; for (const r of rows) validBy[r.league] = (validBy[r.league] ?? 0) + 1;
const targetBy = {}; for (const t of manifest.targets ?? []) targetBy[t.league] = (targetBy[t.league] ?? 0) + 1;
console.log('\nالدوري | مرشحة | صالحة');
for (const l of LEAGUES) console.log(`${l.padEnd(18)} | ${String(targetBy[l] ?? 0).padStart(6)} | ${String(validBy[l] ?? 0).padStart(5)}`);
const empty = LEAGUES.filter(l => !validBy[l]);
(empty.length ? warns : ok).push(`دوريات بلا مباريات صالحة: ${empty.length ? empty.join(', ') : 'لا توجد'}`);

// 5) طرق نتيجة 90 دقيقة
const methods = {}; for (const r of rows) methods[r.method] = (methods[r.method] ?? 0) + 1;
ok.push(`طرق نتيجة 90: ${JSON.stringify(methods)}`);

// 6) مباريات الوقت الإضافي/الترجيح: كم منها استُبعد
const ext = (manifest.targets ?? []).filter(t => ['STATUS_FINAL_AET', 'STATUS_FINAL_PEN'].includes(t.status));
const extKept = rows.filter(r => ext.some(t => t.id === r.id)).length;
const extDrop = ext.length - extKept;
const ratio = ext.length ? extDrop / ext.length : 0;
(ratio > 0.2 ? warns : ok).push(`AET/PEN المرشحة: ${ext.length}، المقبولة: ${extKept}، المستبعدة: ${extDrop} (${(ratio * 100).toFixed(1)}%)`);

// 7) طلبات فاشلة
const failed = manifest.failed ?? [];
(failed.length ? warns : ok).push(`طلبات فاشلة: ${failed.length}` + (failed.length ? '  أمثلة: ' + failed.slice(0, 3).map(f => f.url + ' ' + f.error).join(' | ') : ''));

// 8) الاستبعاد بعينة أقل من 3
const sampleExcluded = Number(/"sample<3":(\d+)/.exec(report)?.[1] ?? 0);
const totalCand = (manifest.targets ?? []).length;
const sRatio = totalCand ? sampleExcluded / totalCand : 0;
(sRatio > 0.3 ? warns : ok).push(`مستبعدة بعينة أقل من 3: ${sampleExcluded} من ${totalCand} (${(sRatio * 100).toFixed(1)}%)`);

// 9) الموسم السابق
const prior = /جداول الموسم السابق.*?(\{[^}]*\})/.exec(report)?.[1] ?? 'غير موجود في التقرير (أعد audit)';
ok.push(`جداول الموسم السابق: ${prior}`);

for (const x of ok) console.log('✔ ' + x);
for (const x of warns) console.log('⚠ ' + x);
for (const x of fails) console.log('✘ ' + x);
console.log(`\nالنتيجة: ${fails.length ? 'فشل، لا تشغّل الدراسة' : warns.length ? 'مقبول مع تحذيرات تُراجع' : 'مقبول'}`);
process.exit(fails.length ? 1 : 0);
