import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';
import {runInNewContext} from 'node:vm';

const source=stripTypeScriptTypes(readFileSync(new URL('../supabase/functions/auto-spa-agenda/index.ts',import.meta.url),'utf8'),{mode:'transform'});
const uid='00000000-0000-4000-8000-000000000001';
function harness({duplicate=false}={}){
 let handler,profile=null;const calls=[];
 const env={SUPABASE_URL:'https://test.invalid',SUPABASE_SERVICE_ROLE_KEY:'test-private',SUPABASE_ANON_KEY:'test-public',AUTO_SPA_INFINITEPAY_API_KEY:'inchk_testtesttest'};
 const response=(body,status=200)=>new Response(JSON.stringify(body),{status});
 async function mockFetch(url,init){
  if(url==='https://test.invalid/auth/v1/user')return response({id:uid,email:'test@example.invalid',email_confirmed_at:'2026-12-22',is_anonymous:false});
  if(url==='https://test.invalid/rest/v1/rpc/co_aspa_loyalty'){const rpc=JSON.parse(init.body);assert.equal(rpc.p_actor,uid);assert.equal(rpc.p_action,'dashboard');return response({months:3,goal:12,vouchers:[]})}
  if(url==='https://test.invalid/rest/v1/rpc/co_aspa_guest_booking'){
   const rpc=JSON.parse(init.body);calls.push(rpc);
   if(rpc.p_action==='claim'){assert.equal(rpc.p_actor,uid);assert.equal(rpc.p_data.email,'test@example.invalid');return response({claimed:1,pending_confirmation:0,pending_payment:0})}
   if(rpc.p_action==='reserve'){assert.equal(rpc.p_actor,null);assert.equal(rpc.p_data.email,'guest@example.invalid');assert.equal(rpc.p_data.referral_code,'aspa.teste');return response({created:false,order:{id:rpc.p_data.id,state:'hold',checkout_expires:new Date(Date.now()+60000).toISOString(),checkout_url:'https://checkout.infinitepay.com.br/test'}})}
   throw Error('Unexpected guest operation');
  }
  assert.equal(url,'https://test.invalid/rest/v1/rpc/co_aspa_club');
  const rpc=JSON.parse(init.body);calls.push(rpc);assert.equal(rpc.p_actor,uid);
  if(rpc.p_action==='profile'){
   if(duplicate)return response({code:'P0001',message:'Este nome de usuário já está em uso. Escolha outro'},400);
   if(rpc.p_data.username)profile={username:rpc.p_data.username,display_name:rpc.p_data.display_name};
   return response({ok:true});
  }
  if(rpc.p_action==='dashboard')return response({profile});
  throw Error('Unexpected operation');
 }
 runInNewContext(source,{Deno:{env:{get:k=>env[k]},serve:fn=>{handler=fn}},fetch:mockFetch,Request,Response,URL,AbortSignal,TextEncoder,crypto,console});
 const invoke=(body,auth=true)=>handler(new Request('https://test.invalid/functions/v1/auto-spa-agenda',{method:'POST',headers:{'Content-Type':'application/json',Origin:'https://cledemilsonoliveira.com',...(auth?{Authorization:'Bearer test-token'}:{})},body:JSON.stringify(body)}));
 return {invoke,calls};
}
test('username is forwarded through actual Edge handler and returned by dashboard',async()=>{
 const h=harness();
 const saved=await h.invoke({action:'club_profile',display_name:'Teste',username:'aspa.teste',mode:'partner',consent:true});
 assert.equal(saved.status,200);assert.equal(h.calls[0].p_data.username,'aspa.teste');
 const dashboard=await h.invoke({action:'club_dashboard'});
 assert.equal((await dashboard.json()).profile.username,'aspa.teste');
});
test('legacy clients without username still work',async()=>{
 const h=harness();
 const r=await h.invoke({action:'club_profile',display_name:'Teste',mode:'partner',consent:true});
 assert.equal(r.status,200);assert.equal('username' in h.calls[0].p_data,false);
});
test('duplicate username returns service validation message, not a success',async()=>{
 const h=harness({duplicate:true});
 const r=await h.invoke({action:'club_profile',display_name:'Teste',username:'aspa.teste',mode:'partner',consent:true});
 assert.equal(r.status,409);assert.match((await r.json()).error,/já está em uso/);
});
test('unauthenticated profile save is rejected before database request',async()=>{
 const h=harness();
 const r=await h.invoke({action:'club_profile',username:'aspa.teste'},false);
 assert.equal(r.status,401);assert.equal(h.calls.length,0);
});

test('guest can reserve a referred package without Authorization',async()=>{
 const h=harness();
 const r=await h.invoke({action:'reserve',id:uid,token:uid,service_id:uid,expected_cents:12500,guest_email:'guest@example.invalid',referral_code:'aspa.teste',phone:'14999999999',plate:'ZZG1D41'},false);
 assert.equal(r.status,200);assert.equal((await r.json()).url,'https://checkout.infinitepay.com.br/test');
 assert.equal(h.calls.length,1);assert.equal(h.calls[0].p_action,'reserve');
});
test('claim uses only verified identity, never a supplied email',async()=>{
 const h=harness();
 const r=await h.invoke({action:'club_dashboard',email:'another@example.invalid'});assert.equal(r.status,200);
 assert.equal((await r.json()).guest_claim.claimed,1);assert.equal(h.calls[0].p_data.email,'test@example.invalid');
});
test('anonymous dashboard cannot claim an order',async()=>{
 const h=harness();const r=await h.invoke({action:'club_dashboard',email:'test@example.invalid'},false);
 assert.equal(r.status,401);assert.equal(h.calls.length,0);
});
