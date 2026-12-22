import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
const source=readFileSync(new URL('../supabase/functions/financial-scale/calculator.js',import.meta.url),'utf8');
const {calculate}=await import('data:text/javascript;base64,'+Buffer.from(source).toString('base64'));
const input={hours:8,hourly:35,target:1e6,commission:12.5,commissionable:100,pension:42,tithe:10,contribution:15,operatingPercent:0,fixedCosts:0,netRate:.99};
const result=calculate(input);
assert.equal(result.daily,280);
assert.deepEqual(result.rows.map(x=>Math.round(x.gross*100)),[852250,730500,608750]);
assert.ok(Math.abs(result.rows[0].remaining-1747.1125)<.0001);
assert.ok(Math.abs(result.rows[1].remaining-1497.525)<.0001);
assert.ok(Math.abs(result.rows[2].remaining-1247.9375)<.0001);
for(const row of result.rows){assert.equal(row.totalContributed,150000);assert.ok(row.projected>row.totalContributed);}
assert.ok(result.rows[0].months<result.rows[2].months);
assert.ok(calculate({...input,netRate:0}).rows.every(x=>Math.abs(x.projected-x.totalContributed)<0.0001));
assert.throws(()=>calculate({...input,hours:0}));
assert.throws(()=>calculate({...input,commission:101}));
console.log('Financial Scale: 10 assertions passed.');
