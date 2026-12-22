import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {runInNewContext} from 'node:vm';
const src=readFileSync(new URL('../portal/agenda-public.js',import.meta.url),'utf8');
const html=readFileSync(new URL('../auto-spa/agendar/index.html',import.meta.url),'utf8');
const ids=[...html.matchAll(/\bid="([^"]+)"/g)].map(x=>x[1]);
const required=[...src.matchAll(/\$\('([^']+)'\)/g)].map(x=>x[1]);
test('all checkout controls and sales controls exist exactly once',()=>{
 assert.equal(new Set(ids).size,ids.length);
 for(const id of required)assert.ok(ids.includes(id),'missing '+id);
});
const services=[{id:'a',title:'Limpeza automotiva completa',visits:1,price_cents:7000},{id:'m',title:'Pacote mensal',visits:4,price_cents:20000},{id:'q',title:'Pacote quinzenal',visits:2,price_cents:12500},{id:'p',title:'Polimento e cristalização',visits:1,price_cents:50000}];
function harness(items,selected){
 const elements=new Map();
 function node(){return {hidden:true,textContent:'',href:'',children:[],replaceChildren(...ns){this.children=ns},append(...ns){this.children.push(...ns);this.lastChild=ns.at(-1)},setAttribute(){}}}
 const $=k=>{if(!elements.has(k))elements.set(k,node());return elements.get(k)};
 const money=n=>new Intl.NumberFormat('pt-BR',{style:'currency',currency:'BRL'}).format(n/100);
 const el=(tag,v)=>({...node(),textContent:v});
 const ctx={services:items,featuredService:null,$,money,el,document:{createTextNode:v=>v}};
 const start=src.indexOf('const titleIs='),end=src.indexOf('for(const cta of document.querySelectorAll');
 runInNewContext(src.slice(start,end)+'\nrenderSalesHero(services.find(s=>s.id==='+JSON.stringify(selected)+'));',ctx);
 return $;
}
const numeric=s=>s.replace(/[^\d,]/g,'');
test('monthly offer shows live price, actual per-visit value and real saving',()=>{
 const $=harness(services,'m');
 assert.equal(numeric($('salesOfferPrice').textContent),'200,00');
 assert.match($('salesOfferUnit').textContent,/50,00 por atendimento/);
 assert.equal(numeric($('salesRegularPrice').textContent),'280,00');
 assert.equal(numeric($('salesSavingsAmount').textContent),'80,00');
 assert.equal($('salesSavings').hidden,false);
 assert.equal($('bookingLoyaltyPromo').hidden,false);
 assert.equal(numeric($('salesVoucherPrice').textContent),'500,00');
});
test('price and saving update when the catalogue changes',()=>{
 const $=harness(services.map(s=>s.id==='m'?{...s,price_cents:24000}:s),'m');
 assert.equal(numeric($('salesOfferPrice').textContent),'240,00');
 assert.equal(numeric($('salesSavingsAmount').textContent),'40,00');
 const x=harness(services.map(s=>s.id==='m'?{...s,price_cents:30000}:s),'m');
 assert.equal(x('salesSavings').hidden,true);
});
test('quinzenal has correct price, visits and no false savings',()=>{
 const $=harness(services,'q');
 assert.equal(numeric($('salesOfferPrice').textContent),'125,00');
 assert.match($('salesOfferUnit').textContent,/62,50 por atendimento/);
 assert.equal($('salesSavings').hidden,true);
 assert.match($('salesLead').textContent,/15 dias/);
});
test('no unavailable monthly promotion or assumed voucher price',()=>{
 const $=harness(services.filter(s=>s.id==='a'),'a');
 assert.equal($('bookingLoyaltyPromo').hidden,true);
 assert.equal($('salesVoucherValue').hidden,true);
});
test('explicit service and campaign plan precedence; referral is not discarded',()=>{
 const start=src.indexOf("const pre=params.get('servico')"),end=src.indexOf('service.value=preferred.id;',start);
 const choose=query=>runInNewContext(src.slice(start,end)+'preferred.id',{params:new URLSearchParams(query),services,monthlyOffer:()=>services[1],fortnightOffer:()=>services[2]});
 assert.equal(choose('?ref=parceiro&utm_source=meta'),'m');
 assert.equal(choose('?ref=parceiro&plano=quinzenal'),'q');
 assert.equal(choose('?servico=a&plano=mensal&ref=parceiro'),'a');
 assert.match(src,/referral_code:validRef&&s.visits>1\?refCode:null/);
 assert.match(src,/clean.searchParams.delete\('ref'\)/);
});
