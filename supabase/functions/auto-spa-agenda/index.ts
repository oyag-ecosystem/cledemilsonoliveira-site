// Auto Spa booking API. No client is allowed to write payment or reservation tables directly.
const base=Deno.env.get("SUPABASE_URL")!;
function envKey(group:string,legacy:string){try{const v=JSON.parse(Deno.env.get(group)||"{}").default;if(v)return v}catch{}return Deno.env.get(legacy)||""}
const dbKey=envKey("SUPABASE_SECRET_KEYS","SUPABASE_SERVICE_ROLE_KEY");
const pubKey=envKey("SUPABASE_PUBLISHABLE_KEYS","SUPABASE_ANON_KEY");
const getPayKey=()=>Deno.env.get("AUTO_SPA_INFINITEPAY_API_KEY")||"";
const payReady=()=>/^inchk_\S{8,}$/.test(getPayKey());
const origins=new Set(["https://cledemilsonoliveira.com","https://www.cledemilsonoliveira.com"]);
const canonical="https://cledemilsonoliveira.com";
const api="https://api.checkout.infinitepay.io";
const handle="autospaoliveira";
const refValid=(s:unknown)=>typeof s==="string"&&(uuid(s)||/^[a-z][a-z0-9._-]{1,28}[a-z0-9]$/i.test(s));
const uuid=(s:unknown)=>typeof s==="string"&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(s);
const ref=(s:unknown)=>typeof s==="string"&&/^[A-Za-z0-9_.-]{1,150}$/.test(s);
const dbHeaders=()=>({apikey:dbKey,...(dbKey.startsWith("eyJ")?{Authorization:"Bearer "+dbKey}:{}),"Content-Type":"application/json"});
class ApiError extends Error{constructor(message:string,public status=400){super(message)}}
async function jsonFetch(target:string,init:RequestInit){return await fetch(target,{...init,redirect:"error",signal:AbortSignal.timeout(12000)})}
async function rpc(action:string,data:Record<string,unknown>={},actor:string|null=null,fn="co_aspa_agenda"){
 const r=await jsonFetch(base+"/rest/v1/rpc/"+fn,{method:"POST",headers:dbHeaders(),body:JSON.stringify({p_action:action,p_data:data,p_actor:actor})});
 const b=await r.json().catch(()=>({}));
 if(!r.ok)throw new ApiError(b.code==="P0001"&&typeof b.message==="string"?b.message:"Não foi possível concluir a operação. Confira os horários e tente novamente.",b.code==="P0001"?409:503);
 return b;
}
async function queue(action:string,data:Record<string,unknown>={}){
 const r=await jsonFetch(base+"/rest/v1/rpc/co_aspa_payment_queue",{method:"POST",headers:dbHeaders(),body:JSON.stringify({p_action:action,p_data:data})});
 const b=await r.json().catch(()=>({}));
 if(!r.ok)throw new ApiError(b.code==="P0001"&&typeof b.message==="string"?b.message:"Não foi possível registrar a verificação. Tente novamente.",b.code==="P0001"?409:503);
 return b;
}
async function club(action:string,data:Record<string,unknown>,actor:string){
 const r=await jsonFetch(base+"/rest/v1/rpc/co_aspa_club",{method:"POST",headers:dbHeaders(),body:JSON.stringify({p_action:action,p_data:data,p_actor:actor})});
 const b=await r.json().catch(()=>({}));
 if(!r.ok)throw new ApiError(b.code==="P0001"&&typeof b.message==="string"?b.message:"Não foi possível concluir a operação do Club.",b.code==="P0001"?409:503);
 return b;
}
async function clubIdentity(req:Request){
 const auth=req.headers.get("Authorization")||"";
 if(!/^Bearer [A-Za-z0-9_.-]+$/.test(auth))throw new ApiError("Entre na sua conta do Club.",401);
 const r=await jsonFetch(base+"/auth/v1/user",{headers:{apikey:pubKey,Authorization:auth}});
 if(!r.ok)throw new ApiError("Entre novamente na sua conta do Club.",401);
 const u=await r.json();
 if(!uuid(u.id)||u.is_anonymous===true||!u.email_confirmed_at||!u.email)throw new ApiError("Confirme seu e-mail para usar o Club.",403);
 return {id:u.id,email:u.email};
}
async function clubUser(req:Request){return (await clubIdentity(req)).id}
async function authorized(req:Request){
 const auth=req.headers.get("Authorization")||"";
 if(!/^Bearer [A-Za-z0-9_.-]+$/.test(auth))throw new ApiError("Entre novamente na Central.",401);
 const r=await jsonFetch(base+"/auth/v1/user",{headers:{apikey:pubKey,Authorization:auth}});
 if(!r.ok)throw new ApiError("Entre novamente na Central.",401);
 const user=await r.json();if(!uuid(user.id))throw new ApiError("Acesso não autorizado.",403);
 const a=await jsonFetch(base+"/rest/v1/co_portal_admin?select=user_id&user_id=eq."+user.id,{headers:dbHeaders()});
 if(!a.ok||!(await a.json()).length)throw new ApiError("Acesso não autorizado.",403);
 return user.id;
}
const phone=(v:unknown)=>{let s=String(v||"").replace(/\D/g,"");if(s.length===10||s.length===11)s="55"+s;return s};
function checkoutUrl(value:unknown){
 if(typeof value!=="string")throw new ApiError("A InfinitePay não devolveu um checkout válido.",502);
 const u=new URL(value);
 if(u.protocol!=="https:"||!(u.hostname.endsWith(".infinitepay.io")||u.hostname==="checkout.infinitepay.com.br")||u.username||u.password)throw new ApiError("Checkout indisponível.",502);
 return u.href;
}
async function pay(path:string,data:Record<string,unknown>){
 if(!payReady())throw new ApiError("Pagamento online ainda não configurado.",503);
 const r=await jsonFetch(api+path,{method:"POST",headers:{"Content-Type":"application/json","X-Api-Key":getPayKey()},body:JSON.stringify(data)});
 if(!r.ok)throw new ApiError("Não foi possível comunicar com a InfinitePay. Tente novamente mais tarde.",502);
 return await r.json();
}
async function paymentOrder(id:unknown,token:unknown,tx:unknown,slug:unknown,actor:string|null=null){
 if(!uuid(id)||!ref(tx)||!ref(slug)||(!actor&&!uuid(token)))throw new ApiError("Dados do pagamento incompletos.");
 const o=await rpc("provider_order",{id});
 if(o.source!=="online"||(!actor&&o.token!==token))throw new ApiError("Reserva não encontrada.",404);
 return o;
}
async function confirmPayment(id:string,tx:string,slug:string){
 const o=await rpc("provider_order",{id});
 if(o.source!=="online")throw new ApiError("Reserva inválida.",404);
 if(o.payment_state==="refunded")return {state:"cancelled",paid:false,refunded:true};
 if(o.payment_state==="paid"){
  if(o.provider_transaction!==tx)throw new ApiError("Transação divergente. Solicite atendimento.",409);
  return {state:o.state,paid:true};
 }
 // Webhook payload and redirect are hints, never payment evidence.
 const p=await pay("/payment_check",{handle,order_nsu:id,transaction_nsu:tx,slug});
 if(p.success!==true||p.paid!==true)return {state:o.state,paid:false};
 if(!Number.isSafeInteger(p.amount)||p.amount!==Number(o.amount_cents)||!Number.isSafeInteger(p.paid_amount)||p.paid_amount<p.amount||!["pix","credit_card"].includes(p.capture_method))throw new ApiError("Pagamento divergente. Solicite atendimento.",409);
 return await rpc("verified_payment",{id,amount:p.amount,paid_amount:p.paid_amount,transaction:tx,slug,method:p.capture_method});
}
async function validatePayment(id:unknown,token:unknown,tx:unknown,slug:unknown,actor:string|null=null){
 const o=await paymentOrder(id,token,tx,slug,actor);
 if(o.payment_state!=="pending")return await confirmPayment(id as string,tx as string,slug as string);
 // Persist the references BEFORE any unreliable external request. Admin can explicitly verify
 // an additional reference after the automatic queue's bounded per-order limit is reached.
 let saved:any;
 try{saved=await queue("enqueue",{id,transaction:tx,slug})}catch(e){if(!actor||!(e instanceof ApiError)||e.message!=="Muitas referências. Solicite atendimento")throw e}
 const result=await confirmPayment(id as string,tx as string,slug as string);
 if(saved?.job_id&&(result.paid||result.refunded))await queue("finish",{job_id:saved.job_id,result:"confirmed"}).catch(()=>{});
 return result;
}
async function acceptWebhook(id:unknown,token:unknown,tx:unknown,slug:unknown){
 const o=await paymentOrder(id,token,tx,slug);
 if(o.payment_state!=="pending")return {success:true};
 await queue("enqueue",{id,transaction:tx,slug});
 // Acknowledge once the event is durable; the scheduled worker confirms it independently.
 return {success:true};
}
async function reconcileWorker(secret:unknown){
 if(typeof secret!=="string"||secret.length!==72)throw new ApiError("Acesso não autorizado.",403);
 let jobs:any[];
 try{jobs=await queue("claim",{secret})}catch(e){if(e instanceof ApiError&&e.status===409)throw new ApiError("Acesso não autorizado.",403);throw e}
 const settled=await Promise.allSettled(jobs.map(async j=>{
  let outcome="pending";
  try{const p=await confirmPayment(j.order_id,j.transaction_nsu,j.invoice_slug);if(p.paid||p.refunded)outcome="confirmed"}
  catch(e){outcome=e instanceof ApiError&&e.status===409?"divergent":"provider_unavailable"}
  await queue("finish",{job_id:j.id,attempt:j.attempts,result:outcome});
 }));
 if(settled.some(x=>x.status==="rejected"))throw new ApiError("Reprocessamento incompleto; nova tentativa programada.",503);
 return {ok:true,checked:jobs.length};
}
async function fingerprint(req:Request){
 const ip=(req.headers.get("cf-connecting-ip")||req.headers.get("x-forwarded-for")||"unknown").split(",")[0].trim().slice(0,100);
 const h=await crypto.subtle.digest("SHA-256",new TextEncoder().encode(getPayKey()+"|"+ip));
 return Array.from(new Uint8Array(h),x=>x.toString(16).padStart(2,"0")).join("");
}
Deno.serve(async req=>{
 const origin=req.headers.get("Origin")||"";
 const headers={"Content-Type":"application/json; charset=utf-8","Cache-Control":"no-store","Vary":"Origin","Access-Control-Allow-Origin":origins.has(origin)?origin:canonical,"Access-Control-Allow-Headers":"authorization,apikey,content-type,x-client-info","Access-Control-Allow-Methods":"POST,OPTIONS","Referrer-Policy":"no-referrer"};
 const send=(body:unknown,status=200)=>new Response(JSON.stringify(body),{status,headers});
 if(req.method==="OPTIONS")return new Response(null,{status:204,headers});
 if(req.method!=="POST")return send({error:"Método inválido."},405);
 if(origin&&!origins.has(origin))return send({error:"Origem não permitida."},403);
 try{
  if(!dbKey||!pubKey)throw new ApiError("Sistema temporariamente indisponível.",503);
  if(Number(req.headers.get("content-length")||0)>16384)throw new ApiError("Requisição excede o tamanho permitido.",413);
  const raw=await req.text();if(raw.length>16384)throw new ApiError("Requisição excede o tamanho permitido.",413);
  const body=JSON.parse(raw);
  if(!body||typeof body!=="object"||Array.isArray(body))throw new ApiError("Dados inválidos.");
  const u=new URL(req.url);
  if(u.pathname.endsWith("/webhook")){
   return send(await acceptWebhook(body.order_nsu,u.searchParams.get("token"),body.transaction_nsu,body.invoice_slug||body.slug));
  }
  const action=body.action;
  if(action==="reconcile_worker")return send(await reconcileWorker(body.secret));
  if(action==="club_referral_lookup"){
   if(!refValid(body.code))throw new ApiError("Link de indicação inválido.");
   const r=await jsonFetch(base+"/rest/v1/rpc/co_aspa_club_lookup_ref",{method:"POST",headers:dbHeaders(),body:JSON.stringify({p_ref:body.code})});
   if(!r.ok)throw new ApiError("Não foi possível consultar a indicação.",503);
   return send(await r.json());
  }
  if(["club_dashboard","club_book_bonus","club_cancel_bonus","club_profile"].includes(action)){
   const identity=await clubIdentity(req),member=identity.id;
   const op=action.slice(5);
   if(op==="book_bonus"&&!uuid(body.id))throw new ApiError("Reserva inválida.");
   if(op==="profile"&&body.pix_key&&!uuid(body.pix_key))throw new ApiError("Use uma chave Pix aleatória válida.");
   if(op==="cancel_bonus"&&!uuid(body.id))throw new ApiError("Reserva inválida.");
   const data=op==="book_bonus"?{id:body.id,day:body.day,slot:body.slot,customer_name:body.customer_name,phone:phone(body.phone),vehicle:body.vehicle}:op==="cancel_bonus"?{id:body.id}:op==="profile"?{display_name:body.display_name,username:body.username,mode:body.mode,pix_key:body.pix_key||null,consent:body.consent===true}:{};
   if(op==="dashboard"){const claim=await rpc("claim",{email:identity.email},member,"co_aspa_guest_booking");const dashboard=await club(op,data,member);const loyalty=await rpc("dashboard",{},member,"co_aspa_loyalty");return send({...dashboard,guest_claim:claim,loyalty});}
   return send(await club(op,data,member));
  }
  if(action==="config"){
   const d=await rpc("config");return send({...d,enabled:d.enabled&&payReady()});
  }
  if(action==="bump_offer"){
   if(!payReady()||!uuid(body.quote_id)||!uuid(body.service_id))throw new ApiError("Oferta indisponível.");
   return send(await rpc("bump_offer",{quote_id:body.quote_id,service_id:body.service_id,fingerprint:await fingerprint(req)}));
  }
  if(action==="slots")return send(await rpc("slots",{day:body.day}));
  if(action==="status"){
   if(!uuid(body.id)||!uuid(body.token))throw new ApiError("Reserva não encontrada.",404);
   return send(await rpc("status",{id:body.id,token:body.token}));
  }
  if(action==="verify")return send(await validatePayment(body.id,body.token,body.transaction,body.slug));
  if(action==="reserve"){
   if(!payReady())throw new ApiError("Agenda online temporariamente indisponível. Entre em contato pelo WhatsApp.",503);
   if(!uuid(body.id)||!uuid(body.token)||!uuid(body.service_id)||!Number.isSafeInteger(body.expected_cents))throw new ApiError("Confira o serviço e os horários.");
   if(body.headlight_addon===true&&!uuid(body.quote_id))throw new ApiError("Oferta indisponível.");
   const data={id:body.id,token:body.token,service_id:body.service_id,expected_cents:body.expected_cents,headlight_addon:body.headlight_addon===true,quote_id:body.headlight_addon===true?body.quote_id:null,slots:body.slots,customer_name:body.customer_name,phone:phone(body.phone),vehicle:body.vehicle,plate:body.plate||null,fingerprint:await fingerprint(req)};
   const hasAccount=!!req.headers.get("Authorization");
   if(body.referral_code!=null&&!refValid(body.referral_code))throw new ApiError("Link de indicação inválido.");
   const r=hasAccount?await club("reserve",{...data,referral_code:body.referral_code||null},await clubUser(req)):(body.guest_email!=null||body.referral_code?await rpc("reserve",{...data,email:body.guest_email,referral_code:body.referral_code||null},null,"co_aspa_guest_booking"):await rpc("reserve",data,null,"co_aspa_booking_plate")),o=r.order;
   if(o.state!=="hold"||new Date(o.checkout_expires).getTime()<=Date.now())throw new ApiError("Esta reserva expirou. Escolha outro horário.",409);
   if(o.checkout_url)return send({id:o.id,expires:o.checkout_expires,url:checkoutUrl(o.checkout_url)});
   if(!r.created)throw new ApiError("A cobrança está sendo preparada. Confira o status da reserva antes de tentar novamente.",409);
   // No name, phone or vehicle data transmitted to the operator; checkout collects its own details.
   const bump=Number(o.headlight_addon_cents||0);
   const items=[{quantity:1,price:Number(o.amount_cents)-bump,description:"Auto Spa Oliveira - "+o.service_title}];
   if(bump>0)items.push({quantity:1,price:bump,description:"Polimento de faróis - oferta com limpeza avulsa"});
   const p=await pay("/links",{handle,order_nsu:o.id,items,redirect_url:canonical+"/auto-spa/agendar/?retorno=1",webhook_url:base+"/functions/v1/auto-spa-agenda/webhook?token="+o.token,options:{single_payment:true,valid_until:o.checkout_expires,require_delivery_address:false,payment_methods_enabled:["pix","credit_card"]}});
   const link=checkoutUrl(p.url);
   await rpc("save_link",{id:o.id,url:link});
   return send({id:o.id,expires:o.checkout_expires,url:link});
  }
  const adminActions=["admin_day","admin_config","toggle","rule","manual","block","unblock","move","complete","cancel","pay","refund","recover","admin_verify","club_admin_summary","club_admin_link","club_admin_complete_bonus","club_admin_cancel_bonus","club_admin_prepare_pix","club_admin_record_pix","club_admin_cancel_pix","club_admin_loyalty_schedule","club_admin_loyalty_cancel","club_admin_loyalty_complete"];
  if(!adminActions.includes(action))throw new ApiError("Operação inválida.",404);
  const actor=await authorized(req);
  if(action==="club_admin_summary"){const dashboard=await club("admin_summary",body,actor);const loyalty=await rpc("admin_summary",{},actor,"co_aspa_loyalty");return send({...dashboard,loyalty});}
  if(action.startsWith("club_admin_loyalty_")){if(!uuid(body.id))throw new ApiError("Voucher inválido.");return send(await rpc("admin_"+action.slice("club_admin_loyalty_".length),{id:body.id,day:body.day,slot:body.slot},actor,"co_aspa_loyalty"));}
  if(action.startsWith("club_admin_")){
   if(action==="club_admin_prepare_pix"&&(!uuid(body.member_code)||!["initial","renewal"].includes(body.reward_kind)||(body.reward_kind==="renewal"&&(typeof body.cycle!=="string"||!/^\d{4}-\d{2}-01$/.test(body.cycle)))))throw new ApiError("Confira a competência e parceiro.");
   if(["club_admin_record_pix","club_admin_cancel_pix"].includes(action)&&!uuid(body.id))throw new ApiError("Repasse inválido.");
   if(action==="club_admin_link"&&(!uuid(body.id)||!uuid(body.member_code)))throw new ApiError("Confira o código do cliente.");
   if(["club_admin_complete_bonus","club_admin_cancel_bonus"].includes(action)&&!uuid(body.id))throw new ApiError("Reserva inválida.");
   return send(await club(action.slice(5),body,actor));
  }
  if(action==="admin_config"){const d=await rpc("config",{},actor);return send({...d,key_configured:payReady()})}
  if(action==="toggle"&&body.enabled===true&&!payReady())throw new ApiError("Configure primeiro a chave da InfinitePay.",409);
  if(action==="admin_day"){
   const d=await rpc(action,body,actor);
   try{
    const jobs=await queue("admin_status",{ids:(d.payments||[]).map((o:any)=>o.id)});
    const byOrder=new Map(jobs.map((j:any)=>[j.order_id,j]));
    return send({...d,payments:(d.payments||[]).map((o:any)=>({...o,reconciliation:byOrder.get(o.id)||null}))});
   }catch{return send({...d,reconciliation_unavailable:true})}
  }
  if(action==="admin_verify")return send(await validatePayment(body.id,null,body.transaction,body.slug,actor));
  if(action==="manual"){
   if(!uuid(body.id)||!uuid(body.token)||!uuid(body.service_id))throw new ApiError("Confira os dados do atendimento.");
   const r=await rpc("manual",{id:body.id,token:body.token,service_id:body.service_id,customer_name:body.customer_name,phone:phone(body.phone),vehicle:body.vehicle,plate:body.plate||null,amount_cents:body.amount_cents,slots:body.slots},actor,"co_aspa_booking_plate");
   return send({id:r.order.id,state:r.order.state,paid:r.order.payment_state==="paid"});
  }
  return send(await rpc(action,body,actor));
 }catch(e){if(e instanceof ApiError)return send({error:e.message},e.status);return send({error:"Não foi possível concluir a operação agora. Tente novamente ou fale conosco."},503)}
});