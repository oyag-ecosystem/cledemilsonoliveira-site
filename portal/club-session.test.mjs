import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import vm from 'node:vm';
const source=readFileSync(new URL('./club-session.js',import.meta.url),'utf8');
const key='aspa-club-session-v1';
function storage(){const m=new Map();return{getItem:k=>m.get(k)??null,setItem:(k,v)=>m.set(k,String(v)),removeItem:k=>m.delete(k)}}
function harness({local=storage(),session=storage(),clock={now:1_000_000},respond}={}){
 const calls=[];let count=0;
 const fetch=async(url,opts)=>{
  const body=JSON.parse(opts.body);calls.push({url,body,headers:opts.headers});
  if(respond){const custom=await respond(url,body);if(custom)return custom}
  const result=url.includes('/token?')?{access_token:'access-'+(++count),refresh_token:'refresh-'+count,expires_in:60}:{ok:true};
  return {ok:true,status:200,json:async()=>result};
 };
 const window={SITE_CONFIG:{supabaseUrl:'https://test.invalid',supabasePublishableKey:'public'},sessionStorage:session,localStorage:local,navigator:{}};
 vm.runInNewContext(source,{window,Date:{now:()=>clock.now},fetch,Error,JSON,Number,Promise,Object});
 return {club:window.AutoSpaClub,local,session,calls,clock};
}
test('unchecked stores only a session and never the password',async()=>{
 const h=harness();await h.club.login('test@example.invalid','secret-only-for-test',false);
 assert.equal(h.club.get(),'access-1');assert.equal(h.local.getItem(key),null);assert.ok(!h.session.getItem(key).includes('secret-only-for-test'));
 const n=harness({local:h.local,clock:h.clock});assert.equal(await n.club.restore(),null);
});
test('checked restores after closing the tab and never persists password',async()=>{
 const h=harness();await h.club.login('test@example.invalid','secret-only-for-test',true);
 assert.equal(h.session.getItem(key),null);assert.ok(!h.local.getItem(key).includes('secret-only-for-test'));
 const n=harness({local:h.local,clock:h.clock});assert.equal(await n.club.restore(),'access-1');
});
test('expired access token is renewed, rotating refresh token and maintaining original deadline',async()=>{
 const h=harness();await h.club.login('test@example.invalid','fake',true);const before=JSON.parse(h.local.getItem(key));
 h.clock.now+=61_000;await Promise.all([h.club.restore(),h.club.restore(),h.club.restore()]);
 const after=JSON.parse(h.local.getItem(key));
 assert.equal(h.calls.filter(c=>c.url.includes('refresh_token')).length,1);assert.notEqual(after.refresh,before.refresh);assert.equal(after.keepUntil,before.keepUntil);
});
test('persistent login expires after 30 days',async()=>{
 const h=harness();await h.club.login('test@example.invalid','fake',true);h.clock.now+=30*24*60*60*1000;
 assert.equal(await h.club.restore(),null);assert.equal(h.local.getItem(key),null);
});
test('logout revokes local session and clears both storage modes',async()=>{
 const h=harness();await h.club.login('test@example.invalid','fake',true);await h.club.logout();
 assert.equal(h.club.get(),null);assert.equal(h.local.getItem(key),null);assert.equal(h.session.getItem(key),null);
 assert.ok(h.calls.some(c=>c.url.includes('/logout?scope=local')));
});
test('invalid refresh clears expired session; transient failure preserves it',async()=>{
 let status=503;
 const h=harness({respond:async(url)=>url.includes('refresh_token')?{ok:false,status,json:async()=>({})}:null});
 await h.club.login('test@example.invalid','fake',true);h.clock.now+=61_000;
 await assert.rejects(h.club.restore());assert.ok(h.local.getItem(key));
 status=400;assert.equal(await h.club.restore(),null);assert.equal(h.local.getItem(key),null);
});
test('protected API refreshes first and sends current bearer token',async()=>{
 const h=harness();await h.club.login('test@example.invalid','fake',false);h.clock.now+=61_000;
 await h.club.api('club_dashboard');assert.equal(h.calls.at(-1).headers.Authorization,'Bearer access-2');
});
