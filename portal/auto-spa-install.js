'use strict';
(()=>{
 let deferred=null, justInstalled=false;
 const standalone=()=>matchMedia('(display-mode: standalone)').matches||navigator.standalone===true;
 function update(){
  const opened=standalone();
  document.documentElement.classList.toggle('aspa-standalone',opened);
  document.documentElement.classList.toggle('aspa-app-entry',opened||new URLSearchParams(location.search).get('app')==='1');
  for(const node of document.querySelectorAll('[data-aspa-install]'))node.hidden=opened||justInstalled;
  for(const node of document.querySelectorAll('[data-aspa-installed]'))node.hidden=!(opened||justInstalled);
  for(const node of document.querySelectorAll('[data-aspa-native]'))node.hidden=!deferred||opened||justInstalled;
 }
 function showGuide(){
  const guide=document.getElementById('aspaInstallGuide');
  if(!guide){location.assign('/auto-spa/app/');return}
  guide.open=true;
  guide.scrollIntoView({block:'start',behavior:matchMedia('(prefers-reduced-motion: reduce)').matches?'auto':'smooth'});
  guide.querySelector('summary')?.focus({preventScroll:true});
 }
 async function install(){
  if(standalone()||justInstalled){location.assign('/auto-spa/club/?app=1');return}
  if(!deferred){showGuide();return}
  const prompt=deferred;deferred=null;
  let accepted=false;
  try{await prompt.prompt();const choice=await prompt.userChoice;accepted=choice.outcome==='accepted'}catch{showGuide()}
  if(accepted){justInstalled=true;const s=document.getElementById('aspaInstallStatus');if(s)s.textContent='Solicitação de instalação aceita. Abra o Auto Spa pelo ícone na tela inicial.'}
  update();
 }
 window.addEventListener('beforeinstallprompt',event=>{event.preventDefault();deferred=event;update()});
 window.addEventListener('appinstalled',()=>{deferred=null;justInstalled=true;update();const s=document.getElementById('aspaInstallStatus');if(s)s.textContent='Aplicativo instalado. Abra pelo novo ícone.'});
 matchMedia('(display-mode: standalone)').addEventListener?.('change',update);
 function init(){
  update();
  const ua=navigator.userAgent||'',ios=/iPhone|iPad|iPod/i.test(ua)||(navigator.platform==='MacIntel'&&navigator.maxTouchPoints>1);
  const hint=document.getElementById('aspaPlatformHint');if(hint)hint.textContent=ios?'No iPhone ou iPad, abra esta página no Safari e siga as instruções abaixo.':/Android/i.test(ua)?'No Android, use o Chrome ou outro navegador compatível com instalação.':'Abra esta página no navegador do celular para instalar.';
  for(const b of document.querySelectorAll('[data-aspa-install-button]'))b.addEventListener('click',install);
  if('serviceWorker' in navigator&&location.origin===new URL(location.href).origin)navigator.serviceWorker.register('/auto-spa/sw.js',{scope:'/auto-spa/'}).catch(()=>{});
 }
 if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',init,{once:true});else init();
})();

