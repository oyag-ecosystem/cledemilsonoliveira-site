const assert=require('node:assert/strict');
const vm=require('node:vm'),fs=require('node:fs');
const script=fs.readFileSync(require('node:path').join(__dirname,'../portal/contacts.js'),'utf8');
function anchor(data,href=''){return {dataset:data,href,textContent:'WhatsApp',attributes:{},hasAttribute(n){return n==='data-contact'&&Object.hasOwn(data,'contact')},removeAttribute(n){delete this.attributes[n];if(n==='href')this.href=''},setAttribute(n,v){this.attributes[n]=v}}}
async function run(rows,reject=false){
 const a=anchor({contact:'auto_spa',message:'Olá!'}),b=anchor({contact:'digital'}),leg=anchor({},'https://wa.me/5514999999999?text=teste');
 const document={body:{dataset:{portalArea:'oyag'}},querySelector(){return null},querySelectorAll(s){return s==='a[data-contact]'?[a,b]:s==='a[data-legacy-contact]'?[leg]:[]}};
 const context={window:{SITE_CONFIG:{supabaseUrl:'https://example.test',supabasePublishableKey:'test'}},location:{pathname:'/'},document,URL,fetch:()=>reject?Promise.reject(Error('rede')):Promise.resolve({ok:true,json:()=>Promise.resolve(rows)}),Set,Object,Array,String,encodeURIComponent,Date};
 vm.runInNewContext(script,context);await new Promise(r=>setImmediate(r));return {a,b,leg}
}
(async()=>{
 let x=await run([{slug:'geral',whatsapp:'5514999999999'},{slug:'auto_spa',whatsapp:'5514988888888'}]);
 assert.equal(x.a.href,'https://wa.me/5514988888888?text=Ol%C3%A1!');assert.equal(x.b.href,'https://wa.me/5514999999999');
 assert.equal(x.leg.href,'https://wa.me/5514999999999?text=teste');
 x=await run([{slug:'geral',whatsapp:null}]);assert.equal(x.a.href,'');assert.equal(x.b.attributes['aria-disabled'],'true');
 x=await run([],true);assert.equal(x.a.href,'');assert.equal(x.leg.href,'https://wa.me/5514999999999?text=teste');
 console.log('3 cenários de contatos: OK');
})().catch(e=>{console.error(e);process.exitCode=1});
