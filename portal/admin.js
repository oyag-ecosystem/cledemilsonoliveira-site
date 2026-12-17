'use strict';
const $=s=>document.querySelector(s);
const url=window.SITE_CONFIG.supabaseUrl;
const apiKey=window.SITE_CONFIG.supabasePublishableKey;
let access=null, contacts=[], tasks=[];
const labels={geral:'Contato principal',auto_spa:'Auto Spa Oliveira',digital:'Serviços Digitais',oyag:'OYAG Ecosystem',educacao:'Educação e conteúdos',loja:'Top Mais Ofertas',escala_prime:'Escala Prime',primora:'Primora'};
function status(node,msg,ok=false){node.textContent=msg;node.classList.toggle('status-ok',ok)}
async function api(path,{method='GET',data,auth=false,prefer}={}){
  const headers={apikey:apiKey};
  if(auth){if(!access)throw Error('Entre novamente.');headers.Authorization='Bearer '+access}
  if(data!==undefined)headers['Content-Type']='application/json';
  if(prefer)headers.Prefer=prefer;
  const res=await fetch(url+path,{method,headers,body:data===undefined?undefined:JSON.stringify(data),cache:'no-store'});
  if(res.status===401&&auth){endSession('Sua sessão expirou. Entre novamente.');throw Error('Sessão expirada.')}
  if(!res.ok)throw Error('Não foi possível concluir a operação. Verifique seus dados e tente novamente.');
  if(res.status===204)return null;
  return res.json();
}
function el(tag,text,cls){const e=document.createElement(tag);if(text!==undefined)e.textContent=text;if(cls)e.className=cls;return e}
function endSession(message=''){access=null;contacts=[];tasks=[];$('#workspace').hidden=true;$('#login').hidden=false;$('#contacts').replaceChildren();$('#taskList').replaceChildren();$('#loginForm').reset();status($('#loginStatus'),message)}
$('#loginForm').addEventListener('submit',async e=>{
  e.preventDefault();const b=$('#loginButton');b.disabled=true;status($('#loginStatus'),'Verificando acesso...');
  const data=new FormData(e.target);
  try{
    const r=await api('/auth/v1/token?grant_type=password',{method:'POST',data:{email:String(data.get('email')).trim(),password:String(data.get('password'))}});
    if(!r.access_token)throw Error('Acesso não autorizado.');
    access=r.access_token;
    const allowed=await api('/rest/v1/co_portal_admin?select=singleton',{auth:true});
    if(allowed.length!==1){access=null;throw Error('Esta conta não tem acesso à central.')}
    $('#loginForm').reset();
    await loadWorkspace();
    $('#login').hidden=true;$('#workspace').hidden=false;
  }catch(err){endSession(err.message||'Não foi possível entrar.')}finally{b.disabled=false}
});
$('#logout').addEventListener('click',async()=>{try{if(access)await api('/auth/v1/logout?scope=local',{method:'POST',auth:true})}catch{}finally{endSession()}});
async function loadWorkspace(){[contacts,tasks]=await Promise.all([api('/rest/v1/co_portal_contacts?select=slug,whatsapp&order=slug',{auth:true}),api('/rest/v1/co_portal_tasks?select=id,area,title,done,created_at&order=created_at.desc',{auth:true})]);renderContacts();renderTasks()}
function cleanPhone(v){let n=String(v).replace(/\D/g,'');if(n.length===10||n.length===11)n='55'+n;return n}
function validPhone(n){return /^55[1-9]\d[2-9]\d{7,8}$/.test(n)}
function renderContacts(){
 const c=$('#contacts');c.replaceChildren();
 const order=['geral','auto_spa','digital','oyag','educacao','loja','escala_prime','primora'];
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
