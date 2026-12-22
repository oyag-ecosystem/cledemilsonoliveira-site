const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const vm=require('node:vm');
const path=require('node:path');
const read=p=>fs.readFileSync(path.join(__dirname,'..',p),'utf8');
const helper=read('portal/auto-spa-service-cta.js');
const catalogue=read('portal/public-content.js');
const booking=read('portal/agenda-public.js');
const publicHtml=read('auto-spa/index.html');
const bookHtml=read('auto-spa/agendar/index.html');
const opts={URLSearchParams,window:{}};
vm.runInNewContext(helper,opts);
const {label,bookingHref}=opts.window.AutoSpaServiceCTA;
const services=[
 ['Pacote Mensal','Contratar pacote mensal'],
 ['Pacote quinzenal','Contratar pacote quinzenal'],
 ['Limpeza automotiva completa','Agendar limpeza automotiva'],
 ['Polimento e Cristalização','Agendar polimento e cristalização'],
 ['Polimento de Faróis','Agendar polimento de faróis'],
 ['Limpeza de motocicletas','Agendar limpeza de moto']
];
test('professional labels are distinct and case/accent insensitive',()=>{for(const [name,expected] of services)assert.equal(label(name),expected);assert.equal(new Set(services.map(([name])=>label(name))).size,services.length);assert.equal(label('POLIMENTO DE FARÓIS'),services[4][1])});
test('unavailable or quote-only services get clear consultation labels',()=>{assert.equal(label('Pacote mensal',{online:false}),'Consultar pacote mensal');assert.equal(label('Limpeza de motocicletas',{online:false,quote:true}),'Solicitar orçamento para moto');assert.equal(label('Serviço especial',{quote:true}),'Solicitar orçamento para serviço especial')});
test('exact service selection and valid referral survive navigation',()=>{const url=new URL(bookingHref('service-abc','?ref=partner-code&unused=value'),'https://example.com');assert.equal(url.pathname,'/auto-spa/agendar/');assert.equal(url.searchParams.get('servico'),'service-abc');assert.equal(url.searchParams.get('ref'),'partner-code');assert.equal(url.searchParams.has('unused'),false);assert.equal(new URL(bookingHref('service-abc','?ref=https://other.site'),'https://example.com').searchParams.has('ref'),false)});
test('both pages load label mapping before respective scripts; hero scrolls to time',()=>{assert.ok(publicHtml.indexOf('auto-spa-service-cta.js')<publicHtml.indexOf('public-content.js'));assert.ok(bookHtml.indexOf('auto-spa-service-cta.js')<bookHtml.indexOf('agenda-public.js'));assert.match(bookHtml,/id="reservar-horario"/);assert.match(booking,/salesCta==='featured'\?\$\('reservar-horario'\)/);assert.match(booking,/window.AutoSpaServiceCTA\?\.label\(s\.title\)/)});
class Node{
 constructor(tag='',cls=''){this.tag=tag;this.className=cls;this.children=[];this.textContent='';this.classList={contains:c=>this.className.includes(c),add(){}}}
 append(...n){this.children.push(...n)}
 replaceChildren(...n){this.children=n}
}
const descend=(node,p)=>node.children.flatMap(n=>[...(p(n)?[n]:[]),...descend(n,p)]);
async function render({enabled=true}={}){
 const rows=services.map(([title],i)=>({id:'s'+i,title,area:'auto_spa',price_cents:i===5?null:10000,image_path:null,description:null}));
 const root=new Node('div'),section=new Node('section');
 // Test the real catalogue renderer while skipping unrelated portal sections.
 const document={body:{dataset:{portalArea:'auto_spa'}},getElementById:id=>id==='publicCatalog'?root:id==='publicCatalogSection'?section:null,createElement:tag=>new Node(tag)};
 const ctx={URLSearchParams,URL,Intl,document,location:{search:'?ref=partner-code'},window:{SITE_CONFIG:{supabaseUrl:'https://test.invalid',supabasePublishableKey:'test'}},fetch:async url=>({ok:true,json:async()=>url.includes('/functions/')?{enabled,services:rows.map(r=>({id:r.id,online:true}))}:url.includes('co_portal_contacts')?[{slug:'auto_spa',whatsapp:'5514987654321'}]:rows})};
 vm.runInNewContext(helper,ctx);
 vm.runInNewContext(catalogue.replace('loadCatalogue();loadPromotions();loadGallery();loadHome();loadFeedback();','loadCatalogue();'),ctx);await new Promise(resolve=>setImmediate(resolve));
 return descend(root,n=>n.tag==='a');
}
test('real catalogue: online services select their IDs and quote-only moto keeps WhatsApp',async()=>{
 const links=await render();assert.equal(links.length,6);
 links.slice(0,5).forEach((a,i)=>{assert.equal(a.textContent,services[i][1]);const url=new URL(a.href,'https://example.com');assert.equal(url.searchParams.get('servico'),'s'+i);assert.equal(url.searchParams.get('ref'),'partner-code')});
 assert.equal(links[5].textContent,'Solicitar orçamento para moto');assert.match(links[5].href,/^https:\/\/wa\.me\//);
});
test('real catalogue: disabled online agenda uses consultation links only',async()=>{const links=await render({enabled:false});assert.equal(links.length,6);assert.equal(links[0].textContent,'Consultar pacote mensal');assert.ok(links.every(a=>a.href.startsWith('https://wa.me/')))});
