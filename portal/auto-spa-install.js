'use strict';
(()=>{
 let deferred=null, justInstalled=false;
 const standalone=()=>matchMedia('(display-mode: standalone)').matches||navigator.standalone===true;
 function platformHint(){
  const ua=navigator.userAgent||'',ios=/iPhone|iPad|iPod/i.test(ua)||(navigator.platform==='MacIntel'&&navigator.maxTouchPoints>1);
  if(deferred)return 'Toque em instalar e confirme no seu navegador.';
  if(ios)return 'No iPhone ou iPad, use o Safari para adicionar à Tela de Início.';
  if(/Android/i.test(ua))return 'No Android, toque em instalar. Se a confirmação não aparecer, abra no Chrome e siga o guia.';
  return 'A instalação depende do navegador. No celular, abra esta página no Chrome ou Safari.';
 }
 function update(){
  const opened=standalone();
  document.documentElement.classList.toggle('aspa-standalone',opened);
  document.documentElement.classList.toggle('aspa-app-entry',opened||new URLSearchParams(location.search).get('app')==='1');
  for(const node of document.querySelectorAll('[data-aspa-install]'))node.hidden=opened||justInstalled;
  for(const node of document.querySelectorAll('[data-aspa-installed]'))node.hidden=!(opened||justInstalled);
  for(const node of document.querySelectorAll('[data-aspa-native]'))node.hidden=!deferred||opened||justInstalled;
  const hint=document.getElementById('aspaPlatformHint');if(hint)hint.textContent=platformHint();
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
  // Progressive enhancement: links remain usable without JS. With a native
  // install prompt, handle the user's first click without an intermediate page.
  for(const b of document.querySelectorAll('[data-aspa-install-button]'))b.addEventListener('click',event=>{
   if(event.button!==undefined&&event.button!==0||event.metaKey||event.ctrlKey||event.altKey||event.shiftKey)return;
   event.preventDefault();install();
  });
  if('serviceWorker' in navigator&&location.origin===new URL(location.href).origin)navigator.serviceWorker.register('/auto-spa/sw.js',{scope:'/auto-spa/'}).catch(()=>{});
 }
 if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',init,{once:true});else init();
})();


