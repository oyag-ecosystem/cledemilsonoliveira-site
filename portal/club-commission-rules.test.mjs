import test from 'node:test';
import assert from 'node:assert/strict';
import {calculateGroups} from './club-commission-rules.mjs';
const member=(i,plan='monthly')=>({memberId:String(i),referrerId:'partner',verified:true,plan});
for(let m=0;m<=4;m++) test('mixed group '+m,()=>{
 const rows=Array.from({length:4},(_,i)=>member(i,i<m?'monthly':'fortnightly'));
 assert.equal(calculateGroups(rows,'initial').amountCents,5000+1250*m);
 assert.equal(calculateGroups(rows,'renewal').amountCents,1000+250*m);
});
test('incomplete group',()=>assert.equal(calculateGroups([member(1),member(2),member(3)],'initial').amountCents,0));
test('reject self referral, duplicate and unverified',()=>{
 const rows=[member(1),member(1),member(2),{...member(3),verified:false},{...member(4),memberId:'partner'}];
 assert.equal(calculateGroups(rows,'renewal').remaining.length,2);
});

test('reject groups spanning partners',()=>{
 assert.throws(()=>calculateGroups([member(1),member(2),member(3),{...member(4),referrerId:'other'}],'initial'),/Mixed referrers/);
});
test('multiple groups and carryover',()=>{
 const result=calculateGroups(Array.from({length:9},(_,i)=>member(i)),'initial');
 assert.equal(result.groups.length,2);
 assert.equal(result.amountCents,20000);
 assert.equal(result.remaining.length,1);
});
