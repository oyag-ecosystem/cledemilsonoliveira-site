'use strict';
const $=s=>document.querySelector(s);
const url=window.SITE_CONFIG.supabaseUrl;
const apiKey=window.SITE_CONFIG.supabasePublishableKey;
let access=null, contacts=[], tasks=[];
const labels={geral:'Contato principal',auto_spa:'Auto Spa Oliveira',digital:'Serviços Digitais',oyag:'OYAG Ecosystem',educacao:'Educação e conteúdos',loja:'Top Mais Ofertas',escala_prime:'Açougueiro independente',primora:'Primora'};
function status(node,msg,ok=false){node.textContent=msg;node.classList.toggle('status-ok',ok)}
// Map safe Auth error codes to useful messages, never echo passwords or raw provider details.
function authError(code,statusCode){
 const messages={
  same_password:'Essa senha já está cadastrada. Escolha outra senha ou volte à tela de entrada e use a senha atual.',
  weak_password:'A senha não atende às regras de segurança do Supabase. Escolha uma senha mais forte e exclusiva.',
  invalid_credentials:'E-mail ou senha incorretos.',
  email_not_confirmed:'Confirme seu e-mail antes de entrar.',
  reauthentication_needed:'Solicite um novo link de recuperação para confirmar sua sessão.',
  reauthentication_not_valid:'Não foi possível confirmar sua sessão. Solicite outro link.',
  otp_expired:'O link expirou. Solicite outro link de recuperação.',
  flow_state_not_found:'O link é inválido ou já foi utilizado. Solicite outro link neste navegador.',
  flow_state_expired:'A sessão de recuperação expirou. Solicite outro link.',
  over_email_send_rate_limit:'Aguarde alguns minutos antes de solicitar outro e-mail.',
  over_request_rate_limit:'Muitas tentativas. Aguarde alguns minutos e tente novamente.'
 };
 if(Object.prototype.hasOwnProperty.call(messages,code))return messages[code];
 if(statusCode===429)return 'Muitas tentativas. Aguarde alguns minutos e tente novamente.';
 return 'Não foi possível concluir a operação. Verifique seus dados e tente novamente.';
}
async function api(path,{method='GET',data,auth=false,prefer}={}){
  const headers={apikey:apiKey};
  if(auth){if(!access)throw Error('Entre novamente.');headers.Authorization='Bearer '+access}
  if(data!==undefined)headers['Content-Type']='application/json';
  if(prefer)headers.Prefer=prefer;
  const res=await fetch(url+path,{method,headers,body:data===undefined?undefined:JSON.stringify(data),cache:'no-store'});
  if(res.status===401&&auth){endSession('Sua sessão expirou. Entre novamente.');throw Error('Sessão expirada.')}
  if(!res.ok){
    if(path.startsWith('/auth/v1/')){
      const error=await res.json().catch(()=>({}));
      throw Error(authError(error?.error_code||error?.code,res.status));
    }
    throw Error('Não foi possível concluir a operação. Verifique seus dados e tente novamente.');
  }
  if(res.status===204)return null;
  const body=await res.text();return body?JSON.parse(body):null;
}
function el(tag,text,cls){const e=document.createElement(tag);if(text!==undefined)e.textContent=text;if(cls)e.className=cls;return e}
function endSession(message=''){window.FinancialScale?.reset();access=null;if(typeof clearBusiness==='function')clearBusiness();contacts=[];tasks=[];showPanel('login');$('#passwordForm').reset();$('#recoveryForm').reset();$('#contacts').replaceChildren();$('#taskList').replaceChildren();$('#loginForm').reset();status($('#loginStatus'),message)}
$('#loginForm').addEventListener('submit',async e=>{
  e.preventDefault();const b=$('#loginButton');b.disabled=true;status($('#loginStatus'),'Verificando acesso...');
  const data=new FormData(e.target);hidePasswordFields();
  try{
    const r=await api('/auth/v1/token?grant_type=password',{method:'POST',data:{email:String(data.get('email')).trim(),password:String(data.get('password'))}});
    if(!r.access_token)throw Error('Acesso não autorizado.');
    access=r.access_token;
    await authorizeAdmin();
    $('#loginForm').reset();
    await loadWorkspace();
    showPanel('workspace');if(typeof routeBusiness==='function')routeBusiness();
  }catch(err){endSession(err.message||'Não foi possível entrar.')}finally{b.disabled=false}
});
$('#logout').addEventListener('click',async()=>{try{if(access)await api('/auth/v1/logout?scope=local',{method:'POST',auth:true})}catch{}finally{endSession()}});
async function loadWorkspace(){[contacts,tasks]=await Promise.all([api('/rest/v1/co_portal_contacts?select=slug,whatsapp&order=slug',{auth:true}),api('/rest/v1/co_portal_tasks?select=id,area,title,done,created_at&order=created_at.desc',{auth:true})]);renderContacts();renderTasks()}
function cleanPhone(v){let n=String(v).replace(/\D/g,'');if(n.length===10||n.length===11)n='55'+n;return n}
function validPhone(n){return /^55[1-9]\d[2-9]\d{7,8}$/.test(n)}
function renderContacts(){
 const c=$('#contacts');c.replaceChildren();
 const order=['geral','auto_spa','digital','escala_prime','oyag','educacao','loja','primora'];
 for(const row of [...contacts].sort((a,b)=>order.indexOf(a.slug)-order.indexOf(b.slug))){
   const form=el('form',undefined,'contact-row');
   const label=el('label',labels[row.slug]||row.slug);label.htmlFor='contact-'+row.slug;
   const input=el('input');input.id=label.htmlFor;input.type='tel';input.inputMode='tel';input.autocomplete='off';input.value=row.whatsapp||'';input.placeholder=row.slug==='geral'?'5514999999999':'Usar contato principal';input.maxLength=26;
   const button=el('button','Salvar','btn small primary');button.type='submit';
   const msg=el('span','','row-status');msg.setAttribute('role','status');
   form.append(label,input,button,msg);c.append(form);
   form.addEventListener('submit',async e=>{e.preventDefault();const n=cleanPhone(input.value);
    if((row.slug==='geral'&&!n)||(n&&!validPhone(n))){status(msg,'Informe DDD e número válido. Ex.: 5514999999999.');return}
    button.disabled=true;status(msg,'Salvando...');
    try{
      const result=await api('/rest/v1/co_portal_contacts?slug=eq.'+encodeURIComponent(row.slug),{method:'PATCH',data:{whatsapp:n||null},auth:true,prefer:'return=representation'});
      if(!result||result.length!==1)throw Error('Alteração não autorizada.');
      row.whatsapp=result[0].whatsapp;input.value=row.whatsapp||'';status(msg,'Contato atualizado nos novos canais públicos.',true);
    }catch(err){status(msg,err.message)}finally{button.disabled=false}
   })
 }
}
$('#taskForm').addEventListener('submit',async e=>{e.preventDefault();const b=$('#taskAdd');b.disabled=true;const f=new FormData(e.target);try{const title=String(f.get('title')).trim();if(!title)throw Error('Informe uma tarefa.');const v=await api('/rest/v1/co_portal_tasks',{method:'POST',data:{title,area:f.get('area')},auth:true,prefer:'return=representation'});if(v.length!==1)throw Error('Tarefa não registrada.');tasks.unshift(v[0]);e.target.reset();renderTasks();status($('#taskStatus'),'Tarefa adicionada.',true)}catch(err){status($('#taskStatus'),err.message)}finally{b.disabled=false}});
function renderTasks(){const list=$('#taskList');list.replaceChildren();$('#taskCount').textContent=tasks.filter(t=>!t.done).length+' em aberto';
 if(!tasks.length){list.append(el('p','Nenhuma tarefa cadastrada.','muted'));return}
 for(const t of tasks){const item=el('div',undefined,'task-item'+(t.done?' done':''));const check=el('input');check.type='checkbox';check.checked=t.done;check.setAttribute('aria-label','Concluir '+t.title);
 const copy=el('div');copy.append(el('strong',t.title),el('small',labels[t.area]||t.area));const remove=el('button','Excluir','btn small');remove.type='button';
 check.addEventListener('change',async()=>{check.disabled=true;try{const r=await api('/rest/v1/co_portal_tasks?id=eq.'+encodeURIComponent(t.id),{method:'PATCH',data:{done:check.checked},auth:true,prefer:'return=representation'});if(r.length!==1)throw Error('Operação não permitida.');t.done=r[0].done;renderTasks()}catch(err){check.checked=t.done;status($('#taskStatus'),err.message)}finally{check.disabled=false}});
 remove.addEventListener('click',async()=>{if(!confirm('Excluir esta tarefa?'))return;remove.disabled=true;try{const r=await api('/rest/v1/co_portal_tasks?id=eq.'+encodeURIComponent(t.id),{method:'DELETE',auth:true,prefer:'return=representation'});if(r.length!==1)throw Error('Operação não permitida.');tasks=tasks.filter(x=>x.id!==t.id);renderTasks()}catch(err){status($('#taskStatus'),err.message);remove.disabled=false}});
 item.append(check,copy,remove);list.append(item)}
}

