import { calculate, normalize } from "./calculator.js";
const base=Deno.env.get("SUPABASE_URL")!;
function envKey(group:string,legacy:string){try{const v=JSON.parse(Deno.env.get(group)||"{}").default;if(v)return v}catch{}return Deno.env.get(legacy)||""}
const dbKey=envKey("SUPABASE_SECRET_KEYS","SUPABASE_SERVICE_ROLE_KEY"),pubKey=envKey("SUPABASE_PUBLISHABLE_KEYS","SUPABASE_ANON_KEY");
class ApiError extends Error{constructor(message:string,public status=400){super(message)}}
const fetchSafe=(url:string,init:RequestInit)=>fetch(url,{...init,redirect:"error",signal:AbortSignal.timeout(12000)});
async function rpc(action:string,data:Record<string,unknown>,actor:string,fn="co_scale_api"){
 const r=await fetchSafe(base+"/rest/v1/rpc/"+fn,{method:"POST",headers:{apikey:dbKey,...(dbKey.startsWith("eyJ")?{Authorization:"Bearer "+dbKey}:{}),"Content-Type":"application/json"},body:JSON.stringify({p_action:action,p_data:data,p_actor:actor})});
 const j=await r.json().catch(()=>({}));if(!r.ok)throw new ApiError(j.code==="P0001"?j.message:"Não foi possível concluir a operação.",j.code==="P0001"?409:503);return j;
}
Deno.serve(async req=>{
 const origin=req.headers.get("Origin")||"";
 // Set SCALE_ALLOWED_ORIGINS to the HTTPS domain(s) of each replicated installation.
 const allowed=(Deno.env.get("SCALE_ALLOWED_ORIGINS")||"https://cledemilsonoliveira.com,https://www.cledemilsonoliveira.com").split(",").map(s=>s.trim()).filter(Boolean);
 const headers={"Access-Control-Allow-Origin":allowed.includes(origin)?origin:allowed[0],"Access-Control-Allow-Headers":"authorization,apikey,content-type","Access-Control-Allow-Methods":"POST,OPTIONS","Content-Type":"application/json;charset=utf-8","Cache-Control":"no-store","Vary":"Origin"};
 const send=(data:unknown,status=200)=>new Response(JSON.stringify(data),{status,headers});
 if(origin&&!allowed.includes(origin))return send({error:"Origem não autorizada."},403);
 if(req.method==="OPTIONS")return new Response(null,{status:204,headers});
 if(req.method!=="POST")return send({error:"Método inválido."},405);
 try{
   const auth=req.headers.get("Authorization")||"";
   if(!/^Bearer [A-Za-z0-9_.-]+$/.test(auth))throw new ApiError("Entre na sua conta.",401);
   const check=await fetchSafe(base+"/auth/v1/user",{headers:{apikey:pubKey,Authorization:auth}});
   if(!check.ok)throw new ApiError("Entre novamente na sua conta.",401);
   const u=await check.json();
   if(typeof u.id!=="string"||u.is_anonymous||!u.email_confirmed_at||typeof u.email!=="string")throw new ApiError("Confirme seu e-mail.",403);
   const raw=await req.text();if(raw.length>16000)throw new ApiError("Dados excessivos.");
   const body=JSON.parse(raw);if(!body||typeof body!=="object"||Array.isArray(body))throw new ApiError("Dados inválidos.");
   const action=body.action;
   if(action==="calculate"){
     const status=await rpc("status",{},u.id);if(!status.active)throw new ApiError("Ative ou renove a assinatura para simular.",403);
     try{return send(calculate(body.inputs||{}))}catch(e){throw new ApiError(e instanceof Error?e.message:"Dados inválidos.")}
   }
   if(action==="preferences_load"||action==="preferences_delete"){
     return send(await rpc(action==="preferences_load"?"load":"delete",{},u.id,"co_scale_preferences_api"));
   }
   if(action==="preferences_save"){
     let settings;try{settings=normalize(body.inputs||{})}catch(e){throw new ApiError(e instanceof Error?e.message:"Dados inválidos.")}
     return send(await rpc("save",{settings},u.id,"co_scale_preferences_api"));
   }
   if(!["status","request","cancel_request","admin_list","admin_confirm"].includes(action))throw new ApiError("Operação inválida.");
   return send(await rpc(action,{...(body.data||{}),verified_email:u.email},u.id));
 }catch(e){return send({error:e instanceof ApiError?e.message:"Não foi possível concluir. Tente novamente."},e instanceof ApiError?e.status:400)}
});
