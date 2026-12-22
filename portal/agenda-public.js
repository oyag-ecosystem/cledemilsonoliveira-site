'use strict';
(()=>{
const cfg=window.SITE_CONFIG||{},endpoint=cfg.supabaseUrl+'/functions/v1/auto-spa-agenda',key=cfg.supabasePublishableKey;
const $=id=>document.getElementById(id),i18n=new Intl.NumberFormat('pt-BR',{style:'currency',currency:'BRL'}),money=n=>i18n.format(n/100);
const bookingSlotMinute=s=>s>=0&&s<=3?420+Number(s)*150:Number(s)*10;const bookingSlotClock=m=>String(Math.floor(m/60)).padStart(2,'0')+':'+String(m%60).padStart(2,'0');const bookingSlotLabel=s=>bookingSlotClock(bookingSlotMinute(s))+' – '+bookingSlotClock(bookingSlotMinute(s)+150);
const fmt=d=>d.split('-').reverse().join('/');
function datePlus(day,n){const d=new Date(day+'T12:00:00Z');d.setUTCDate(d.getUTCDate()+n);return d.toISOString().slice(0,10)}
function el(t,v,c){const n=document.createElement(t);if(v!==undefined)n.textContent=v;if(c)n.className=c;return n}
async function call(action,data={},clubToken=null){
 const r=await fetch(endpoint,{method:'POST',headers:{apikey:key,'Content-Type':'application/json',...(clubToken?{Authorization:'Bearer '+clubToken}:{})},body:JSON.stringify({action,...data}),cache:'no-store'});
 const b=await r.json().catch(()=>({}));if(r.status===401&&clubToken){window.AutoSpaClub.clear();setupClubBanner()}if(!r.ok)throw Error(b.error||'Não foi possível consultar a agenda.');return b;
}
let services=[],today='',selected=[],attempt=null,attemptSig='',busy=false,featuredService=null;
const catalog=new Map(),cardNodes=new Map();
let offerMeta=null,offerQuoteId=null,offerDeadline=0,offerAvailable=false,offerLoaded=false,offerLoading=false,offerTimer=null;
const form=$('publicBooking'),service=$('bookingService'),dates=$('bookingDates'),error=$('bookingError'),params=new URLSearchParams(location.search);
const refCode=params.has('ref')?params.get('ref'):null;
let validRef=!!refCode&&(/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(refCode)||/^[a-z][a-z0-9._-]{1,28}[a-z0-9]$/i.test(refCode));
const svc=()=>services.find(s=>s.id===service.value);
let referralName=null;
const titleIs=(s,title,visits)=>Number(s?.visits)===visits&&String(s?.title||'').trim().toLowerCase()===title;
const monthlyOffer=()=>services.find(s=>titleIs(s,'pacote mensal',4));
const fortnightOffer=()=>services.find(s=>titleIs(s,'pacote quinzenal',2));
const standaloneCleaning=()=>services.find(s=>titleIs(s,'limpeza automotiva completa',1));
const monthlySaving=s=>{const regular=standaloneCleaning();return titleIs(s,'pacote mensal',4)&&regular?Math.max(0,Number(regular.price_cents)*4-Number(s.price_cents)):0};
function renderSalesHero(s){
 featuredService=s;const monthly=titleIs(s,'pacote mensal',4),fortnight=titleIs(s,'pacote quinzenal',2),price=Number(s.price_cents),head=$('salesHeadline');
 const headline=monthly?['Seu carro bem cuidado ','o mês inteiro.']:fortnight?['Seu carro limpo, ','no seu ritmo.']:['O cuidado que ','seu veículo merece.'];
 head.replaceChildren(document.createTextNode(headline[0]),el('em',headline[1]));
 $('salesLead').textContent=monthly?'Quatro limpezas completas: brilho por fora, limpeza por dentro e cuidado profissional com cada detalhe. Escolha quatro datas disponíveis e aproveite a economia.':fortnight?'Duas limpezas automotivas em datas à sua escolha. Mantenha seu veículo cuidado com horários reservados de uma só vez.':'Reserve '+s.title.toLowerCase()+' e receba um atendimento individual, com atenção aos detalhes do seu veículo.';
 $('salesOfferLabel').textContent=s.title+' · '+(s.visits>1?s.visits+' atendimentos':'1 atendimento');
 $('salesOfferPrice').textContent=money(price);$('salesOfferPeriod').textContent=monthly?' / pacote mensal':' / serviço'+(fortnight?' (2 atendimentos)':'');
 if(fortnight)$('salesOfferPeriod').textContent=' / pacote quinzenal';
 $('salesOfferUnit').textContent=s.visits>1?money(price/s.visits)+' por atendimento · pagamento único':'Pagamento antecipado para reserva online';
 $('salesHeroPrice').hidden=false;
 const saving=monthlySaving(s);$('salesSavings').hidden=!saving;if(saving){$('salesRegularPrice').textContent=money(Number(standaloneCleaning().price_cents)*4);$('salesSavingsAmount').textContent='Economize '+money(saving)}
 $('salesPrimary').innerHTML='';$('salesPrimary').append(document.createTextNode(window.AutoSpaServiceCTA?.label(s.title)|| (monthly?'Contratar pacote mensal':fortnight?'Contratar pacote quinzenal':'Agendar serviço')),el('span','→'));$('salesPrimary').lastChild.setAttribute('aria-hidden','true');$('salesPrimary').href='#reservar-horario';
 const monthlyPlan=monthlyOffer();$('bookingLoyaltyPromo').hidden=!monthlyPlan;
 $('monthlyUpgrade').hidden=!monthlyPlan||monthly;
 $('monthlyUpgradePrice').textContent=monthlyPlan?'4 limpezas · '+money(Number(monthlyPlan.price_cents))+' · pagamento único':'';
 const polish=services.find(x=>titleIs(x,'polimento e cristalização',1));$('salesVoucherValue').hidden=!polish;if(polish)$('salesVoucherPrice').textContent=money(Number(polish.price_cents));
 $('salesCheckoutHeading').hidden=false;$('salesFaq').hidden=false;
}
for(const cta of document.querySelectorAll('[data-sales-cta]'))cta.addEventListener('click',e=>{
 e.preventDefault();const reduced=window.matchMedia?.('(prefers-reduced-motion: reduce)').matches;const behavior=reduced?'auto':'smooth';
 if(form.hidden){const target=$('agendaReturn').hidden?$('agendaUnavailable'):$('agendaReturn');target.scrollIntoView({behavior,block:'center'});return}
 if(busy)return;
 if(attempt){$('checkReservation').scrollIntoView({behavior,block:'center'});showError('Consulte sua reserva em andamento antes de mudar de pacote.');return}
 if(cta.dataset.salesCta==='monthly'){
  const plan=monthlyOffer();if(!plan)return;
  if(service.value!==plan.id){service.value=plan.id;service.dispatchEvent(new Event('change'))}
 }
 if(cta.dataset.salesCta==='featured'&&featuredService&&service.value!==featuredService.id){service.value=featuredService.id;service.dispatchEvent(new Event('change'))}
 const target=cta.dataset.salesCta==='featured'?$('reservar-horario'):$('escolher-servico');target.scrollIntoView({behavior,block:'start'});
});

function syncGuestEmail(){const guest=Number(svc()?.visits)>1&&!window.AutoSpaClub?.get();$('bookingEmailField').hidden=!guest;$('bookingEmail').required=guest;$('bookingEmail').disabled=!guest;}
function setupClubBanner(){const link=$('clubBookingLogin'),message=$('clubBookingMessage');if(params.has('retorno')){$('clubBookingBanner').hidden=true;return}const logged=!!window.AutoSpaClub?.get();$('salesReferral').hidden=!(refCode&&validRef);$('salesReferralName').textContent=referralName?'Indicado por '+referralName:'Indicação recebida';const clean=new URL(location.href);clean.searchParams.delete('ref');$('clubBookingRemove').href=clean.pathname+clean.search;link.href='/auto-spa/club/?return=booking'+(validRef?'&ref='+encodeURIComponent(refCode):'');link.textContent=logged?'Minha conta Club':'Já tem conta? Entrar';$('clubBookingRemove').hidden=!refCode;if(refCode){message.textContent=validRef?(referralName?'Indicado por '+referralName+'. ':'Indicação recebida. ')+(logged?'Seu pacote ficará vinculado à conta.':'Contrate seu pacote sem precisar criar conta agora. A indicação será validada após o pagamento e a confirmação da conta.'):'Link de indicação indisponível. Você pode continuar sem indicação.'}else message.textContent=logged?'Conta Club conectada. Seus novos agendamentos serão vinculados automaticamente.':'Contrate seu serviço sem criar conta. Para os pacotes, você poderá acessar sua conta depois.';syncGuestEmail()}

setupClubBanner();
window.AutoSpaClub?.restore().then(setupClubBanner).catch(()=>{});
if(validRef&&!params.has('retorno'))window.AutoSpaClub.api('club_referral_lookup',{code:refCode},false).then(r=>{if(r.valid){referralName=r.name}else validRef=false;setupClubBanner()}).catch(()=>{});
function storageGet(){try{return JSON.parse(sessionStorage.getItem('aspa-booking')||'null')}catch{return null}}
function storageSet(v){try{sessionStorage.setItem('aspa-booking',JSON.stringify(v))}catch{}}
function storageClear(){try{sessionStorage.removeItem('aspa-booking')}catch{}}
function safeLink(v){try{const u=new URL(v);if(u.protocol==='https:'&&(u.hostname.endsWith('.infinitepay.io')||u.hostname==='checkout.infinitepay.com.br')&&!u.username&&!u.password)return u.href}catch{}return null}
// Service media and descriptions come from the same published catalogue managed in the Central.
function syncServiceCards(){
 const s=svc();const isPackage=Number(s?.visits)>1;syncGuestEmail();$('bookingPlateField').hidden=false;$('bookingPlate').required=true;$('bookingPlate').disabled=false;
 for(const [id,x] of cardNodes){const selected=id===service.value;x.input.checked=selected;x.label.classList.toggle('is-selected',selected)}
 const detail=s?catalog.get(s.id):null,box=$('bookingIncludes'),copy=$('bookingServiceDetails');
 box.hidden=!detail?.description;copy.textContent=detail?.description||'';box.open=false;
}
function renderServiceCards(){
 const list=$('bookingServiceCards');list.replaceChildren();cardNodes.clear();
 for(const s of services){
  const label=el('label',undefined,'booking-service-option'),input=el('input');input.type='radio';input.name='booking_service_choice';input.value=s.id;
  const content=el('span',undefined,'booking-service-copy'),monthly=titleIs(s,'pacote mensal',4),fortnight=titleIs(s,'pacote quinzenal',2),saving=monthlySaving(s);
  if(monthly){label.classList.add('sales-featured-plan');content.append(el('span','Fidelidade Premium','sales-plan-tag'))}
  content.append(el('strong',s.title,'booking-service-title'),el('span',money(s.price_cents),'booking-service-price'),el('small',monthly?'4 limpezas · datas livres':fortnight?'2 limpezas · datas livres':s.visits>1?s.visits+' atendimentos':'1 atendimento','booking-service-visits'));
  if(saving)content.append(el('small','Economize '+money(saving)+' no pacote','sales-plan-saving'));
  else if(s.visits>1)content.append(el('small',money(Number(s.price_cents)/Number(s.visits))+' por atendimento','sales-plan-unit'));
  const media=el('span',undefined,'booking-service-image');media.hidden=true;
  const mark=el('span',undefined,'booking-service-mark');mark.setAttribute('aria-hidden','true');
  label.append(input,media,content,mark);list.append(label);cardNodes.set(s.id,{label,input,media});
  input.addEventListener('change',()=>{if(input.checked&&service.value!==s.id){service.value=s.id;service.dispatchEvent(new Event('change'))}});
 }
 list.hidden=false;$('bookingNativeService').hidden=true;syncServiceCards();
}
async function loadCatalogue(){
 try {
  const base=cfg.supabaseUrl, r=await fetch(base+'/rest/v1/co_portal_prices?select=id,description,image_path&area=eq.auto_spa&published=eq.true',{headers:{apikey:key},cache:'no-store'});
  if(!r.ok)return;
  for(const row of await r.json()){
   if(!cardNodes.has(row.id))continue;catalog.set(row.id,row);
   if(row.image_path&&typeof row.image_path==='string'){
    const {media}=cardNodes.get(row.id);
    const path=row.image_path.split('/').map(encodeURIComponent).join('/');
    (async()=>{try{
      const resp=await fetch(base+'/storage/v1/object/sign/co-portal-services/'+path,{method:'POST',headers:{apikey:key,'Content-Type':'application/json'},body:JSON.stringify({expiresIn:300})});
      if(!resp.ok)return;const d=await resp.json(),v=d.signedURL||d.signedUrl;if(typeof v!=='string')return;
      const u=new URL(v.startsWith('https://')||v.startsWith('/storage/v1/')?v:'/storage/v1'+(v.startsWith('/')?'':'/')+v,base);
      if(u.origin!==new URL(base).origin||u.protocol!=='https:')return;
      const img=el('img');img.alt='';img.decoding='async';img.width=1080;img.height=1080;img.addEventListener('load',()=>{media.hidden=false},{once:true});img.addEventListener('error',()=>{media.hidden=true},{once:true});media.append(img);img.src=u.href;
      if(titleIs(services.find(s=>s.id===row.id),'polimento e cristalização',1)){const picture=$('salesLoyaltyImage'),wrap=$('salesLoyaltyVisual');picture.onload=()=>{wrap.hidden=false};picture.onerror=()=>{wrap.hidden=true};picture.src=u.href;}
    }catch{}})();
   }
  }
  syncServiceCards();
 }catch{}
}
function quoteSession(){
 try{const previous=sessionStorage.getItem('aspa-headlight-offer');if(previous&&/^[0-9a-f-]{36}$/i.test(previous))return previous;const id=crypto.randomUUID();sessionStorage.setItem('aspa-headlight-offer',id);return id}catch{return crypto.randomUUID()}
}
function eligibleOffer(){return !!offerMeta&&svc()?.id===offerMeta.service_id&&svc()?.visits===1}
function selectedAddOn(){return eligibleOffer()&&offerAvailable&&$('headlightCheck').checked}
function addonAmount(){return selectedAddOn()?Number(offerMeta.price_cents):0}
function updateOfferClock(){
 if(!offerLoaded)return;
 const left=Math.max(0,Math.ceil((offerDeadline-performance.now())/1000)),clock=$('headlightCountdown'),check=$('headlightCheck');
 clock.textContent=String(Math.floor(left/60)).padStart(2,'0')+':'+String(left%60).padStart(2,'0');
 if(!left&&!busy){
  const had=check.checked;offerAvailable=false;check.checked=false;check.disabled=true;$('headlightOffer').classList.add('headlight-expired');
  $('headlightOfferNote').textContent=had?'O prazo terminou e o adicional foi removido do total.':'Oferta encerrada nesta reserva. Continue com a limpeza avulsa.';
  if(had)updateSummary();clearInterval(offerTimer);offerTimer=null;
 }
}
async function syncOffer(){
 const box=$('headlightOffer'),check=$('headlightCheck');
 if(!eligibleOffer()){box.hidden=true;check.checked=false;updateSummary();return}
 if(!offerLoaded&&!offerLoading){
  offerLoading=true;offerQuoteId=offerQuoteId||quoteSession();const start=performance.now();
  try{
   const q=await call('bump_offer',{quote_id:offerQuoteId,service_id:offerMeta.service_id});
   offerDeadline=performance.now()+Math.max(0,Date.parse(q.expires_at)-Date.parse(q.server_now)-(performance.now()-start));
   offerLoaded=true;offerAvailable=Boolean(q.available)&&offerDeadline>performance.now();
   $('headlightNormal').textContent=money(offerMeta.normal_cents);$('headlightPrice').textContent=money(offerMeta.price_cents);
   $('headlightSaving').textContent='Economize '+money(offerMeta.normal_cents-offerMeta.price_cents);
   if(!offerAvailable)offerDeadline=performance.now();
   check.disabled=!offerAvailable;updateOfferClock();
   if(offerAvailable&&!offerTimer)offerTimer=setInterval(updateOfferClock,1000);
  }catch{box.hidden=true;offerLoading=false;return}
  offerLoading=false;
 }
 if(offerLoaded){box.hidden=!eligibleOffer();check.disabled=!offerAvailable;updateOfferClock()}
}
$('headlightCheck').addEventListener('change',()=>{updateOfferClock();updateSummary()});
function updateSummary(){
 const s=svc();$('summaryService').textContent=s?.title||'Selecione um serviço';$('summaryPrice').textContent=s?money(Number(s.price_cents)+addonAmount()):'—';const line=$('summaryAddon');line.hidden=!selectedAddOn();line.textContent=selectedAddOn()?'Polimento de faróis + '+money(addonAmount()):'';
 const chosen=selected.filter(v=>v.day&&Number.isInteger(v.slot));$('summaryDates').replaceChildren(...(chosen.length?chosen.map(v=>el('p',fmt(v.day)+' · '+bookingSlotLabel(v.slot),'agenda-summary-date')):[el('p','Selecione a data e o horário.','booking-summary-placeholder')]));
}
function showError(m){error.textContent=m||''}
function drawDates(){
 const s=svc();if(!s)return;selected=Array.from({length:s.visits},()=>({day:'',slot:null}));
 dates.replaceChildren();$('bookingServiceInfo').textContent=s.visits>1?'Escolha '+s.visits+' datas diferentes, conforme a disponibilidade, em um intervalo de até 30 dias. Pagamento único de '+money(Number(s.price_cents))+'.':'Atendimento individual com duração reservada de 2h30.';
 for(let n=0;n<s.visits;n++){
  const card=el('div',undefined,'booking-day');
  const title=el('strong',s.visits>1?'Atendimento '+(n+1):'Data e horário');
  const input=el('input');input.type='date';input.min=today;input.max=datePlus(today,60);input.required=true;input.setAttribute('aria-label',s.visits>1?'Data do atendimento '+(n+1):'Data do atendimento');
  const slots=el('div',undefined,'slot-picker');slots.append(el('p','Escolha uma data para consultar horários.','agenda-help'));
  card.append(title,input,slots);dates.append(card);
  input.addEventListener('change',async()=>{
   const day=input.value;selected[n]={day,slot:null};updateSummary();slots.replaceChildren(el('p','Consultando horários...','agenda-help'));if(!day)return;
   const chosenDays=selected.map(x=>x.day).filter(Boolean).sort();if(chosenDays.length>1&&Date.parse(chosenDays.at(-1)+'T00:00:00Z')-Date.parse(chosenDays[0]+'T00:00:00Z')>30*86400000){slots.replaceChildren(el('p','Escolha as datas em um intervalo de até 30 dias.','form-error'));return}
   try{const result=await call('slots',{day});if(input.value!==day||!card.isConnected)return;
    const available=result.filter(v=>v.free);slots.replaceChildren();if(!available.length){slots.append(el('p','Nenhum horário disponível nesta data. Escolha outro dia.','agenda-help'));return}
    const label=el('label','Escolha o horário de início','form-field booking-flex-time'),choose=el('select');choose.required=true;choose.setAttribute('aria-label','Horário do atendimento '+(n+1));choose.append(new Option('Selecione um horário',''));for(const v of available)choose.append(new Option(bookingSlotLabel(v.slot),String(v.slot)));
    label.append(choose);slots.append(label,el('p','Duração de 2h30 · '+available.length+' opções de início disponíveis.','agenda-help'));
    choose.addEventListener('change',()=>{selected[n]={day,slot:null};if(choose.value!==''&&selected.some((x,i)=>i!==n&&x.day===day)){showError('Escolha dias diferentes para os atendimentos do pacote.');choose.value='';updateSummary();return}if(choose.value!=='')selected[n]={day,slot:Number(choose.value)};showError('');updateSummary()});
   }catch(e){if(input.value===day)slots.replaceChildren(el('p',e.message,'form-error'))}
  })
 }
 updateSummary();
}
async function check(){
 const a=attempt||storageGet();if(!a){showError('Nenhuma reserva em andamento.');return}
 try{const r=await call('status',a);if(r.state==='hold'){
  const link=safeLink(r.checkout_url);if(link&&new Date(r.expires)>new Date()){$('resumeCheckout').href=link;$('resumeCheckout').hidden=false;showError('Sua reserva está aguardando o pagamento.');}else showError('A cobrança ainda está sendo preparada ou o prazo expirou. Confira novamente em instantes.');
 }else if(r.state==='active'&&r.payment_state==='paid'){showResult('Horário confirmado!','Seu pagamento foi aprovado e a reserva está confirmada.',a.club_activation);storageClear()}
 else if(r.state==='review'){showResult('Pagamento recebido','O pagamento foi identificado, mas o horário precisa ser conferido. Fale com o atendimento.',a.club_activation);storageClear()}
 else{showError('Esta reserva não está mais ativa. Se pagou, fale com o atendimento.');storageClear();attempt=null;attemptSig='';$('resumeCheckout').hidden=true;$('checkReservation').hidden=true;}
 }catch(e){if(e.message==='Reserva não encontrada'){storageClear();attempt=null;attemptSig='';$('resumeCheckout').hidden=true;$('checkReservation').hidden=true;showError('Nenhuma cobrança foi registrada. Você pode corrigir os dados e tentar novamente.')}else showError(e.message)}
}
function showResult(title,message,activate=false){$('salesTop').hidden=true;$('salesFaq').hidden=true;$('salesCheckoutHeading').hidden=true;$('clubBookingBanner').hidden=true;document.querySelector('.sales-header-link').hidden=true;$('bookingActivation').hidden=!activate;form.hidden=true;$('agendaUnavailable').hidden=true;$('agendaReturn').hidden=false;$('returnTitle').textContent=title;$('returnMessage').textContent=message}
async function verifyReturn(){
 const a=storageGet(),id=params.get('order_nsu'),tx=params.get('transaction_nsu'),slug=params.get('slug');
 if(!a||a.id!==id||!tx||!slug){showResult('Confira sua reserva','Se você concluiu o pagamento, nosso sistema receberá a confirmação da InfinitePay. Caso tenha dúvidas, fale com o atendimento.',true);return}
 showResult('Verificando pagamento','Aguarde a validação da InfinitePay.');$('retryVerify').hidden=true;
 try{const result=await call('verify',{...a,transaction:tx,slug});if(result.paid&&result.state==='active'){showResult('Reserva confirmada!','Seu pagamento foi aprovado e os horários estão reservados. Guarde o comprovante da InfinitePay.',a.club_activation);storageClear();history.replaceState({},'',location.pathname+'?retorno=1');}
 else if(result.paid){showResult('Pagamento recebido','O horário precisa de revisão. Fale com o atendimento para combinar a próxima etapa.',a.club_activation);storageClear()}
 else{showResult('Pagamento em verificação','Ainda não recebemos a aprovação. O sistema reconsulta os dados recebidos automaticamente. Confira novamente em alguns instantes.');$('retryVerify').hidden=false}
 }catch(e){showResult('Não foi possível verificar agora','A confirmação poderá chegar automaticamente. Confira novamente ou fale com o atendimento.');$('retryVerify').hidden=false}
}
$('retryVerify').addEventListener('click',verifyReturn);
$('checkReservation').addEventListener('click',check);
service.addEventListener('change',()=>{showError('');const chosen=svc();if(chosen)renderSalesHero(chosen);syncServiceCards();drawDates();syncOffer()});
form.addEventListener('submit',async e=>{
 e.preventDefault();if(busy)return;const s=svc();if(!s)return;
 if(refCode&&!validRef){showError('Link de indicação indisponível. Continue sem indicação.');return}
 let clubToken;try{clubToken=await window.AutoSpaClub?.restore()}catch(e){showError('Não foi possível confirmar sua sessão. Tente novamente.');return}if(busy)return;
 if(svc()?.id!==s.id){showError('Você mudou o serviço. Confira o novo pedido e os horários antes de continuar.');return}
 syncGuestEmail();if(s.visits>1&&!clubToken&&!$('bookingEmail').checkValidity()){$('bookingEmail').reportValidity();return}
 if(selected.length!==s.visits||selected.some(x=>!x.day||!Number.isInteger(x.slot))){showError('Selecione todos os dias e horários.');return}
 if(new Set(selected.map(x=>x.day)).size!==s.visits){showError('Escolha dias diferentes para o pacote.');return}
 const days=selected.map(x=>x.day).sort(),stamp=x=>Date.parse(x+'T00:00:00Z');if(stamp(days[days.length-1])-stamp(days[0])>30*86400000){showError('Os atendimentos do pacote devem ocorrer em um intervalo de até 30 dias.');return}
 if($('headlightCheck').checked&&(!offerAvailable||offerDeadline<=performance.now())){updateOfferClock();showError('O prazo da oferta de faróis terminou. Confira o novo total antes de continuar.');return}
 const useAddon=selectedAddOn();const f=new FormData(form),data={guest_email:s.visits>1&&!clubToken?String(f.get('guest_email')||'').trim().toLowerCase():null,service_id:s.id,expected_cents:Number(s.price_cents)+addonAmount(),headlight_addon:useAddon,referral_code:validRef&&s.visits>1?refCode:null,quote_id:useAddon?offerQuoteId:null,slots:selected,customer_name:String(f.get('customer_name')).trim(),phone:String(f.get('phone')),vehicle:String(f.get('vehicle')).trim(),plate:String(f.get('plate')||'').trim().toUpperCase()};
 const sig=JSON.stringify(data);
 if(attempt&&attemptSig!==sig){showError('Já existe uma tentativa de reserva. Consulte seu status antes de criar outra.');return}
 if(!attempt)attempt={id:crypto.randomUUID(),token:crypto.randomUUID(),club_activation:s.visits>1&&!clubToken};attemptSig=sig;
 storageSet(attempt);busy=true;$('bookingPay').disabled=true;showError('Reservando horário e preparando pagamento...');
 try{const p=await call('reserve',{...attempt,...data},clubToken);const link=safeLink(p.url);if(!link)throw Error('Checkout indisponível.');location.assign(link);}
 catch(err){showError(err.message+' Se uma reserva foi iniciada, consulte o status antes de tentar novamente.');$('checkReservation').hidden=false;$('bookingPay').disabled=false;busy=false;}
});
async function init(){
 if(params.has('retorno')){await verifyReturn();return}
 try{
  const c=await call('config');today=c.today;services=c.services.filter(s=>s.online);offerMeta=c.headlight_offer||null;
  if(!c.enabled||!services.length){$('agendaUnavailable').querySelector('h2').textContent='Agendamento online temporariamente indisponível';$('agendaUnavailable').querySelector('p').textContent='Você pode consultar horários diretamente pelo WhatsApp.';return}
  service.replaceChildren(...services.map(s=>{const o=el('option',s.title+' · '+money(s.price_cents));o.value=s.id;return o}));
  const pre=params.get('servico'),plan=String(params.get('plano')||'').toLowerCase(),preferred=services.find(s=>s.id===pre)||(plan==='quinzenal'?fortnightOffer():plan==='mensal'?monthlyOffer():null)||monthlyOffer()||services[0];service.value=preferred.id;
  $('agendaUnavailable').hidden=true;form.hidden=false;renderSalesHero(preferred);renderServiceCards();drawDates();loadCatalogue();syncOffer();
  if(storageGet()){attempt=storageGet();$('checkReservation').hidden=false;showError('Você tem uma tentativa anterior. Consulte a reserva antes de continuar.');}
 }catch(e){$('agendaUnavailable').querySelector('h2').textContent='Não foi possível consultar a agenda';$('agendaUnavailable').querySelector('p').textContent='Fale pelo WhatsApp para consultar os horários disponíveis.'}
}
init();
})();

