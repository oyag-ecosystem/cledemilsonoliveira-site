import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
const source=readFileSync(new URL('../supabase/functions/financial-scale/calculator.js',import.meta.url),'utf8');
const {calculate}=await import('data:text/javascript;base64,'+Buffer.from(source).toString('base64'));
const input={hours:8,hourly:35,target:1e6,commission:10,commissionable:100,pension:30,tithe:5,contribution:20,operatingPercent:0,fixedCosts:0,netRate:.5};
const result=calculate(input);
assert.equal(result.daily,280);
assert.deepEqual(result.rows.map(x=>Math.round(x.gross*100)),[852250,730500,608750]);
assert.ok(Math.abs(result.rows[0].remaining-2982.875)<.0001);
assert.ok(Math.abs(result.rows[1].remaining-2556.75)<.0001);
assert.ok(Math.abs(result.rows[2].remaining-2130.625)<.0001);
for(const row of result.rows){assert.equal(row.totalContributed,200000);assert.ok(row.projected>row.totalContributed);}
assert.ok(result.rows[0].months<result.rows[2].months);
assert.ok(calculate({...input,netRate:0}).rows.every(x=>Math.abs(x.projected-x.totalContributed)<0.0001));
assert.throws(()=>calculate({...input,hours:0}));
assert.throws(()=>calculate({...input,commission:101}));
console.log('Financial Scale: 10 assertions passed.');
// Free user categories, editable gross basis, fixed values, multiple contributions.
const modern={hours:8,hourly:35,target:1e6,netRate:0,categories:[
 {name:'Minha reserva',kind:'expense',mode:'percent',value:10,basePercent:50},
 {name:'Conta mensal',kind:'expense',mode:'fixed',value:300},
 {name:'Meta A',kind:'investment',mode:'percent',value:10},
 {name:'Meta B',kind:'investment',mode:'fixed',value:200}
]};
const custom=calculate(modern);
assert.deepEqual(custom.categories.map(c=>c.name),['Minha reserva','Conta mensal','Meta A','Meta B']);
for(const r of custom.rows){
 assert.ok(Math.abs(r.allocations[0]-r.gross*.05)<.00001);
 assert.equal(r.allocations[1],300);
 assert.ok(Math.abs(r.contribution-(r.gross*.1+200))<.00001);
 assert.ok(Math.abs(r.remaining-(r.gross*.85-500))<.00001);
 assert.ok(Math.abs(r.totalContributed-r.contribution*r.months)<.00001);
 assert.ok(Math.abs(r.projected-r.totalContributed)<.00001);
}
const blank=calculate({...modern,categories:[]});assert.ok(blank.rows.every(r=>r.remaining===r.gross&&r.contribution===0));
const deficit=calculate({...modern,categories:[{name:'Excesso',kind:'expense',mode:'fixed',value:20000}]});assert.ok(deficit.rows.every(r=>r.remaining<0));
assert.throws(()=>calculate({...modern,categories:[{name:' ',kind:'expense',mode:'fixed',value:1}]}));
assert.throws(()=>calculate({...modern,categories:[{name:'Inválida',kind:'expense',mode:'percent',value:101}]}));
assert.throws(()=>calculate({...modern,categories:[{name:'Inválida',kind:'expense',mode:'fixed',value:-1}]}));
assert.throws(()=>calculate({...modern,categories:[{name:'Inválida',kind:'expense',mode:'percent',value:10,basePercent:101}]}));
assert.throws(()=>calculate({...modern,categories:Array(41).fill(modern.categories[0])}));
console.log('Free categories: 24 additional assertions passed.');
