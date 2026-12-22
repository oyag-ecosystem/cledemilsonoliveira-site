'use strict';
(()=>{
const cfg=window.SITE_CONFIG||{},endpoint=cfg.supabaseUrl+'/functions/v1/auto-spa-agenda',key=cfg.supabasePublishableKey;
const $=id=>document.getElementById(id),i18n=new Intl.NumberFormat('pt-BR',{style:'currency',currency:'BRL'}),money=n=>i18n.format(n/100);
const times=['07:00 – 09:30','09:30 – 12:00','12:00 – 14:30','14:30 – 17:00'];
const fmt=d=>d.split('-').reverse().join('/');
function datePlus(day,n){const d=new Date(day+'T12:00:00Z');d.setUTCDate(d.getUTCDate()+n);return d.toISOString().slice(0,10)}
function el(t,v,c){const n=document.createElement(t);if(v!==undefined)n.textContent=v;if(c)n.className=c;return n}
async function call(action,data={},clubToken=null){
 const r=await fetch(endpoint,{method:'POST',headers:{apikey:key,'Content-Type':'application/json',...(clubToken?{Authorization:'Bearer '+clubToken}:{})},body:JSON.stringify({action,...data}),cache:'no-store'});
 const b=await r.json().catch(()=>({}));if(r.status===401&&clubToken){window.AutoSpaClub.clear();setupClubBanner()}if(!r.ok)throw Error(b.error||'Não foi possível consultar a agenda.');return b;
}
let services=[],today='',selected=[],attempt=null,attemptSig='',busy=false;
const catalog=new Map(),cardNodes=new Map();
let offerMeta=null,offerQuoteId=null,offerDeadline=0,offerAvailable=false,offerLoaded=false,offerLoading=false,offerTimer=null;
const form=$('publicBooking'),service=$('bookingService'),dates=$('bookingDates'),error=$('bookingError'),params=new URLSearchParams(location.search);
const refCode=params.has('ref')?params.get('ref'):null;
let validRef=!!refCode&&(/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(refCode)||/^[a-z][a-z0-9._-]{1,28}[a-z0-9]$/i.test(refCode));
const svc=()=>services.find(s=>s.id===service.value);
let referralName=null;
function syncGuestEmail(){const guest=Number(svc()?.visits)>1&&!window.AutoSpaClub?.get();$('bookingEmailField').hidden=!guest;$('bookingEmail').required=guest;$('bookingEmail').disabled=!guest;}
function setupClubBanner(){const link=$('clubBookingLogin'),message=$('clubBookingMessage');if(params.has('retorno')){$('clubBookingBanner').hidden=true;return}const logged=!!window.AutoSpaClub?.get();link.href='/auto-spa/club/?return=booking'+(validRef?'&ref='+encodeURIComponent(refCode):'');link.textContent=logged?'Minha conta Club':'Já tem conta? Entrar';$('clubBookingRemove').hidden=!refCode;if(refCode){message.textContent=validRef?(referralName?'Indicado por '+referralName+'. ':'Indicação recebida. ')+(logged?'Seu pacote ficará vinculado à conta.':'Contrate seu pacote sem precisar criar conta agora. A indicação será validada após o pagamento e a confirmação da conta.'):'Link de indicação indisponível. Você pode continuar sem indicação.'}else message.textContent=logged?'Conta Club conectada. Seus novos agendamentos serão vinculados automaticamente.':'Contrate seu serviço sem criar conta. Para os pacotes, você poderá acessar sua conta depois.';syncGuestEmail()}

setupClubBanner();
window.AutoSpaClub?.restore().then(setupClubBanner).catch(()=>{});
if(validRef&&!params.has('retorno'))window.AutoSpaClub.api('club_referral_lookup',{code:refCode},false).then(r=>{if(r.valid){referralName=r.name}else validRef=false;setupClubBanner()}).catch(()=>{});
function storageGet(){try{return JSON.parse(sessionStorage.getItem('aspa-booking')||'null')}catch{return null}}
function storageSet(v){try{sessionStorage.setItem('aspa-booking',JSON.stringify(v))}catch{}}
function storageClear(){try{sessionStorage.removeItem('aspa-booking')}catch{}}
function safeLink(v){try{const u=new URL(v);if(u.protocol==='https:'&&(u.hostname.endsWith('.infinitepay.io')||u.hostname==='checkout.infinitepay.com.br')&&!u.username&&!u.password)return u.href}catch{}return null}
// Service media and descriptions come from the same published catalogue managed in the Central.
function syncServiceCards(){
 const s=svc();const isPackage=Number(s?.visits)>1;syncGuestEmail();$('bookingLoyaltyPromo').hidden=!(Number(s?.visits)===4&&String(s?.title||'').toLowerCase().trim()==='pacote mensal');$('bookingPlateField').hidden=!isPackage;$('bookingPlate').required=isPackage;$('bookingPlate').disabled=!isPackage;
 for(const [id,x] of cardNodes){const selected=id===service.value;x.input.checked=selected;x.label.classList.toggle('is-selected',selected)}
 const detail=s?catalog.get(s.id):null,box=$('bookingIncludes'),copy=$('bookingServiceDetails');
 box.hidden=!detail?.description;copy.textContent=detail?.description||'';box.open=false;
}
function renderServiceCards(){
 const list=$('bookingServiceCards');list.replaceChildren();cardNodes.clear();
 for(const s of services){
  const label=el('label',undefined,'booking-service-option'),input=el('input');input.type='radio';input.name='booking_service_choice';input.value=s.id;
  const content=el('span',undefined,'booking-service-copy');content.append(el('strong',s.title,'booking-service-title'),el('span',money(s.price_cents),'booking-service-price'),el('small',s.visits>1?s.visits+' atendimentos':'1 atendimento','booking-service-visits'));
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
 const chosen=selected.filter(v=>v.day&&Number.isInteger(v.slot));$('summaryDates').replaceChildren(...(chosen.length?chosen.map(v=>el('p',fmt(v.day)+' · '+times[v.slot],'agenda-summary-date')):[el('p','Selecione a data e o horário.','booking-summary-placeholder')]));
}
function showError(m){error.textContent=m||''}
function drawDates(){
 const s=svc();if(!s)return;selected=Array.from({length:s.visits},()=>({day:'',slot:null}));
 dates.replaceChildren();$('bookingServiceInfo').textContent=s.visits===4?'Selecione uma data em cada uma de quatro semanas consecutivas, de segunda a domingo. Pagamento único.':s.visits===2?'Escolha duas datas com 15 dias de intervalo. Pagamento único de R$ 125.':'Atendimento individual com duração reservada de 2h30.';
 for(let n=0;n<s.visits;n++){
  const card=el('div',undefined,'booking-day');
  const title=el('strong',s.visits>1?'Atendimento '+(n+1):'Data e horário');
  const input=el('input');input.type='date';input.min=today;input.max=datePlus(today,60);input.required=true;input.setAttribute('aria-label',s.visits>1?'Data do atendimento '+(n+1):'Data do atendimento');
  const slots=el('div',undefined,'slot-picker');slots.append(el('p','Escolha uma data para consultar horários.','agenda-help'));
  card.append(title,input,slots);dates.append(card);
  input.addEventListener('change',async()=>{
   const day=input.value;selected[n]={day,slot:null};updateSummary();slots.replaceChildren(el('p','Consultando horários...','agenda-help'));if(!day)return;
   try{const result=await call('slots',{day});if(input.value!==day||!card.isConnected)return;
    slots.replaceChildren();for(const v of result){const b=el('button',times[v.slot],'slot-option');b.type='button';b.disabled=!v.free;b.setAttribute('aria-pressed','false');if(!v.free)b.append(el('small','Indisponível'));else b.append(el('small','Disponível'));
     b.addEventListener('click',()=>{if(selected.some((x,i)=>i!==n&&x.day===day)){showError('Escolha dias diferentes para os atendimentos do pacote.');return}slots.querySelectorAll('button').forEach(x=>x.setAttribute('aria-pressed','false'));b.setAttribute('aria-pressed','true');selected[n]={day,slot:v.slot};showError('');updateSummary()});slots.append(b)
    }}catch(e){if(input.value===day)slots.replaceChildren(el('p',e.message,'form-error'))}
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
function showResult(title,message,activate=false){$('bookingActivation').hidden=!activate;form.hidden=true;$('agendaUnavailable').hidden=true;$('agendaReturn').hidden=false;$('returnTitle').textContent=title;$('returnMessage').textContent=message}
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
service.addEventListener('change',()=>{showError('');syncServiceCards();drawDates();syncOffer()});
form.addEventListener('submit',async e=>{
 e.preventDefault();if(busy)return;const s=svc();if(!s)return;
 if(refCode&&!validRef){showError('Link de indicação indisponível. Continue sem indicação.');return}
 let clubToken;try{clubToken=await window.AutoSpaClub?.restore()}catch(e){showError('Não foi possível confirmar sua sessão. Tente novamente.');return}if(busy)return;
 syncGuestEmail();if(s.visits>1&&!clubToken&&!$('bookingEmail').checkValidity()){$('bookingEmail').reportValidity();return}
 if(selected.length!==s.visits||selected.some(x=>!x.day||!Number.isInteger(x.slot))){showError('Selecione todos os dias e horários.');return}
 if(new Set(selected.map(x=>x.day)).size!==s.visits){showError('Escolha dias diferentes para o pacote.');return}
 const days=selected.map(x=>x.day).sort(),stamp=x=>Date.parse(x+'T00:00:00Z'),week=x=>stamp(x)-((new Date(stamp(x)).getUTCDay()+6)%7)*86400000;if(s.visits===2&&stamp(days[1])-stamp(days[0])!==15*86400000){showError('As duas datas precisam ter 15 dias de intervalo.');return}if(s.visits===4&&(new Set(days.map(week)).size!==4||week(days[3])-week(days[0])!==21*86400000)){showError('Escolha uma data em cada uma de quatro semanas consecutivas.');return}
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
  const pre=params.get('servico');if(services.some(s=>s.id===pre))service.value=pre;
  $('agendaUnavailable').hidden=true;form.hidden=false;renderServiceCards();drawDates();loadCatalogue();syncOffer();
  if(storageGet()){attempt=storageGet();$('checkReservation').hidden=false;showError('Você tem uma tentativa anterior. Consulte a reserva antes de continuar.');}
 }catch(e){$('agendaUnavailable').querySelector('h2').textContent='Não foi possível consultar a agenda';$('agendaUnavailable').querySelector('p').textContent='Fale pelo WhatsApp para consultar os horários disponíveis.'}
}
init();
})();