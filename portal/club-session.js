'use strict';
(()=>{
 const c=window.SITE_CONFIG||{},key='aspa-club-session-v1';
 function get(){try{const s=JSON.parse(sessionStorage.getItem(key)||'null');if(s&&typeof s.access==='string'&&s.until>Date.now()+10000)return s.access;sessionStorage.removeItem(key)}catch{}return null}
 function clear(){try{sessionStorage.removeItem(key)}catch{}}
 async function auth(path,body,access=null){const r=await fetch(c.supabaseUrl+'/auth/v1/'+path,{method:'POST',headers:{apikey:c.supabasePublishableKey,'Content-Type':'application/json',...(access?{Authorization:'Bearer '+access}:{})},body:JSON.stringify(body),cache:'no-store'});const j=await r.json().catch(()=>({}));if(!r.ok)throw Error(j.error_code==='email_not_confirmed'?'Confirme o e-mail antes de entrar.':j.error_code==='over_email_send_rate_limit'?'Aguarde alguns minutos para solicitar outro e-mail.':'Não foi possível concluir. Confira seus dados ou tente novamente.');return j}
 async function login(email,password){const r=await auth('token?grant_type=password',{email,password});if(!r.access_token||!r.expires_in)throw Error('Não foi possível entrar.');try{sessionStorage.setItem(key,JSON.stringify({access:r.access_token,until:Date.now()+Number(r.expires_in)*1000}))}catch{throw Error('Permita armazenamento de sessão no navegador para entrar.')}return r.access_token}
 async function logout(){const t=get();clear();if(t)await auth('logout?scope=local',{},t).catch(()=>{})}
 async function signup(email,password){await auth('signup',{email,password})}
 async function api(action,data={},need=true){const t=get();if(need&&!t)throw Error('Entre na sua conta do Club.');const r=await fetch(c.supabaseUrl+'/functions/v1/auto-spa-agenda',{method:'POST',headers:{apikey:c.supabasePublishableKey,'Content-Type':'application/json',...(need&&t?{Authorization:'Bearer '+t}:{})},body:JSON.stringify({action,...data}),cache:'no-store'});const j=await r.json().catch(()=>({}));if(r.status===401&&need)clear();if(!r.ok)throw Error(j.error||'Não foi possível concluir a operação.');return j}
 window.AutoSpaClub=Object.freeze({get,clear,login,logout,signup,api});
})();
