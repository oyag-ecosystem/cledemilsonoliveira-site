'use strict';
const businessAreas=Object.freeze({
 auto_spa:{name:'Auto Spa Oliveira',description:'Estética automotiva',path:'/auto-spa/'},
 digital:{name:'Serviços Digitais',description:'Tecnologia e negócios',path:'/digital/'},
 escala_prime:{name:'Açougueiro Independente',description:'Serviços profissionais',path:'/acougueiro/'},
 oyag:{name:'OYAG Ecosystem',description:'Projetos digitais',path:'/projetos/'},
 educacao:{name:'Educação e Conteúdos',description:'Formação e aprendizado',path:'/educacao/'},
 loja:{name:'Top Mais Ofertas',description:'Comércio digital',path:'/comercio/'}
});
const socialNames={instagram:'Instagram',facebook:'Facebook',youtube:'YouTube',tiktok:'TikTok',linkedin:'LinkedIn'};
const methodNames={pix:'Pix',dinheiro:'Dinheiro',credito:'Crédito',debito:'Débito',transferencia:'Transferência',outro:'Outro'};
const moneyFmt=new Intl.NumberFormat('pt-BR',{style:'currency',currency:'BRL'});
const money=n=>moneyFmt.format(Number(n||0)/100);
const decimal=n=>n===null||n===undefined?'':(Number(n)/100).toFixed(2).replace('.',',');
const qs=v=>encodeURIComponent(String(v));
const tablePath='/rest/v1/';
const bucket='co-portal-gallery',promoBucket='co-portal-promotions',priceBucket='co-portal-services';
const galleryPath=path=>path.split('/').map(encodeURIComponent).join('/');
let currentArea=null,activeBusinessTab='cash',routeName='visao',viewVersion=0,cashPageIndex=0,cashPending=null,priceEdit=null,promoEdit=null,promoImagePath=null,priceImagePath=null,pricePreviewUrl=null;
function today(){const p=new Intl.DateTimeFormat('en-CA',{timeZone:'America/Sao_Paulo',year:'numeric',month:'2-digit',day:'2-digit'}).formatToParts(new Date()),v=Object.fromEntries(p.map(x=>[x.type,x.value]));return v.year+'-'+v.month+'-'+v.day}
function dateLabel(v){return /^\d{4}-\d{2}-\d{2}$/.test(v||'')?v.split('-').reverse().join('/'):''}
function cents(raw,optional=false){const s=String(raw??'').trim();if(!s&&optional)return null;if(!/^\d{1,10}(?:[,.]\d{1,2})?$/.test(s))throw Error('Informe um valor válido, por exemplo 70,00 (sem separador de milhar).');const [a,b='']=s.replace(',','.').split('.');const n=Number(a)*100+Number(b.padEnd(2,'0'));if(!Number.isSafeInteger(n)||n>999999999999||(!optional&&n<1))throw Error('Informe um valor dentro do limite permitido.');return n}
function period(form){const f=new FormData(form),start=String(f.get('start')),end=String(f.get('end'));if(!start||!end||start>end)throw Error('Informe um período válido.');return {start,end}}
function setPeriod(form){form.elements.start.value=today().slice(0,8)+'01';form.elements.end.value=today()}
function visibleFor(area,version){return access&&currentArea===area&&viewVersion===version}
function formBusy(form,busy){form.querySelectorAll('button[type="submit"]').forEach(e=>e.disabled=busy)}
function buttonFor(label,fn,cls='btn small'){const b=el('button',label,cls);b.type='button';b.addEventListener('click',fn);return b}
function cellFor(tr,tag,value,cls){const e=el(tag,String(value??''),cls);tr.append(e);return e}
function makeTable(headers){const t=el('table',undefined,'manager-table'),thead=el('thead'),head=el('tr'),body=el('tbody');headers.forEach(x=>cellFor(head,'th',x));thead.append(head);t.append(thead,body);return {t,body}}
function empty(node,msg){node.replaceChildren(el('p',msg,'muted'))}
function metric(container,label,value,kind=''){const c=el('div',undefined,'metric-card '+kind);c.append(el('span',label),el('strong',money(value)));container.append(c)}
function metricRow(container,result,label='Saldo final'){container.replaceChildren();metric(container,'Entradas no período',result.entradas,'income');metric(container,'Saídas no período',result.saidas,'expense');metric(container,'Resultado do período',Number(result.entradas)-Number(result.saidas),'net');metric(container,label,result.saldo_final,'net')}
async function summary(area,p){const r=await api(tablePath+'rpc/co_portal_cash_summary',{method:'POST',data:{p_area:area,p_start:p.start,p_end:p.end},auth:true});if(!Array.isArray(r)||r.length!==1)throw Error('Não foi possível consultar os totais.');return r[0]}
function clearBusiness(){
 window.AutoSpaMarketing?.resetAdmin();
 if(typeof clearAgenda==="function")clearAgenda();
 viewVersion++;currentArea=null;priceEdit=null;clearPriceArt();promoEdit=null;promoImagePath=null;$('#promoCurrentArt')?.replaceChildren();if($('#promoCurrentArt'))$('#promoCurrentArt').hidden=true;if($('#promoRemoveArt'))$('#promoRemoveArt').hidden=true;cashPending=null;cashPageIndex=0;routeName='visao';
 for(const id of ['overviewMetrics','overviewTable','cashMetrics','cashList','priceList','promoList','galleryList','socialList','feedbackList'])$('#'+id)?.replaceChildren();
 for(const id of ['cashForm','priceForm','promoForm','galleryForm','profileForm'])$('#'+id)?.reset();
}
function resetAreaForms(){window.AutoSpaMarketing?.resetAdmin();cashPageIndex=0;cashPending=null;priceEdit=null;promoEdit=null;$('#cashForm').reset();$('#cashForm').elements.occurred_on.value=today();$('#cashForm').elements.occurred_on.max=today();setPeriod($('#cashPeriod'));resetPrice();resetPromo();$('#galleryForm').reset();$('#feedbackFilter').value='pending';['cashStatus','cashLoadStatus','priceStatus','promoStatus','galleryStatus','feedbackStatus'].forEach(id=>status($('#'+id),''))}
function routeBusiness(){
 if(!access||$('#workspace').hidden)return;
 const hash=location.hash.slice(1),name=Object.hasOwn(businessAreas,hash)?hash:(['site','config','visao'].includes(hash)?hash:'visao');
 viewVersion++;routeName=name;
 $('#tabAgenda').hidden=name!=='auto_spa';$('#tabMarketing').hidden=name!=='auto_spa';if(name!=='auto_spa'&&currentArea==='auto_spa'&&typeof clearAgenda==='function')clearAgenda();
 document.querySelectorAll('[data-biz-nav]').forEach(a=>{const on=a.dataset.bizNav===name;a.classList.toggle('active',on);if(on)a.setAttribute('aria-current','page');else a.removeAttribute('aria-current')});
 $('#dashboardContent').hidden=name!=='visao';$('#siteContent').hidden=name!=='site';$('#configContent').hidden=name!=='config';$('#businessView').hidden=!Object.hasOwn(businessAreas,name);
 if(name==='visao'){currentArea=null;setPeriod($('#overviewPeriod'));loadOverview();return}
 if(name==='site'){currentArea=null;loadProfile();return}
 if(name==='config'){currentArea=null;return}
 const changed=currentArea!==name;currentArea=name;
 $('#businessName').textContent=businessAreas[name].name;$('#businessDescription').textContent=businessAreas[name].description;$('#businessPublic').href=businessAreas[name].path;
 if(changed||!activeBusinessTab){resetAreaForms();activeBusinessTab=name==='auto_spa'?'agenda':'cash'}
 selectBusinessTab(activeBusinessTab);
}
window.addEventListener('hashchange',routeBusiness);
function selectBusinessTab(tab){
 if(!access||!currentArea||(['agenda','marketing'].includes(tab)&&currentArea!=='auto_spa'))return;activeBusinessTab=tab;viewVersion++;
 document.querySelectorAll('[data-business-tab]').forEach(b=>{const on=b.dataset.businessTab===tab;b.classList.toggle('active',on);b.setAttribute('aria-pressed',String(on))});
 document.querySelectorAll('.business-pane').forEach(p=>p.hidden=p.id!=='pane-'+tab);
 if(tab==='agenda'){loadAgenda();return}
 if(tab==='marketing'){window.AutoSpaMarketing?.loadAdmin();return}
 ({cash:loadCash,prices:loadPrices,promotions:loadPromos,gallery:loadGallery,feedback:loadFeedback})[tab]();
}
document.querySelectorAll('[data-business-tab]').forEach(b=>b.addEventListener('click',()=>selectBusinessTab(b.dataset.businessTab)));
async function loadOverview(){
 const version=viewVersion,st=$('#overviewStatus');status(st,'Carregando resultados...');
 $('#overviewMetrics').replaceChildren();$('#overviewTable').replaceChildren();
 try{const p=period($('#overviewPeriod'));const rows=await Promise.all(Object.keys(businessAreas).map(async area=>({area,...await summary(area,p)})));
  if(!access||routeName!=='visao'||version!==viewVersion)return;
  const total={entradas:0,saidas:0,saldo_final:0};rows.forEach(r=>Object.keys(total).forEach(k=>total[k]+=Number(r[k])));metricRow($('#overviewMetrics'),total,'Saldo dos caixas (somado)');
  const {t,body}=makeTable(['Negócio','Entradas','Saídas','Resultado','Saldo final']);
  for(const r of rows){const tr=el('tr'),first=el('td'),a=el('a',businessAreas[r.area].name,'table-link');a.href='#'+r.area;first.append(a);tr.append(first);cellFor(tr,'td',money(r.entradas),'text-income');cellFor(tr,'td',money(r.saidas),'text-expense');const net=Number(r.entradas)-Number(r.saidas);cellFor(tr,'td',money(net),net<0?'text-expense':'text-income');cellFor(tr,'td',money(r.saldo_final));body.append(tr)}
  $('#overviewTable').append(t);status(st,'',true);
 }catch(e){if(access&&routeName==='visao'&&version===viewVersion)status(st,e.message)}
}
$('#overviewPeriod').addEventListener('submit',e=>{e.preventDefault();viewVersion++;loadOverview()});
const cashFields='id,area,occurred_on,direction,amount_cents,description,payment_method,reversal_of,created_at';
const cashQuery=(area,p,offset,limit)=>tablePath+'co_portal_cash?select='+cashFields+'&area=eq.'+qs(area)+'&occurred_on=gte.'+qs(p.start)+'&occurred_on=lte.'+qs(p.end)+'&order=occurred_on.desc,created_at.desc,id.desc&limit='+limit+'&offset='+offset;
async function loadCash(){
 const area=currentArea,version=viewVersion,st=$('#cashLoadStatus');if(!area)return;
 status(st,'Carregando caixa...');$('#cashMetrics').replaceChildren();$('#cashList').replaceChildren();
 $('#cashPrev').disabled=true;$('#cashNext').disabled=true;
 try{const p=period($('#cashPeriod'));const [s,raw]=await Promise.all([summary(area,p),api(cashQuery(area,p,cashPageIndex*50,51),{auth:true})]);if(!visibleFor(area,version))return;
  metricRow($('#cashMetrics'),s,'Saldo até a data final');
  const rows=raw.slice(0,50),originals=rows.filter(x=>!x.reversal_of).map(x=>x.id);
  const reversed=originals.length?await api(tablePath+'co_portal_cash?select=reversal_of&area=eq.'+qs(area)+'&reversal_of=in.('+originals.map(qs).join(',')+')',{auth:true}):[];
  if(!visibleFor(area,version))return;
  const reversedIds=new Set(reversed.map(x=>x.reversal_of));const {t,body}=makeTable(['Data','Descrição','Forma','Tipo','Valor','Ações']);
  for(const r of rows){const tr=el('tr');cellFor(tr,'td',dateLabel(r.occurred_on));cellFor(tr,'td',r.description+(r.reversal_of?' (estorno)':reversedIds.has(r.id)?' (estornado)':''));cellFor(tr,'td',methodNames[r.payment_method]||r.payment_method);cellFor(tr,'td',r.direction==='entrada'?'Entrada':'Saída');cellFor(tr,'td',money(r.amount_cents),r.direction==='entrada'?'text-income':'text-expense');const act=el('td');if(!r.reversal_of&&!reversedIds.has(r.id)){if(area==='auto_spa'&&(r.description.startsWith('Agenda Auto Spa | ')||r.description.startsWith('Comissão Auto Spa Club · ')))act.textContent='Pela agenda';else act.append(buttonFor('Estornar',()=>reverseEntry(r,area),'btn small danger-outline'))}else act.textContent='—';tr.append(act);body.append(tr)}
  if(rows.length)$('#cashList').append(t);else empty($('#cashList'),'Nenhum lançamento nesse período.');
  $('#cashPage').textContent='Página '+(cashPageIndex+1);$('#cashPrev').disabled=cashPageIndex===0;$('#cashNext').disabled=raw.length<=50;status(st,'',true);
 }catch(e){if(visibleFor(area,version))status(st,e.message)}
}
$('#cashPeriod').addEventListener('submit',e=>{e.preventDefault();cashPageIndex=0;viewVersion++;loadCash()});
$('#cashPrev').addEventListener('click',()=>{if(cashPageIndex>0){cashPageIndex--;viewVersion++;loadCash()}});
$('#cashNext').addEventListener('click',()=>{cashPageIndex++;viewVersion++;loadCash()});
$('#cashForm').addEventListener('submit',async e=>{
 e.preventDefault();const form=e.target,area=currentArea,st=$('#cashStatus');if(!access||!area)return;formBusy(form,true);status(st,'Registrando...');
 try{const f=new FormData(form),desc=String(f.get('description')).trim();if(!desc)throw Error('Informe uma descrição.');
  const data={area,occurred_on:String(f.get('occurred_on')),direction:String(f.get('direction')),amount_cents:cents(f.get('amount')),description:desc,payment_method:String(f.get('payment_method'))};
  if(data.occurred_on>today())throw Error('Registre apenas movimentações já realizadas.');
  const signature=JSON.stringify(data);if(!cashPending||cashPending.signature!==signature)cashPending={signature,id:crypto.randomUUID()};data.id=cashPending.id;
  let done=false;try{const r=await api(tablePath+'co_portal_cash',{method:'POST',data,auth:true,prefer:'return=representation'});done=Array.isArray(r)&&r.length===1}catch(err){if(access){const existing=await api(tablePath+'co_portal_cash?select='+cashFields+'&id=eq.'+qs(data.id)+'&area=eq.'+qs(area),{auth:true});done=existing.length===1&&Object.keys(data).every(k=>String(existing[0][k])===String(data[k]));}if(!done)throw err}
  if(!done)throw Error('Não foi possível confirmar o lançamento. Tente novamente sem alterar os dados.');if(cashPending?.id===data.id)cashPending=null;
  if(currentArea===area&&access){form.reset();form.elements.occurred_on.value=today();cashPageIndex=0;viewVersion++;loadCash();status(st,'Lançamento registrado.',true)}
 }catch(err){if(currentArea===area&&access)status(st,err.message)}finally{formBusy(form,false)}
});
async function reverseEntry(row,area){
 if(!access||currentArea!==area)return;const reason=prompt('Motivo do estorno (o histórico original será preservado):');if(!reason||!reason.trim())return;const why=reason.trim();if(why.length>200){status($('#cashStatus'),'Use até 200 caracteres no motivo.');return}
 const st=$('#cashStatus');status(st,'Registrando estorno...');try{const data={id:crypto.randomUUID(),area,occurred_on:today()>row.occurred_on?today():row.occurred_on,direction:row.direction==='entrada'?'saida':'entrada',amount_cents:Number(row.amount_cents),description:'Estorno: '+why,payment_method:row.payment_method,reversal_of:row.id};const r=await api(tablePath+'co_portal_cash',{method:'POST',data,auth:true,prefer:'return=representation'});if(r.length!==1)throw Error('Não foi possível estornar.');if(currentArea===area&&access){status(st,'Estorno registrado e histórico preservado.',true);viewVersion++;loadCash()}}catch(e){if(currentArea===area&&access)status(st,'Não foi possível estornar. Atualize o caixa e verifique se já foi estornado.')}
}
function csvField(v){let s=String(v??'');if(/^[=+\-@\t\r]/.test(s))s="'"+s;return '"'+s.replace(/"/g,'""')+'"'}
$('#exportCash').addEventListener('click',async e=>{
 const btn=e.currentTarget,area=currentArea;if(!access||!area)return;btn.disabled=true;
 try{const p=period($('#cashPeriod'));let offset=0,rows=[];while(true){const batch=await api(cashQuery(area,p,offset,500),{auth:true});rows.push(...batch);if(batch.length<500)break;offset+=500;if(offset>50000)throw Error('Selecione um período menor para exportar.')}
 const header=['ID','Data','Descrição','Tipo','Forma','Valor (R$)','Estorno de'];const lines=[header,...rows.map(r=>[r.id,r.occurred_on,r.description,r.direction,methodNames[r.payment_method]||r.payment_method,decimal(r.amount_cents),r.reversal_of||''])].map(line=>line.map(csvField).join(';')).join('\r\n');
 if(!access||currentArea!==area)return;const blob=new Blob(['\ufeff',lines],{type:'text/csv;charset=utf-8;'}),link=document.createElement('a'),tmp=URL.createObjectURL(blob);link.href=tmp;link.download=area+'-caixa-'+p.start+'-a-'+p.end+'.csv';link.click();setTimeout(()=>URL.revokeObjectURL(tmp),1000);
 }catch(err){if(currentArea===area)status($('#cashStatus'),err.message)}finally{btn.disabled=false}
});
function resetPrice(){priceEdit=null;clearPriceArt();$('#priceForm').reset();$('#priceForm').elements.sort_order.value=0;$('#priceFormTitle').textContent='Novo item de catálogo';$('#cancelPrice').hidden=true}
function resetPromo(){promoEdit=null;promoImagePath=null;$('#promoCurrentArt').hidden=true;$('#promoCurrentArt').replaceChildren();$('#promoRemoveArt').hidden=true;$('#promoForm').reset();$('#promoForm').elements.start_on.value=today();$('#promoForm').elements.end_on.value=today();$('#promoFormTitle').textContent='Nova promoção';$('#cancelPromo').hidden=true}
$('#cancelPrice').addEventListener('click',resetPrice);$('#cancelPromo').addEventListener('click',resetPromo);
function recordBase(row,subtitle){const card=el('article',undefined,'manager-record'),copy=el('div',undefined,'record-copy');copy.append(el('h3',row.title),el('p',subtitle,'record-subtitle'));if(row.description)copy.append(el('p',row.description));card.append(copy);const actions=el('div',undefined,'record-actions');card.append(actions);return {card,actions}}
async function fetchRecords(table,area,order='created_at.desc'){return api(tablePath+table+'?select=*&area=eq.'+qs(area)+'&order='+order+'&limit=1000',{auth:true})}
async function mutateRecord(table,area,id,data,method='PATCH'){const r=await api(tablePath+table+(id?'?id=eq.'+qs(id)+'&area=eq.'+qs(area):''),{method,data,auth:true,prefer:'return=representation'});if(!Array.isArray(r)||r.length!==1)throw Error('Não foi possível confirmar a alteração.');return r[0]}
function editPrice(row){priceEdit=row.id;clearPriceArt();priceImagePath=row.image_path||null;const f=$('#priceForm');f.elements.image.value='';f.elements.remove_image.checked=false;if(priceImagePath){$('#priceCurrentArt').hidden=false;$('#priceRemoveArt').hidden=false;addGalleryThumb($('#priceCurrentArt'),priceImagePath,'Imagem atual',priceBucket)}f.elements.title.value=row.title;f.elements.description.value=row.description;f.elements.price.value=decimal(row.price_cents);f.elements.sort_order.value=row.sort_order;f.elements.published.checked=row.published;$('#priceFormTitle').textContent='Editar serviço';$('#cancelPrice').hidden=false;f.elements.title.focus()}
function editPromo(row){promoEdit=row.id;promoImagePath=row.image_path||null;const f=$('#promoForm');f.elements.image.value='';f.elements.remove_image.checked=false;const art=$('#promoCurrentArt');art.replaceChildren();art.hidden=!promoImagePath;$('#promoRemoveArt').hidden=!promoImagePath;if(promoImagePath)addGalleryThumb(art,promoImagePath,'Imagem atual',promoBucket);f.elements.title.value=row.title;f.elements.description.value=row.description;f.elements.price.value=decimal(row.price_cents);f.elements.start_on.value=row.start_on;f.elements.end_on.value=row.end_on;f.elements.published.checked=row.published;$('#promoFormTitle').textContent='Editar promoção';$('#cancelPromo').hidden=false;f.elements.title.focus()}
async function loadRecords(kind){
 const area=currentArea,version=viewVersion,table=kind==='price'?'co_portal_prices':'co_portal_promotions',list=$('#'+kind+'List'),st=$('#'+kind+'Status');if(!area)return;empty(list,'Carregando...');
 try{const rows=await fetchRecords(table,area,kind==='price'?'sort_order.asc,created_at.asc':'start_on.desc,created_at.desc');if(!visibleFor(area,version))return;list.replaceChildren();if(!rows.length){empty(list,kind==='price'?'Nenhum valor cadastrado.':'Nenhuma promoção cadastrada.');return}
  for(const row of rows){const price=row.price_cents===null?(area==='auto_spa'&&kind==='price'?'A combinar':'Sob consulta'):money(row.price_cents),state=kind==='promo'?(row.published?(today()<row.start_on?'Agendada':today()>row.end_on?'Encerrada':'Ativa'):'Rascunho'):(row.published?'Publicado':'Rascunho');const subtitle=price+' · '+state+(kind==='promo'?' · '+dateLabel(row.start_on)+' a '+dateLabel(row.end_on):'');const {card,actions}=recordBase(row,subtitle);if(row.image_path){const thumb=el('div',undefined,kind==='price'?'price-manager-art':'promo-manager-art');card.prepend(thumb);addGalleryThumb(thumb,row.image_path,kind==='price'?'Foto do serviço':'Arte da promoção',kind==='price'?priceBucket:promoBucket)}actions.append(buttonFor('Editar',()=>kind==='price'?editPrice(row):editPromo(row)),buttonFor(row.published?'Despublicar':'Publicar',async()=>{try{await mutateRecord(table,area,row.id,{published:!row.published});if(currentArea===area){status(st,'Publicação atualizada.',true);viewVersion++;loadRecords(kind)}}catch(e){status(st,e.message)}}),buttonFor('Excluir',async()=>{if(!confirm('Excluir este item do catálogo?'))return;try{await mutateRecord(table,area,row.id,undefined,'DELETE');let cleanupWarning=false;if(row.image_path){try{await removeMedia([row.image_path],kind==='price'?priceBucket:promoBucket)}catch{cleanupWarning=true}}if(currentArea===area){status(st,cleanupWarning?'Item removido. A imagem ficou no armazenamento privado.':'Item removido.',true);kind==='price'?resetPrice():resetPromo();viewVersion++;loadRecords(kind)}}catch(e){status(st,e.message)}},'btn small danger-outline'));list.append(card)}
 }catch(e){if(visibleFor(area,version))empty(list,e.message)}
}
function loadPrices(){return loadRecords('price')}function loadPromos(){return loadRecords('promo')}
function clearPricePreview(){if(pricePreviewUrl){URL.revokeObjectURL(pricePreviewUrl);pricePreviewUrl=null}const preview=$('#priceNewArt');if(preview){preview.hidden=true;preview.removeAttribute('src')}}
function clearPriceArt(){priceImagePath=null;clearPricePreview();const art=$('#priceCurrentArt');if(art){art.hidden=true;art.replaceChildren()}const remove=$('#priceRemoveArt');if(remove)remove.hidden=true}
$('#priceForm').elements.image.addEventListener('change',e=>{
 clearPricePreview();const file=e.target.files[0];if(!file)return;
 if(!['image/jpeg','image/png','image/webp'].includes(file.type)||file.size>15*1024*1024){status($('#priceStatus'),'Escolha JPG, PNG ou WEBP de até 15 MB.');e.target.value='';return}
 $('#priceForm').elements.remove_image.checked=false;pricePreviewUrl=URL.createObjectURL(file);const preview=$('#priceNewArt');preview.src=pricePreviewUrl;preview.hidden=false;status($('#priceStatus'),'Prévia da nova foto. Clique em Salvar item para publicar a alteração.',true)
});
$('#priceForm').elements.remove_image.addEventListener('change',e=>{if(e.target.checked){$('#priceForm').elements.image.value='';clearPricePreview()}});
async function saveRecord(e,kind){
 e.preventDefault();const form=e.target,area=currentArea,isPrice=kind==='price',id=isPrice?priceEdit:promoEdit,oldArt=isPrice?priceImagePath:promoImagePath,mediaBucket=isPrice?priceBucket:promoBucket,st=$('#'+kind+'Status'),table=isPrice?'co_portal_prices':'co_portal_promotions';
 if(!access||!area)return;formBusy(form,true);status(st,'Salvando...');
 let newArt=null,recordId=id,attempted=false,saved=false,changeArt=false,data,cleanupWarning=false;
 const sameForm=()=>access&&currentArea===area&&(isPrice?priceEdit:promoEdit)===id;
 const clearOld=async()=>{if(changeArt&&oldArt&&oldArt!==newArt){try{await removeMedia([oldArt],mediaBucket)}catch{cleanupWarning=true}}};
 const finish=()=>{if(sameForm()){isPrice?resetPrice():resetPromo();status(st,cleanupWarning?'Salvo. A imagem anterior permaneceu no armazenamento privado.':'Salvo com sucesso.',true)}if(access&&currentArea===area&&activeBusinessTab===(isPrice?'prices':'promotions')){viewVersion++;loadRecords(kind)}};
 try{
  const f=new FormData(form),title=String(f.get('title')).trim(),description=String(f.get('description')).trim();if(!title)throw Error('Informe o título.');
  data={title,description,price_cents:cents(f.get('price'),true),published:f.get('published')==='on'};
  if(isPrice)data.sort_order=Number(f.get('sort_order'));else{data.start_on=String(f.get('start_on'));data.end_on=String(f.get('end_on'));if(!data.start_on||data.start_on>data.end_on)throw Error('Informe datas de validade corretas.')}
  if(f.get('image')?.size){status(st,'Preparando e enviando imagem...');newArt=await uploadImage(f.get('image'),area,mediaBucket);data.image_path=newArt;changeArt=true}
  else if(f.get('remove_image')==='on'){data.image_path=null;changeArt=true}
  if(!id){recordId=crypto.randomUUID();data.id=recordId;data.area=area}
  attempted=true;await mutateRecord(table,area,id,data,id?'PATCH':'POST');saved=true;await clearOld();finish();
 }catch(err){
  let known=!attempted,referenced=false;if(attempted&&access){try{const rows=await api(tablePath+table+'?select=*&id=eq.'+qs(recordId)+'&area=eq.'+qs(area),{auth:true});known=true;referenced=!!newArt&&rows.some(r=>r.image_path===newArt);saved=rows.length===1&&Object.keys(data).every(k=>String(rows[0][k]??'')===String(data[k]??''));}catch{}}
  if(saved){await clearOld();finish();return}
  if(newArt&&known&&!referenced){try{await removeMedia([newArt],mediaBucket)}catch{}}
  if(sameForm())status(st,err.message+(known?'':' Atualize o catálogo antes de tentar novamente.'))
 }finally{formBusy(form,false)}
}
$('#priceForm').addEventListener('submit',e=>saveRecord(e,'price'));$('#promoForm').addEventListener('submit',e=>saveRecord(e,'promo'));
async function prepareImage(file){
 if(!file||!file.size)throw Error('Escolha uma imagem.');if(!['image/jpeg','image/png','image/webp'].includes(file.type)||file.size>15*1024*1024)throw Error('Use JPG, PNG ou WEBP de até 15 MB.');
 // Re-encode the image to a bounded size, removing embedded metadata.
 const source=URL.createObjectURL(file);try{const img=new Image();img.src=source;await img.decode();if(!img.naturalWidth||!img.naturalHeight)throw Error('Imagem inválida.');const scale=Math.min(1,1600/Math.max(img.naturalWidth,img.naturalHeight));const c=document.createElement('canvas');c.width=Math.max(1,Math.round(img.naturalWidth*scale));c.height=Math.max(1,Math.round(img.naturalHeight*scale));c.getContext('2d').drawImage(img,0,0,c.width,c.height);const blob=await new Promise(resolve=>c.toBlob(resolve,'image/webp',0.86));if(!blob||blob.size>5242880)throw Error('Não foi possível preparar a imagem.');return blob}finally{URL.revokeObjectURL(source)}
}
async function uploadImage(file,area,mediaBucket=bucket){
 const blob=await prepareImage(file);if(!access)throw Error('Faça login novamente.');const ext=blob.type==='image/webp'?'webp':blob.type==='image/png'?'png':'jpg',path=area+'/'+crypto.randomUUID()+'.'+ext;const r=await fetch(url+'/storage/v1/object/'+mediaBucket+'/'+galleryPath(path),{method:'POST',headers:{apikey:apiKey,Authorization:'Bearer '+access,'Content-Type':blob.type,'x-upsert':'false'},body:blob});if(!r.ok)throw Error('Não foi possível enviar a imagem. Confira sua conexão e o limite de armazenamento.');return path
}
async function removeMedia(paths,mediaBucket=bucket){if(paths.length)await api('/storage/v1/object/'+mediaBucket,{method:'DELETE',data:{prefixes:paths},auth:true})}
async function signedImage(path,mediaBucket=bucket){const r=await api('/storage/v1/object/sign/'+mediaBucket+'/'+galleryPath(path),{method:'POST',data:{expiresIn:300},auth:true});const value=r?.signedURL||r?.signedUrl;if(typeof value!=='string')throw Error('Imagem indisponível.');const relative=value.startsWith('https://')||value.startsWith('/storage/v1/')?value:'/storage/v1'+(value.startsWith('/')?'':'/')+value;const resolved=new URL(relative,url);if(resolved.origin!==new URL(url).origin)throw Error('Imagem inválida.');return resolved.href}
async function addGalleryThumb(container,path,alt,mediaBucket=bucket){const figure=el('figure',undefined,'manager-thumb');const img=el('img');img.loading='lazy';img.alt=alt;figure.append(img,el('figcaption',alt));container.append(figure);try{img.src=await signedImage(path,mediaBucket)}catch{img.remove();figure.append(el('p','Imagem indisponível','muted'))}}
async function loadGallery(){
 const area=currentArea,version=viewVersion,list=$('#galleryList');if(!area)return;empty(list,'Carregando imagens...');
 try{const rows=(await fetchRecords('co_portal_gallery',area)).filter(row=>!row.title.startsWith('ASO-DIV: '));if(!visibleFor(area,version))return;list.replaceChildren();if(!rows.length){empty(list,'Nenhuma imagem cadastrada.');return}
 for(const row of rows){const {card,actions}=recordBase(row,row.published?'Publicado':'Rascunho privado');const media=el('div',undefined,'thumb-grid');card.prepend(media);list.append(card);addGalleryThumb(media,row.image_path,row.after_path?'Antes':row.title);if(row.after_path)addGalleryThumb(media,row.after_path,'Depois');
 actions.append(buttonFor('Editar texto',async()=>{const title=prompt('Título da imagem:',row.title);if(title===null)return;const desc=prompt('Descrição:',row.description);if(desc===null)return;if(!title.trim()||title.trim().startsWith('ASO-DIV: ')||title.trim().length>100||desc.length>500){status($('#galleryStatus'),'Título ou descrição fora do limite.');return}try{await mutateRecord('co_portal_gallery',area,row.id,{title:title.trim(),description:desc.trim()});if(currentArea===area){viewVersion++;loadGallery();status($('#galleryStatus'),'Texto atualizado.',true)}}catch(e){status($('#galleryStatus'),e.message)}}),buttonFor(row.published?'Despublicar':'Publicar',async()=>{try{await mutateRecord('co_portal_gallery',area,row.id,{published:!row.published});if(currentArea===area){viewVersion++;loadGallery();status($('#galleryStatus'),'Publicação atualizada.',true)}}catch(e){status($('#galleryStatus'),e.message)}}),buttonFor('Excluir',async()=>{if(!confirm('Remover esta publicação e suas imagens?'))return;try{await mutateRecord('co_portal_gallery',area,row.id,undefined,'DELETE');try{await removeMedia([row.image_path,row.after_path].filter(Boolean));status($('#galleryStatus'),'Imagens removidas.',true)}catch{status($('#galleryStatus'),'Publicação removida. Não foi possível limpar os arquivos privados.')}if(currentArea===area){viewVersion++;loadGallery()}}catch(e){status($('#galleryStatus'),e.message)}},'btn small danger-outline'));
 }
 }catch(e){if(visibleFor(area,version))empty(list,e.message)}
}
$('#galleryForm').addEventListener('submit',async e=>{
 e.preventDefault();const form=e.target,area=currentArea,st=$('#galleryStatus');if(!access||!area)return;formBusy(form,true);status(st,'Preparando e enviando imagens...');let paths=[],saved=false,attempted=false,recordId=null;
 try{const f=new FormData(form),title=String(f.get('title')).trim();if(!title||title.startsWith('ASO-DIV: '))throw Error('Informe um título válido.');paths.push(await uploadImage(f.get('image'),area));if(f.get('after')?.size)paths.push(await uploadImage(f.get('after'),area));recordId=crypto.randomUUID();const data={id:recordId,area,title,description:String(f.get('description')).trim(),image_path:paths[0],after_path:paths[1]||null,published:f.get('published')==='on'};attempted=true;await mutateRecord('co_portal_gallery',area,null,data,'POST');saved=true;if(currentArea===area&&access){form.reset();status(st,'Imagens cadastradas.',true);viewVersion++;loadGallery()}}
 catch(err){let verified=!attempted;if(attempted&&access){try{const rows=await api(tablePath+'co_portal_gallery?select=id&id=eq.'+qs(recordId)+'&area=eq.'+qs(area),{auth:true});verified=true;saved=rows.length===1}catch{}}if(verified&&!saved&&paths.length){try{await removeMedia(paths)}catch{}}if(currentArea===area&&access){if(saved){form.reset();viewVersion++;loadGallery();status(st,'Imagens cadastradas.',true)}else status(st,err.message+(verified?'':' Atualize a galeria antes de tentar novamente.'))}}finally{formBusy(form,false)}
});
async function loadProfile(){
 const version=viewVersion,st=$('#profileStatus');status(st,'Carregando conteúdo...');
 try{const [profile,socials]=await Promise.all([api(tablePath+'co_portal_home_profile?select=*',{auth:true}),api(tablePath+'co_portal_socials?select=platform,url&order=platform',{auth:true})]);if(!access||routeName!=='site'||version!==viewVersion)return;if(profile.length!==1)throw Error('Não foi possível carregar a apresentação.');const form=$('#profileForm');for(const key of ['headline','intro','purpose','vision','values_text'])form.elements[key].value=profile[0][key];
 const list=$('#socialList');list.replaceChildren();for(const row of socials){const frm=el('form',undefined,'contact-row social-row'),label=el('label',socialNames[row.platform]||row.platform),input=el('input'),btn=el('button','Salvar','btn small primary');label.htmlFor='social-'+row.platform;input.id=label.htmlFor;input.type='url';input.placeholder='https://...';input.value=row.url||'';input.maxLength=400;btn.type='submit';frm.append(label,input,btn);list.append(frm);frm.addEventListener('submit',async e=>{e.preventDefault();btn.disabled=true;const msg=$('#socialStatus');try{let value=input.value.trim()||null;if(value&&new URL(value).protocol!=='https:')throw Error('Use um link HTTPS da rede social.');const r=await api(tablePath+'co_portal_socials?platform=eq.'+qs(row.platform),{method:'PATCH',data:{url:value},auth:true,prefer:'return=representation'});if(r.length!==1)throw Error('Não foi possível salvar. Confira o endereço oficial.');status(msg,'Link atualizado.',true)}catch(err){status(msg,err.message+' Confira se é o link oficial da rede.')}finally{btn.disabled=false}})}
 status(st,'',true)
 }catch(err){if(access&&routeName==='site'&&version===viewVersion)status(st,err.message)}
}
$('#profileForm').addEventListener('submit',async e=>{e.preventDefault();const form=e.target;formBusy(form,true);try{const f=new FormData(form),data={};for(const key of ['headline','intro','purpose','vision','values_text'])data[key]=String(f.get(key)).trim();const r=await api(tablePath+'co_portal_home_profile?singleton=eq.true',{method:'PATCH',data,auth:true,prefer:'return=representation'});if(r.length!==1)throw Error('Alteração não confirmada.');status($('#profileStatus'),'Apresentação publicada.',true)}catch(err){status($('#profileStatus'),err.message)}finally{formBusy(form,false)}});

const feedbackStates={pending:'Aguardando revisão',published:'Publicado',archived:'Arquivado'};
async function loadFeedback(){
 const area=currentArea,version=viewVersion,list=$('#feedbackList'),st=$('#feedbackStatus'),filter=$('#feedbackFilter').value;
 if(!area)return;empty(list,'Carregando avaliações...');status(st,'');
 try{
  const query=tablePath+'co_portal_feedback?select=id,area,display_name,rating,message,consent_to_publish,status,created_at&area=eq.'+qs(area)+(filter==='all'?'':'&status=eq.'+qs(filter))+'&order=created_at.desc&limit=200';
  const rows=await api(query,{auth:true});if(!visibleFor(area,version))return;
  list.replaceChildren();if(!rows.length){empty(list,'Nenhuma avaliação nesta categoria.');return}
  for(const row of rows){
   const {card,actions}=recordBase({title:row.display_name||'Cliente anônimo',description:row.message},'★'.repeat(row.rating)+'☆'.repeat(5-row.rating)+'  '+row.rating+'/5 · '+feedbackStates[row.status]+' · '+dateLabel(row.created_at.slice(0,10)));
   card.classList.add('feedback-admin-card');card.querySelector('.record-copy').append(el('p',row.consent_to_publish?'Cliente autorizou publicação.':'Feedback privado: publicação não autorizada.','feedback-consent-note'));
   const change=async next=>{actions.querySelectorAll('button').forEach(b=>b.disabled=true);try{await mutateRecord('co_portal_feedback',area,row.id,{status:next});if(access&&currentArea===area&&activeBusinessTab==='feedback'){viewVersion++;loadFeedback();status(st,next==='published'?'Avaliação publicada.':next==='archived'?'Avaliação arquivada.':'Avaliação devolvida para revisão.',true)}}catch(e){if(currentArea===area)status(st,e.message);actions.querySelectorAll('button').forEach(b=>b.disabled=false)}};
   if(row.consent_to_publish&&row.status!=='published')actions.append(buttonFor('Publicar avaliação',()=>change('published'),'btn small primary'));
   if(row.status==='published')actions.append(buttonFor('Retirar do site',()=>change('pending')));
   if(row.status!=='archived')actions.append(buttonFor('Arquivar',()=>change('archived')));
   if(row.status==='archived')actions.append(buttonFor('Reabrir revisão',()=>change('pending')));
   list.append(card)
  }
 }catch(e){if(visibleFor(area,version))empty(list,e.message)}
}
$('#feedbackFilter').addEventListener('change',()=>{if(currentArea&&activeBusinessTab==='feedback'){viewVersion++;loadFeedback()}});
