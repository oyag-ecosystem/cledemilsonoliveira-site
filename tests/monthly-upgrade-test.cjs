// Simula a página de vendas sem efetuar pagamentos ou reservas.
const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const vm=require('node:vm');
const path=require('node:path');
const script=fs.readFileSync(path.join(__dirname,'../portal/agenda-public.js'),'utf8');
const html=fs.readFileSync(path.join(__dirname,'../auto-spa/agendar/index.html'),'utf8');
class Node{
 constructor(){this.hidden=false;this.children=[];this.events={};this.dataset={};this.classList={toggle(){},add(){},remove(){}};this.value='';this.checked=false;this.textContent='';this.isConnected=true}
 addEventListener(n,fn){(this.events[n]??=[]).push(fn)}
 dispatchEvent(event){for(const fn of this.events[event.type]||[])fn(event)}
 append(...items){this.children.push(...items)}
 replaceChildren(...items){this.children=items}
 get lastChild(){return this.children.at(-1)}
 set innerHTML(v){this.children=[];this._html=v}
 setAttribute(){}
 querySelector(){return new Node()}
 scrollIntoView(){this.scrolled=true}
}
const packageMonthly={id:'monthly',title:'Pacote mensal',visits:4,online:true,price_cents:20000};
const packageFortnight={id:'fortnight',title:'Pacote quinzenal',visits:2,online:true,price_cents:12500};
const polish={id:'polish',title:'Polimento e cristalização',visits:1,online:true,price_cents:50000};
async function boot({plan='quinzenal',services=[packageMonthly,packageFortnight,polish],pending=false,enabled=true}={}){
 const ids=new Map([...html.matchAll(/id="([^"]+)"/g)].map(m=>[m[1],new Node()]));
 const $=id=>{assert.ok(ids.has(id),'missing DOM id '+id);return ids.get(id)};
 $('publicBooking').hidden=true;$('agendaReturn').hidden=true;$('monthlyUpgrade').hidden=true;
 const cta=$('monthlyUpgradeButton');cta.dataset.salesCta='monthly';
 const featured=$('salesPrimary');featured.dataset.salesCta='featured';
 const calls=[];
 const location={search:'?plano='+plan+'&ref=partner-code',href:'https://cledemilsonoliveira.com/auto-spa/agendar/?plano='+plan+'&ref=partner-code',pathname:'/auto-spa/agendar/'};
 const session={get(){return {id:'same-user'}},restore:async()=>null,api:async()=>({valid:true,name:'Parceiro Demo'}),clear(){}};
 const ctx={document:{getElementById:$,createElement:()=>new Node(),createTextNode:txt=>{const n=new Node();n.textContent=txt;return n},querySelectorAll:()=>[cta,featured]},window:{SITE_CONFIG:{supabaseUrl:'https://example.invalid',supabasePublishableKey:'test-key'},AutoSpaClub:session,matchMedia:()=>({matches:true})},location,URL,URLSearchParams,Intl,Date,Event:class{constructor(type){this.type=type}},sessionStorage:{getItem:()=>pending?JSON.stringify({id:'pending',token:'token'}):null,setItem(){},removeItem(){}},fetch:async(url,opts)=>{
  if(url.includes('/functions/')){const req=JSON.parse(opts.body);calls.push(req);if(req.action==='config')return {ok:true,json:async()=>({enabled,today:'2026-12-22',services})};throw Error('Unexpected action '+req.action)}
  return {ok:true,json:async()=>[]};
 },console};
 vm.runInNewContext(script,ctx);await new Promise(resolve=>setImmediate(resolve));
 return {$,calls,location,click(){cta.dispatchEvent({type:'click',preventDefault(){}})},select(id){$('bookingService').value=id;$('bookingService').dispatchEvent({type:'change'})}};
}
test('quinzenal to monthly selects the correct live service and rebuilds four appointments, keeping referral URL',async()=>{
 const app=await boot();const $=app.$;
 assert.equal($('bookingService').value,'fortnight');assert.equal($('bookingDates').children.length,2);assert.equal($('monthlyUpgrade').hidden,false);assert.match($('monthlyUpgradePrice').textContent,/R\$\s*200,00/);
 app.click();
 assert.equal($('bookingService').value,'monthly');assert.equal($('summaryService').textContent,'Pacote mensal');assert.match($('summaryPrice').textContent,/R\$\s*200,00/);assert.equal($('bookingDates').children.length,4);assert.equal($('monthlyUpgrade').hidden,true);assert.equal($('escolher-servico').scrolled,true);assert.match(app.location.search,/ref=partner-code/);assert.equal(app.calls.length,1);
 assert.match($('salesOfferLabel').textContent,/Pacote mensal/);
 app.select('fortnight');assert.equal($('monthlyUpgrade').hidden,false);assert.equal($('bookingDates').children.length,2);assert.match($('salesOfferLabel').textContent,/Pacote quinzenal/);
});
test('monthly is already chosen; button is hidden',async()=>{const {$}=await boot({plan:'mensal'});assert.equal($('bookingService').value,'monthly');assert.equal($('monthlyUpgrade').hidden,true)});
test('no published monthly plan: promotion and switch are hidden',async()=>{const app=await boot({services:[packageFortnight,polish]});assert.equal(app.$('bookingLoyaltyPromo').hidden,true);assert.equal(app.$('monthlyUpgrade').hidden,true);app.click();assert.equal(app.$('bookingService').value,'fortnight')});
test('pending checkout cannot be switched or create a duplicate reservation',async()=>{const app=await boot({pending:true});app.click();assert.equal(app.$('bookingService').value,'fortnight');assert.equal(app.$('bookingDates').children.length,2);assert.equal(app.$('checkReservation').scrolled,true);assert.match(app.$('bookingError').textContent,/reserva em andamento/);assert.equal(app.calls.length,1)});
test('disabled public booking does not start or switch a reservation',async()=>{const app=await boot({enabled:false});app.click();assert.equal(app.$('publicBooking').hidden,true);assert.equal(app.$('agendaUnavailable').scrolled,true);assert.equal(app.calls.length,1)});
