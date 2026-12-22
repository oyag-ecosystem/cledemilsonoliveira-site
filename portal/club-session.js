'use strict';
(()=>{
 const c=window.SITE_CONFIG||{},key='aspa-club-session-v1',keepMs=30*24*60*60*1000;
 let refreshing=null;
 function remove(store){try{store.removeItem(key)}catch{}}
 function read(){
   for(const type of ['sessionStorage','localStorage']){
     try{
       const store=window[type],s=JSON.parse(store.getItem(key)||'null');
       if(!s)continue;
       if(typeof s.access!=='string'||!Number.isFinite(s.until)||(type==='localStorage'&&(!Number.isFinite(s.keepUntil)||s.keepUntil<=Date.now()))||(!s.refresh&&s.until<=Date.now()+10000)){remove(store);continue}
       return {store,s,type};
     }catch{}
   }
   return null;
 }
 function get(){const entry=read();return entry?.s.until>Date.now()+10000?entry.s.access:null}
 function clear(){for(const type of ['sessionStorage','localStorage'])try{remove(window[type])}catch{}}
 function save(store,r,keepUntil){
   if(typeof r.access_token!=='string'||!Number.isFinite(Number(r.expires_in))||Number(r.expires_in)<=0||typeof r.refresh_token!=='string')throw Error('Não foi possível entrar. Tente novamente.');
   const s={access:r.access_token,refresh:r.refresh_token,until:Date.now()+Number(r.expires_in)*1000,...(keepUntil?{keepUntil}:{})};
   try{store.setItem(key,JSON.stringify(s))}catch{throw Error('Permita o armazenamento de sessão no navegador para entrar.')}
   return s.access;
 }
 async function auth(path,body,access=null){
   const r=await fetch(c.supabaseUrl+'/auth/v1/'+path,{method:'POST',headers:{apikey:c.supabasePublishableKey,'Content-Type':'application/json',...(access?{Authorization:'Bearer '+access}:{})},body:JSON.stringify(body),cache:'no-store'});
   const j=await r.json().catch(()=>({}));
   if(!r.ok){const e=Error(j.error_code==='email_not_confirmed'?'Confirme o e-mail antes de entrar.':j.error_code==='over_email_send_rate_limit'?'Aguarde alguns minutos para solicitar outro e-mail.':'Não foi possível concluir. Confira seus dados ou tente novamente.');e.status=r.status;throw e}
   return j;
 }
 // Serialize rotating refresh tokens across tabs in browsers supporting Web Locks.
 function locked(fn){return window.navigator?.locks?.request?window.navigator.locks.request('aspa-club-auth',fn):fn()}
 async function refreshToken(){
   const current=read();if(!current)return null;
   if(current.s.until>Date.now()+10000)return current.s.access;
   if(!current.s.refresh)return null;
   try{
     const result=await auth('token?grant_type=refresh_token',{refresh_token:current.s.refresh});
     const latest=read();
     if(!latest||latest.s.refresh!==current.s.refresh||latest.type!==current.type)return get();
     return save(current.store,result,current.s.keepUntil);
   }catch(e){
     if([400,401,403].includes(e.status)){
       const latest=read();if(latest?.s.refresh===current.s.refresh&&latest.type===current.type)remove(current.store);
       return get();
     }
     throw e;
   }
 }
 async function restore(){
   const valid=get();if(valid)return valid;
   if(!read())return null;
   if(!refreshing)refreshing=Promise.resolve(locked(refreshToken)).finally(()=>{refreshing=null});
   return refreshing;
 }
 async function login(email,password,remember=false){
   return locked(async()=>{
     const r=await auth('token?grant_type=password',{email,password});
     clear();
     return save(remember?window.localStorage:window.sessionStorage,r,remember?Date.now()+keepMs:undefined);
   });
 }
 async function logout(){
   return locked(async()=>{
     let token=get();if(!token)try{token=await refreshToken()}catch{}
     clear();if(token)await auth('logout?scope=local',{},token).catch(()=>{});
   });
 }
 async function signup(email,password){await auth('signup',{email,password})}
 async function api(action,data={},need=true){
   const t=need?await restore():null;if(need&&!t)throw Error('Entre na sua conta do Club.');
   const r=await fetch(c.supabaseUrl+'/functions/v1/auto-spa-agenda',{method:'POST',headers:{apikey:c.supabasePublishableKey,'Content-Type':'application/json',...(need&&t?{Authorization:'Bearer '+t}:{})},body:JSON.stringify({action,...data}),cache:'no-store'});
   const j=await r.json().catch(()=>({}));if(r.status===401&&need&&read()?.s.access===t)clear();
   if(!r.ok)throw Error(j.error||'Não foi possível concluir a operação.');return j;
 }
 window.AutoSpaClub=Object.freeze({get,restore,clear,login,logout,signup,api});
})();
