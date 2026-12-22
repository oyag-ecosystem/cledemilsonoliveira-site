// Auto Spa booking API. No client is allowed to write payment or reservation tables directly.
const base=Deno.env.get("SUPABASE_URL")!;
function envKey(group:string,legacy:string){try{const v=JSON.parse(Deno.env.get(group)||"{}").default;if(v)return v}catch{}return Deno.env.get(legacy)||""}
const dbKey=envKey("SUPABASE_SECRET_KEYS","SUPABASE_SERVICE_ROLE_KEY");
const pubKey=envKey("SUPABASE_PUBLISHABLE_KEYS","SUPABASE_ANON_KEY");
const origins=new Set(["https://cledemilsonoliveira.com","https://www.cledemilsonoliveira.com"]);
const uuid=(s:unknown)=>typeof s==="string"&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(s);
const dbHeaders=()=>({apikey:dbKey,...(dbKey.startsWith("eyJ")?{Authorization:"Bearer "+dbKey}:{}),"Content-Type":"application/json"});
class ApiError extends Error{constructor(message:string,public status=400){super(message)}}
async function jsonFetch(target:string,init:RequestInit){return await fetch(target,{...init,redirect:"error",signal:AbortSignal.timeout(12000)})}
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

async function reminder(action:string,data:Record<string,unknown>,actor:string|null){
 const r=await jsonFetch(base+"/rest/v1/rpc/co_aspa_reminders",{method:"POST",headers:dbHeaders(),body:JSON.stringify({p_action:action,p_data:data,p_actor:actor})});
 const b=await r.json().catch(()=>({}));if(!r.ok)throw new ApiError(b.code==="P0001"&&typeof b.message==="string"?b.message:"Não foi possível consultar a confirmação.",b.code==="P0001"?409:503);return b;
}
Deno.serve(async(req:Request)=>{
 const origin=req.headers.get("origin");const headers={"Content-Type":"application/json","Cache-Control":"no-store","Vary":"Origin","Access-Control-Allow-Origin":origin&&origins.has(origin)?origin:"https://cledemilsonoliveira.com","Access-Control-Allow-Headers":"apikey,authorization,content-type,x-client-info","Access-Control-Allow-Methods":"POST,OPTIONS"};
 const send=(data:unknown,status=200)=>new Response(JSON.stringify(data),{status,headers});
 if(origin&&!origins.has(origin))return send({error:"Origem não permitida"},403);
 if(req.method==="OPTIONS")return new Response(null,{status:204,headers});
 if(req.method!=="POST")return send({error:"Método inválido"},405);
 try{
  const body=await req.json(),action=body.action;
  if(action==="public_get"||action==="public_reply"){
   if(!uuid(body.token))throw new ApiError("Link inválido.");
   if(action==="public_reply"&&!["confirmed","reschedule"].includes(body.response))throw new ApiError("Resposta inválida.");
   return send(await reminder(action,{token:body.token,response:body.response},null));
  }
  if(action==="club_list")return send(await reminder(action,{},await clubUser(req)));
  if(!["admin_list","admin_mark","admin_details"].includes(action))throw new ApiError("Operação inválida",404);
  const actor=await authorized(req);
  if(action==="admin_list")return send(await reminder(action,{},actor));
  if(!uuid(body.slot_id))throw new ApiError("Agendamento inválido");
  return send(await reminder(action,{slot_id:body.slot_id,response:body.response,plate:body.plate,phone:body.phone},actor));
 }catch(e){return e instanceof ApiError?send({error:e.message},e.status):send({error:"Não foi possível concluir a confirmação."},503)}
});
