'use strict';
(()=>{
 const normalize=value=>String(value||'').normalize('NFD').replace(/[\u0300-\u036f]/g,'').toLowerCase().trim().replace(/\s+/g,' ');
 // Keep labels aligned across service cards and the preselected booking page.
 function kind(title){
  const t=normalize(title);
  if(/\bquinzenal\b/.test(t))return 'fortnight';
  if(/\bmensal\b/.test(t))return 'monthly';
  if(/\bfaro(?:l|is)\b/.test(t))return 'headlight';
  if(/\bpolimento\b|\bcristalizacao\b/.test(t))return 'polish';
  if(/\b(?:moto|motos|motocicleta|motocicletas)\b/.test(t))return 'motorcycle';
  if(/\blimpeza\b|\blavagem\b|\bhigienizacao\b/.test(t))return 'cleaning';
  return 'other';
 }
 const onlineLabels={monthly:'Contratar pacote mensal',fortnight:'Contratar pacote quinzenal',headlight:'Agendar polimento de faróis',polish:'Agendar polimento e cristalização',motorcycle:'Agendar limpeza de moto',cleaning:'Agendar limpeza automotiva'};
 const consultationLabels={monthly:'Consultar pacote mensal',fortnight:'Consultar pacote quinzenal',headlight:'Consultar polimento de faróis',polish:'Consultar polimento e cristalização',motorcycle:'Solicitar orçamento para moto',cleaning:'Consultar limpeza automotiva'};
 function label(title,{online=true,quote=false}={}){
  const category=kind(title),name=String(title||'').trim();
  const chosen=online&&!quote?onlineLabels:consultationLabels;
  if(chosen[category])return chosen[category];
  const verb=online&&!quote?'Agendar':quote?'Solicitar orçamento para':'Consultar';
  return name?verb+' '+name.charAt(0).toLowerCase()+name.slice(1):verb+' serviço';
 }
 function bookingHref(id,search=''){
  const params=new URLSearchParams();params.set('servico',String(id));
  const ref=new URLSearchParams(search).get('ref');
  if(ref&&(/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(ref)||/^[a-z][a-z0-9._-]{1,28}[a-z0-9]$/i.test(ref)))params.set('ref',ref);
  return '/auto-spa/agendar/?'+params.toString();
 }
 window.AutoSpaServiceCTA=Object.freeze({label,bookingHref});
})();
