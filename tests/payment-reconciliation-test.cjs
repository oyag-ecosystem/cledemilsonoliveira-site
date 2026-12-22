const assert=require('node:assert/strict');
const {readFileSync}=require('node:fs');
const {stripTypeScriptTypes}=require('node:module');
const path=require('node:path');
(async()=>{
 const source=readFileSync(path.join(__dirname,'../supabase/functions/auto-spa-agenda/index.ts'),'utf8');
 const js=stripTypeScriptTypes(source,{mode:'transform'});
 let handler,order,jobs,provider,cash,events,linkRequest;
 const id='11111111-1111-4111-a111-111111111111',token='22222222-2222-4222-a222-222222222222',jobid='33333333-3333-4333-a333-333333333333',secret='a'.repeat(72);
 global.Deno={env:{get:k=>({SUPABASE_URL:'https://mock.supabase.test',SUPABASE_SERVICE_ROLE_KEY:'mock-service',SUPABASE_ANON_KEY:'mock-publishable',AUTO_SPA_INFINITEPAY_API_KEY:'inchk_MOCKONLY123'})[k]},serve:fn=>{handler=fn}};
 const json=(body,status=200)=>new Response(JSON.stringify(body),{status,headers:{'Content-Type':'application/json'}});
 const reset=()=>{order={id,token,source:'online',state:'hold',payment_state:'pending',amount_cents:9990,visits:4,service_title:'Pacote mensal'};jobs=[];provider='offline';cash=0;events=[];linkRequest=null;};reset();
 global.fetch=async(url,init)=>{
  const u=new URL(url),b=JSON.parse(init.body||'{}');
  if(u.pathname.endsWith('/co_aspa_agenda')||u.pathname.endsWith('/co_aspa_booking_plate')){
   events.push(b.p_action);
   if(b.p_action==='provider_order')return json({...order});
   if(b.p_action==='verified_payment'){if(order.payment_state==='pending'){cash++;order.payment_state='paid';order.provider_transaction=b.p_data.transaction;order.state='active'}return json({paid:true,state:order.state});}
   if(b.p_action==='reserve'){assert.ok(u.pathname.endsWith('/co_aspa_booking_plate'));return json({created:true,order:{...order,checkout_expires:new Date(Date.now()+600000).toISOString(),headlight_addon_cents:0}});}
   if(b.p_action==='save_link')return json({ok:true});
   throw new Error('Unexpected agenda action: '+b.p_action);
  }
  if(u.pathname.endsWith('/co_aspa_payment_queue')){
   const a=b.p_action,d=b.p_data;events.push(a);
   if(a==='enqueue'){if(!jobs.length)jobs.push({id:jobid,order_id:id,transaction_nsu:d.transaction,invoice_slug:d.slug,attempts:0});return json({job_id:jobid,state:'pending'});}
   if(a==='claim'){if(d.secret!==secret)return json({code:'P0001',message:'Acesso não autorizado'},409);return json(jobs.map(j=>({...j,attempts:++j.attempts})));}
   if(a==='finish'){jobs.forEach(j=>j.result=d.result);return json({ok:true})}
   throw new Error('Unexpected queue action: '+a);
  }
  if(u.hostname==='api.checkout.infinitepay.io'){
   assert.equal(b.handle,'autospaoliveira');
   if(u.pathname==='/links'){linkRequest=b;return json({url:'https://checkout.infinitepay.io/test-only'});}
   assert.equal(u.pathname,'/payment_check');events.push('provider_check');
   if(provider==='offline')return json({},503);
   if(provider==='unpaid')return json({success:true,paid:false});
   return json({success:true,paid:true,amount:provider==='divergent'?1:9990,paid_amount:9990,capture_method:provider==='card'?'credit_card':'pix'});
  }
  throw Error('Unexpected network '+url);
 };
 await import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));assert.ok(handler);
 async function call(body,suffix=''){const res=await handler(new Request('https://mock.supabase.test/functions/v1/auto-spa-agenda'+suffix,{method:'POST',body:JSON.stringify(body),headers:{'Content-Type':'application/json'}}));return {status:res.status,body:await res.json()}}
 const notice={order_nsu:id,transaction_nsu:'tx1',invoice_slug:'slug1'};
 let r=await call(notice,'/webhook?token=99999999-9999-4999-a999-999999999999');assert.equal(r.status,404);assert.equal(jobs.length,0);
 r=await call(notice,'/webhook?token='+token);assert.equal(r.status,200);assert.equal(jobs.length,1);assert.equal(cash,0);assert.ok(!events.includes('provider_check'));
 await call(notice,'/webhook?token='+token);assert.equal(jobs.length,1);
 r=await call({action:'reconcile_worker',secret:'x'.repeat(72)});assert.equal(r.status,403);
 r=await call({action:'reconcile_worker',secret});assert.equal(r.status,200);assert.equal(jobs[0].result,'provider_unavailable');assert.equal(cash,0);
 provider='pix';await call({action:'reconcile_worker',secret});assert.equal(cash,1);assert.equal(jobs[0].result,'confirmed');await call({action:'reconcile_worker',secret});assert.equal(cash,1);
 reset();provider='divergent';r=await call({action:'verify',id,token,transaction:'tx1',slug:'slug1'});assert.equal(r.status,409);assert.equal(cash,0);assert.ok(events.indexOf('enqueue')<events.indexOf('provider_check'));
 reset();provider='unpaid';r=await call({action:'verify',id,token,transaction:'tx1',slug:'slug1'});assert.equal(r.body.paid,false);assert.equal(jobs.length,1);assert.equal(cash,0);
 reset();provider='card';r=await call({action:'verify',id,token,transaction:'tx1',slug:'slug1'});assert.equal(r.body.paid,true);assert.equal(cash,1);
 reset();r=await call({action:'reserve',id,token,service_id:id,expected_cents:9990,slots:[],customer_name:'Test',phone:'5514999999999',vehicle:'Test'});assert.equal(r.status,200);assert.equal(linkRequest.handle,'autospaoliveira');assert.equal(linkRequest.items[0].price,9990);assert.equal(linkRequest.options.single_payment,true);
 console.log('10 cenários simulados: webhook, duplicidade, autorização, falha, retry, valor divergente, pendência, Pix, cartão e checkout: OK');
})().catch(e=>{console.error(e);process.exitCode=1});