// Auth: recovery uses PKCE. Only the verifier (not a session/token) is held in
// localStorage temporarily; the authenticated session is kept in memory.
const verifierKey='co.portal.recovery.verifier';
// Password visibility is local to the current form, hidden by default and reset on navigation.
function setPasswordVisibility(button,visible){
 const input=document.getElementById(button.dataset.passwordToggle);
 if(!input)return;
 input.type=visible?'text':'password';
 button.textContent=visible?'Ocultar':'Mostrar';
 button.setAttribute('aria-pressed',String(visible));
 const labels={loginPassword:'senha de acesso',newPassword:'nova senha',confirmPassword:'confirmação da senha'};
 button.setAttribute('aria-label',(visible?'Ocultar ':'Mostrar ')+(labels[input.id]||'senha'));
}
function hidePasswordFields(){document.querySelectorAll('[data-password-toggle]').forEach(button=>setPasswordVisibility(button,false))}
document.querySelectorAll('[data-password-toggle]').forEach(button=>button.addEventListener('click',()=>setPasswordVisibility(button,button.getAttribute('aria-pressed')!=='true')));
document.addEventListener('visibilitychange',()=>{if(document.hidden)hidePasswordFields()});
function showPanel(name){hidePasswordFields();for(const id of ['login','recovery','passwordPanel','workspace'])$('#'+id).hidden=id!==name;}
async function authorizeAdmin(){
 const rows=await api('/rest/v1/co_portal_admin?select=user_id',{auth:true});
 if(!Array.isArray(rows)||rows.length!==1){access=null;throw Error('Esta conta não tem acesso à central.')}
}
const b64url=bytes=>btoa(String.fromCharCode(...bytes)).replace(/\+/g,'-').replace(/\//g,'_').replace(/=+$/,'');
$('#showRecovery').addEventListener('click',()=>{const email=$('#loginForm').elements.email.value;$('#recoveryForm').elements.email.value=email;status($('#recoveryStatus'),'');showPanel('recovery')});
$('#backLogin').addEventListener('click',()=>showPanel('login'));
$('#recoveryForm').addEventListener('submit',async e=>{
 e.preventDefault();const btn=$('#recoveryButton');btn.disabled=true;status($('#recoveryStatus'),'Enviando solicitação...');
 try{
  if(!window.isSecureContext||!crypto.subtle)throw Error('Abra a central pelo endereço HTTPS.');
  const verifier=b64url(crypto.getRandomValues(new Uint8Array(32)));
  const challenge=b64url(new Uint8Array(await crypto.subtle.digest('SHA-256',new TextEncoder().encode(verifier))));
  localStorage.setItem(verifierKey,JSON.stringify({verifier,expires:Date.now()+20*60*1000}));
  const redirect='https://cledemilsonoliveira.com/gestao/';
  await api('/auth/v1/recover?redirect_to='+encodeURIComponent(redirect),{method:'POST',data:{email:String(new FormData(e.target).get('email')).trim(),code_challenge:challenge,code_challenge_method:'s256'}});
  status($('#recoveryStatus'),'Se o e-mail estiver cadastrado, você receberá as instruções. Abra o link neste mesmo navegador e dispositivo.',true);
 }catch(err){localStorage.removeItem(verifierKey);status($('#recoveryStatus'),err.message||'Não foi possível solicitar a recuperação.')}
 finally{btn.disabled=false}
});
function showPassword(){status($('#passwordStatus'),'');$('#passwordForm').reset();showPanel('passwordPanel');$('#passwordForm').elements.password.focus()}
$('#changePassword').addEventListener('click',showPassword);
async function signOut(){try{if(access)await api('/auth/v1/logout?scope=local',{method:'POST',auth:true})}catch{}}
$('#cancelPassword').addEventListener('click',async()=>{await signOut();endSession()});
$('#passwordForm').addEventListener('submit',async e=>{
 e.preventDefault();const btn=$('#passwordButton');const f=new FormData(e.target),password=String(f.get('password')),confirmation=String(f.get('confirm'));
 if(password.length<8||password!==confirmation){status($('#passwordStatus'),'Use pelo menos 8 caracteres e confirme a mesma senha.');return}
 hidePasswordFields();btn.disabled=true;status($('#passwordStatus'),'Verificando acesso e salvando...');
 try{await authorizeAdmin();await api('/auth/v1/user',{method:'PUT',data:{password},auth:true});await signOut();endSession();status($('#loginStatus'),'Senha definida com sucesso. Entre com sua nova senha.',true)}
 catch(err){status($('#passwordStatus'),err.message||'Não foi possível salvar a senha. Solicite outro link se necessário.')}
 finally{btn.disabled=false}
});
(async function finishRecovery(){
 const query=new URLSearchParams(location.search),fragment=new URLSearchParams(location.hash.slice(1));
 const code=query.get('code');
 const hasAuthParams=code||query.has('error')||fragment.has('error')||fragment.has('access_token')||fragment.has('refresh_token');
 if(!hasAuthParams)return;
 history.replaceState(null,'',location.pathname);
 try{
  const saved=JSON.parse(localStorage.getItem(verifierKey)||'null');localStorage.removeItem(verifierKey);const verifier=saved&&saved.expires>Date.now()?saved.verifier:null;
  if(!code||!verifier)throw Error('Link inválido ou expirado. Solicite outro link neste navegador.');
  status($('#loginStatus'),'Validando o link de recuperação...');
  const session=await api('/auth/v1/token?grant_type=pkce',{method:'POST',data:{auth_code:code,code_verifier:verifier}});
  if(!session?.access_token)throw Error('Link inválido ou expirado.');
  access=session.access_token;await authorizeAdmin();showPassword();
 }catch(err){endSession(err.message||'Não foi possível validar o link.')}
})();
