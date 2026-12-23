'use strict';
// Navigation only: the Club remains the source of account, rewards and booking data.
(()=>{
 const $=id=>document.getElementById(id);
 const routes={
  '':{view:'home',title:'aspaGarageTitle'},
  main:{view:'home',title:'aspaGarageTitle'},
  aspaGarage:{view:'home',title:'aspaGarageTitle'},
  aspaAgenda:{view:'agenda',title:'aspaAgendaTitle'},
  aspaHistory:{view:'agenda',title:'aspaAgendaTitle',target:'aspaHistory'},
  aspaBookingPanel:{view:'agenda',title:'aspaAgendaTitle',target:'aspaBookingPanel'},
  clubReminderPanel:{view:'agenda',title:'aspaAgendaTitle',target:'clubReminderPanel'},
  aspaVehicles:{view:'agenda',title:'aspaAgendaTitle',target:'aspaVehicles'},
  aspaBenefits:{view:'benefits',title:'aspaBenefitsTitle'},
  aspaBonus:{view:'benefits',title:'aspaBenefitsTitle',target:'aspaBonus',customer:true},
  aspaLoyalty:{view:'benefits',title:'aspaBenefitsTitle',target:'aspaLoyalty'},
  aspaReferrals:{view:'club',sub:'referrals',title:'aspaClubViewTitle'},
  clubPartnerPanel:{view:'club',sub:'commission',title:'aspaClubViewTitle',partner:true},
  clubMarketing:{view:'club',sub:'marketing',title:'aspaClubViewTitle'},
  clubRulesTitle:{view:'club',sub:'rules',title:'aspaClubViewTitle'},
  aspaProfile:{view:'profile',title:'aspaProfileViewTitle'},
  aspaProfileView:{view:'profile',title:'aspaProfileViewTitle'},
  financialScale:{view:'profile',title:'aspaProfileViewTitle',target:'financialScale'}
 };
 const safeRoute=key=>Object.prototype.hasOwnProperty.call(routes,key);
 function hash(){try{return decodeURIComponent(location.hash.slice(1))}catch{return ''}}
 let authenticated=false,partner=false,lastHash=null;
 const all=selector=>document.querySelectorAll(selector);
 function guestRules(){
  const box=$('aspaRulesDisclosure');if(!box)return;
  box.hidden=false;if(hash()==='clubRulesTitle'){box.open=true;requestAnimationFrame(()=>$('clubRulesTitle')?.scrollIntoView({block:'start'}))}
 }
 function apply(move=false){
  if(!authenticated){guestRules();return}
  const key=hash();let route=safeRoute(key)?routes[key]:routes[''];
  if(route.partner&&!partner)route=routes.aspaReferrals;
  if(route.customer&&partner)route=routes.aspaBenefits;
  for(const el of all('[data-aspa-view]'))el.hidden=el.dataset.aspaView!==route.view;
  for(const el of all('[data-aspa-club-pane]'))el.hidden=route.view!=='club'||el.dataset.aspaClubPane!==route.sub;
  for(const el of all('[data-aspa-main-route]')){
   if(el.dataset.aspaMainRoute===route.view)el.setAttribute('aria-current','page');else el.removeAttribute('aria-current');
  }
  for(const el of all('[data-aspa-sub-route]')){
   if(route.view==='club'&&el.dataset.aspaSubRoute===route.sub)el.setAttribute('aria-current','page');else el.removeAttribute('aria-current');
  }
  const rules=$('aspaRulesDisclosure');if(rules){
   const show=route.view==='club'&&route.sub==='rules';rules.hidden=!show;if(show)rules.open=true;
  }
  lastHash=key;
  if(move){
   const node=$(route.target||route.title);
   if(route.target==='financialScale')node?.closest('details')?.setAttribute('open','');
   // Only scroll to a visible target. A hidden bonus/vehicle/reminder falls back to the screen title.
   if(route.target&&node&&!node.hidden&&node.getClientRects().length){node.scrollIntoView({block:'start'});return}
   window.scrollTo({top:0,behavior:'instant'});$(route.title)?.focus({preventScroll:true});
  }
 }
 function render(d){
  const first=!authenticated;authenticated=true;partner=d.mode==='partner';
  $('aspaGuestExtras').hidden=true;$('aspaCommissionTab').hidden=!partner;
  for(const node of all('[data-aspa-customer-only]'))node.hidden=partner;
  apply(first&&!!hash()&&hash()!=='aspaGarage');
 }
 function reset(){
  const was=authenticated;authenticated=false;partner=false;lastHash=null;
  $('aspaGuestExtras').hidden=false;
  if(was&&safeRoute(hash())&&hash()!=='clubRulesTitle'){
   history.replaceState(null,'',location.pathname+location.search);
   window.scrollTo({top:0,behavior:'instant'});
  }
  guestRules();
 }
 function onHash(){if(hash()===lastHash&&authenticated)return;apply(true)}
 document.addEventListener('click',event=>{
  if(!authenticated||event.defaultPrevented||event.metaKey||event.ctrlKey||event.altKey||event.shiftKey||(event.button!==undefined&&event.button!==0))return;
  const anchor=event.target.closest?.('a[href^="#"]');if(!anchor)return;
  const key=anchor.getAttribute('href').slice(1);if(!safeRoute(key))return;
  event.preventDefault();
  if(hash()!==key)history.pushState(null,'','#'+key);
  apply(true);
 });
 window.addEventListener('hashchange',onHash);
 window.addEventListener('popstate',onHash);
 if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',()=>{if(!authenticated)guestRules()},{once:true});else guestRules();
 window.AutoSpaNavigation=Object.freeze({render,reset});
})();
