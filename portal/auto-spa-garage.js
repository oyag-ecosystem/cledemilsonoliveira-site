'use strict';
(()=>{
 const $=id=>document.getElementById(id), date=s=>String(s||'').slice(0,10).split('-').reverse().join('/');
 const clock=m=>String(Math.floor(m/60)).padStart(2,'0')+':'+String(m%60).padStart(2,'0');
 const minute=s=>{const n=Number(s);return Number.isInteger(n)&&s!==null&&s!==''?(n>=0&&n<=3?420+n*150:n*10):NaN};
 const slotLabel=s=>{const m=minute(s);return Number.isFinite(m)&&m>=420&&m<1140?clock(m):'Horário a confirmar'};
 function localParts(){const parts=Object.fromEntries(new Intl.DateTimeFormat('en-CA',{timeZone:'America/Sao_Paulo',year:'numeric',month:'2-digit',day:'2-digit',hour:'2-digit',minute:'2-digit',hourCycle:'h23'}).formatToParts(new Date()).map(x=>[x.type,x.value]));return {day:parts.year+'-'+parts.month+'-'+parts.day,minute:Number(parts.hour)*60+Number(parts.minute)}}
 function setText(id,value){const node=$(id);if(node)node.textContent=value}
 function render(d){
  if(!$('aspaGarage'))return;
  document.body.classList.add('aspa-account-active');$('aspaGarage').hidden=false;$('aspaAppNav').hidden=false;
  const partner=d.mode==='partner',orders=Array.isArray(d.orders)?d.orders:[],vehicles=new Map(),upcoming=[],now=localParts();
  for(const o of orders){
   if(o.vehicle){const label=String(o.vehicle),plate=String(o.plate||'');const key=plate?plate.toUpperCase():label.toLowerCase();if(!vehicles.has(key))vehicles.set(key,{label,plate})}
   if(o.payment_state!=='paid')continue;
   for(const a of o.appointments||[]){
    if(!['reserved','active','confirmed'].includes(a.state)||!/^[0-9]{4}-[0-9]{2}-[0-9]{2}$/.test(a.day))continue;
    const m=minute(a.slot);if(!Number.isFinite(m)||m<420||m>=1140||a.day<now.day||a.day===now.day&&m<now.minute)continue;
    upcoming.push({day:a.day,minute:m,slot:a.slot,service:o.service_title,vehicle:o.vehicle,plate:o.plate});
   }
  }
  for(const b of d.bonuses||[]){const m=minute(b.slot);if(b.state==='reserved'&&/^[0-9]{4}-[0-9]{2}-[0-9]{2}$/.test(b.day)&&Number.isFinite(m)&&m>=420&&m<1140&&(b.day>now.day||b.day===now.day&&m>=now.minute))upcoming.push({day:b.day,minute:m,slot:b.slot,service:'Limpeza bônus',vehicle:b.vehicle})}
  upcoming.sort((a,b)=>a.day.localeCompare(b.day)||a.minute-b.minute);
  const next=upcoming[0];setText('aspaGarageTitle',partner?'Minha Garagem · Parceiro':'Minha Garagem');
  setText('aspaGarageName',d.profile?.display_name?'Olá, '+d.profile.display_name+'!':'Seu espaço de cuidados e benefícios.');
  $('aspaNextCard').hidden=partner&&!next;
  $('aspaProfileSetup').hidden=Boolean(d.profile?.username);$('aspaPartnerBalanceCard').hidden=!partner;
  setText('aspaPartnerBalance',partner?$('clubPartnerAvailable').textContent:'');
  setText('aspaNextTitle',next?date(next.day)+' · '+slotLabel(next.slot):'Nenhum horário próximo');
  setText('aspaNextDetails',next?[next.service,next.vehicle,next.plate].filter(Boolean).join(' · '):'Agende o próximo cuidado com seu veículo ou acompanhe suas reservas no histórico.');
  $('aspaNextAction').href=next?'#aspaHistory':'#aspaBookingPanel';$('aspaNextAction').textContent=next?'Consultar meus agendamentos':'Agendar horário';
  const list=$('aspaVehiclesList');list.replaceChildren();
  for(const v of vehicles.values()){const article=document.createElement('article'),name=document.createElement('strong'),plate=document.createElement('span');name.textContent=v.label;plate.textContent=v.plate?'Placa '+v.plate:'Placa não informada';article.append(name,plate);list.append(article)}
  $('aspaNoVehicles').hidden=vehicles.size>0;$('aspaVehicles').hidden=partner&&vehicles.size===0;
  $('aspaPartnerAction').hidden=!partner;$('aspaCustomerAction').hidden=partner;$('aspaMarketingAction').hidden=!partner;
  window.AutoSpaNavigation?.render(d);
 }
 function reset(){
  document.body.classList.remove('aspa-account-active');if(!$('aspaGarage'))return;
  window.AutoSpaNavigation?.reset();
  $('aspaGarage').hidden=true;$('aspaAppNav').hidden=true;$('aspaProfileSetup').hidden=true;$('aspaPartnerBalanceCard').hidden=true;$('aspaVehiclesList').replaceChildren();
  for(const id of ['aspaGarageName','aspaNextTitle','aspaNextDetails','aspaPartnerBalance'])setText(id,'');
 }
 window.AutoSpaGarage=Object.freeze({render,reset});
})();

