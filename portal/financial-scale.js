'use strict';
(()=>{
 const root=document.getElementById('financialScale');if(!root)return;
 const admin=root.dataset.role==='admin',config=window.SITE_CONFIG||{};
 const node=(tag,text,cls)=>{const el=document.createElement(tag);if(text!=null)el.textContent=text;if(cls)el.className=cls;return el};
 const money=n=>new Intl.NumberFormat('pt-BR',{style:'currency',currency:'BRL'}).format(n);
 const cents=n=>money(n/100),date=d=>d?new Date(d).toLocaleDateString('pt-BR'):'—';
 let epoch=0;
 async function call(action,data={},inputs){
  const token=admin?typeof access==='string'?access:null:await window.AutoSpaClub.restore();
  if(!token)throw Error('Entre na sua conta.');
  const res=await fetch(config.supabaseUrl+'/functions/v1/financial-scale',{method:'POST',headers:{apikey:config.supabasePublishableKey,Authorization:'Bearer '+token,'Content-Type':'application/json'},body:JSON.stringify({action,data,inputs}),cache:'no-store'});
  const j=await res.json().catch(()=>({}));if(!res.ok)throw Error(j.error||'Não foi possível concluir.');return j;
 }
 function button(label,fn,primary=false){const b=node('button',label,'btn '+(primary?'primary':'small'));b.type='button';b.onclick=fn;return b}
 const heading=node('h2','Estratégia de Escala Financeira');
 const intro=node('p',admin?'Simule cenários de faturamento, acompanhe assinaturas e registre os recebimentos confirmados.':'Compare jornadas de trabalho, organize seu orçamento e simule a evolução de aportes. Assinatura opcional: R$ 19,90 por mês.');
 const body=node('div',null,'scale-body'),notice=node('p',null,'scale-status');notice.setAttribute('role','status');
 const launch=button(admin?'Abrir simulador e assinaturas':'Acessar ferramenta',()=>open(),true);
 root.append(heading,intro,launch,notice,body);
 function reset(){epoch++;body.replaceChildren();notice.textContent='';launch.hidden=false}
 window.FinancialScale={reset};
 async function open(){
  const v=++epoch;launch.disabled=true;notice.textContent='Carregando...';body.replaceChildren();
  try{
   const s=await call('status');if(v!==epoch)return;launch.hidden=true;notice.textContent='';
   if(admin&&!s.administrator)throw Error('Acesso administrativo não autorizado.');
   if(!admin)renderAccess(s);
   if(s.active){const prefs=await call('preferences_load');if(v!==epoch)return;renderCalculator(prefs.settings|| (admin?s.defaults:{}),!!prefs.settings)}
   if(admin)await renderAdmin(v);
  }catch(e){if(v===epoch){notice.textContent=e.message;launch.hidden=false}}finally{launch.disabled=false}
 }
 function actionButton(label,action,data={}){const b=button(label,async()=>{b.disabled=true;try{await call(action,data);await open()}catch(e){notice.textContent=e.message;b.disabled=false}},true);return b}
 function renderAccess(s){
  const panel=node('div',null,'scale-surface'),badge=node('strong',s.active?'Assinatura ativa':s.pending?'Solicitação aguardando pagamento':'Assinatura opcional','scale-tag');
  panel.append(badge,node('h3',cents(s.price_cents)+' / mês'),node('p',s.active?'Acesso válido até '+date(s.active_until)+'.': 'O acesso é liberado após o pagamento confirmado pela equipe. Não há débito automático.'));
  if(s.pending){panel.append(node('p','Solicitação recebida. Entre em contato com o atendimento para combinar o pagamento. Não envie dados bancários ou comprovantes neste formulário.'),actionButton('Cancelar solicitação','cancel_request'))}
  else if(s.enabled)panel.append(actionButton(s.active?'Solicitar renovação':'Solicitar ativação','request'));
  else panel.append(node('p','Novas assinaturas temporariamente indisponíveis.'));
  if(s.active)panel.append(node('p','A renovação é opcional. Você conserva o acesso até a data de validade.','scale-caption'));
  body.append(panel);
 }
 const fields=[
 ['hours','Horas produtivas por dia',8,.25,24,.25],['hourly','Faturamento por hora (R$)',35,.01,100000,.01],
 ['target','Meta de faturamento acumulado (R$)',1000000,1,1e10,1],['netRate','Rentabilidade líquida hipotética (% ao mês)',0,-10,10,.01]
 ];
 function legacyCategories(d){
  if(Array.isArray(d.categories))return d.categories;
  const pct=(name,val,kind='expense',basePercent=100)=>({name,kind,mode:'percent',value:val,basePercent});
  const list=[];
  if(d.commission>0)list.push(pct('Comissões',d.commission,'expense',Number.isFinite(d.commissionable)?d.commissionable:100));
  if(d.pension>0)list.push(pct('Compromissos familiares',d.pension));
  if(d.tithe>0)list.push(pct('Doações',d.tithe));
  if(d.contribution>0)list.push(pct('Aporte',d.contribution,'investment'));
  if(d.operatingPercent>0)list.push(pct('Custos e taxas',d.operatingPercent));
  if(d.fixedCosts>0)list.push({name:'Custos fixos',kind:'expense',mode:'fixed',value:d.fixedCosts,basePercent:100});
  return list;
 }
 function renderCalculator(defaults={},saved=false){
  defaults=defaults||{};
  const section=node('div',null,'scale-surface'),form=node('form',null,'scale-form'),grid=node('div',null,'scale-fields'),results=node('div',null,'scale-results'),error=node('p',null,'scale-status');error.setAttribute('role','status');
  section.append(node('h3','Simulador de cenários'),node('p','Defina seu faturamento e crie as categorias que quiser. Os percentuais incidem sobre o faturamento bruto (ou sobre a parcela que você informar). Valores fixos são mensais.'));
  for(const [name,label,u,min,max,step] of fields){
   const l=node('label',label,'form-field'),input=node('input');Object.assign(input,{type:'number',name,min:String(min),max:String(max),step:String(step),value:String(typeof defaults[name]==='number'&&Number.isFinite(defaults[name])?defaults[name]:u),required:true});l.append(input);grid.append(l);
  }
  const categoryPanel=node('div',null,'scale-category-panel'),categoryList=node('div',null,'scale-category-list'),summary=node('p',null,'scale-category-summary'),empty=node('p','Nenhuma categoria definida. Adicione suas próprias despesas, reservas ou aportes.','scale-caption');
  summary.setAttribute('aria-live','polite');
  const state=node('p',saved?'Configuração pessoal carregada.':'Nenhuma configuração pessoal salva.','scale-caption');state.setAttribute('role','status');
  const items=[];let revision=0;
  function selectField(label,options,selected){
   const l=node('label',label,'form-field'),input=node('select');for(const [value,text] of options){const o=node('option',text);o.value=value;input.append(o)}input.value=selected;l.append(input);return {l,input};
  }
  function field(label,type,values){const l=node('label',label,'form-field'),input=node('input');Object.assign(input,{type,...values});l.append(input);return {l,input}}
  const add=button('+ Adicionar categoria',()=>appendCategory(),true);
  function updateSummary(){
   empty.hidden=items.length>0;add.disabled=items.length>=40;
   let percent=0,fixed=0;for(const r of items){const v=Number(r.value.value)||0;if(r.mode.value==='percent')percent+=v*(Number(r.base.value)||0)/100;else fixed+=v}
   summary.textContent=items.length+' categoria(s) · '+percent.toLocaleString('pt-BR',{maximumFractionDigits:2})+'% do bruto + '+money(fixed)+' por mês';
   summary.classList.toggle('scale-negative',percent>100);
  }
  function changed(){revision++;results.replaceChildren();error.textContent='';state.textContent='Alterações ainda não salvas.';updateSummary()}
  function appendCategory(c={name:'',kind:'expense',mode:'percent',value:0,basePercent:100},focus=true){
   if(items.length>=40)return;
   const row=node('div',null,'scale-category-row');
   const name=field('Nome da categoria','text',{value:c.name||'',maxLength:64,required:true,placeholder:'Ex.: aluguel, comissão, reserva'});
   const kind=selectField('Finalidade',[['expense','Despesa / reserva'],['investment','Aporte para projeção']],c.kind||'expense');
   const mode=selectField('Forma de cálculo',[['percent','Percentual (%)'],['fixed','Valor fixo (R$)']],c.mode||'percent');
   const value=field('Valor','number',{min:'0',step:'.01',value:String(c.value??0),required:true});
   const base=field('Parcela do faturamento (%)','number',{min:'0',max:'100',step:'.01',value:String(c.basePercent??100),required:true});
   const r={row,name:name.input,kind:kind.input,mode:mode.input,value:value.input,base:base.input};
   function adjust(){const percent=r.mode.value==='percent';r.value.max=percent?'100':'100000000';value.l.firstChild.textContent=percent?'Percentual (%)':'Valor mensal (R$)';base.l.hidden=!percent;base.input.disabled=!percent}
   const remove=button('Remover',()=>{items.splice(items.indexOf(r),1);row.remove();changed()});
   row.append(name.l,kind.l,mode.l,value.l,base.l,remove);items.push(r);categoryList.append(row);adjust();
   mode.input.addEventListener('change',()=>{adjust();changed()});
   if(focus){changed();name.input.focus()}else updateSummary();
  }
  function inputs(){
   const base=Object.fromEntries(fields.map(([name])=>[name,form.elements[name].valueAsNumber]));
   return {...base,categories:items.map(r=>({name:r.name.value.trim(),kind:r.kind.value,mode:r.mode.value,value:r.value.valueAsNumber,basePercent:r.mode.value==='percent'?r.base.valueAsNumber:100}))};
  }
  categoryPanel.append(node('h4','Minhas categorias'),node('p','Você define os nomes e os valores. Marque como aporte somente o que deseja incluir na projeção de patrimônio.'),categoryList,empty,add,summary);
  legacyCategories(defaults).slice(0,40).forEach(c=>appendCategory(c,false));updateSummary();
  const actions=node('div',null,'scale-actions'),calc=node('button','Comparar escalas','btn primary');calc.type='submit';
  const save=button('Salvar minhas configurações',async()=>{if(!form.reportValidity())return;const v=epoch,rev=revision;save.disabled=true;try{const data=inputs();await call('preferences_save',{},data);if(v===epoch){state.textContent=rev===revision?'Configuração salva somente na sua conta.':'Versão anterior salva. Há alterações ainda não salvas.';clear.hidden=false}}catch(e){if(v===epoch)error.textContent=e.message}finally{save.disabled=false}});
  const clear=button('Apagar configuração salva',async()=>{if(!confirm('Apagar sua configuração salva? As categorias atuais serão substituídas pela configuração inicial.'))return;clear.disabled=true;try{await call('preferences_delete');await open()}catch(e){error.textContent=e.message;clear.disabled=false}});
  clear.hidden=!saved;actions.append(calc,save,clear);form.append(grid,categoryPanel,actions,state,error);
  form.addEventListener('input',changed);
  form.onsubmit=async e=>{e.preventDefault();const v=epoch,rev=revision;calc.disabled=true;error.textContent='Calculando...';results.replaceChildren();try{
   const data=await call('calculate',{},inputs());if(v!==epoch||rev!==revision)return;
   renderResults(results,data);error.textContent='';
  }catch(e){if(v===epoch)error.textContent=e.message}finally{calc.disabled=false}};
  section.append(form,results,node('p','Projeção educacional, não promessa de rendimento ou recomendação de investimento. Juros, taxas, inflação e resultados reais podem mudar. Nenhuma aplicação é realizada. Apenas ao clicar em salvar os parâmetros ficam armazenados privadamente na sua conta; os resultados não são gravados.','scale-caption'));
  body.append(section);
 }
 function renderResults(root,d){
  const cards=node('div',null,'scale-cards');
  for(const r of d.rows){
   const c=node('article',null,'scale-metric');c.append(node('span',r.days===7?'7 dias por semana':r.days===6?'6×1':'5×2'),node('strong',money(r.remaining),r.remaining<0?'scale-negative':''),node('small','Saldo mensal após suas categorias'));cards.append(c);
  }
  const wrap=node('div',null,'table-wrap'),table=node('table',null,'scale-table'),head=node('thead'),headRow=node('tr');
  for(const x of ['Indicador','7 dias','6×1','5×2'])headRow.append(node('th',x));head.append(headRow);table.append(head);
  const tbody=node('tbody'),addRow=(label,get,kind='money')=>{const tr=node('tr');tr.append(node('th',label));for(const r of d.rows){const val=get(r);tr.append(node('td',val===null?'Fora do horizonte':kind==='months'?(val/12).toLocaleString('pt-BR',{maximumFractionDigits:1})+' anos':money(val),kind==='balance'&&val<0?'scale-negative':''))}tbody.append(tr)};
  addRow('Faturamento bruto',r=>r.gross);
  d.categories.forEach((c,i)=>addRow(c.name+(c.kind==='investment'?' · aporte':''),r=>r.allocations[i]));
  addRow('Total destinado às categorias',r=>r.totalAllocated);
  addRow('Saldo mensal',r=>r.remaining,'balance');
  addRow('Tempo até meta de faturamento',r=>r.months,'months');
  const hasInvestment=d.categories.some(c=>c.kind==='investment');
  if(hasInvestment){addRow('Total de aportes por mês',r=>r.contribution);addRow('Total aportado até a meta',r=>r.totalContributed);addRow('Saldo projetado',r=>r.projected);addRow('Rendimento hipotético',r=>r.interest)}
  table.append(tbody);wrap.append(table);
  root.append(node('h3','Comparação mensal'),cards,node('p','Faturamento por dia: '+money(d.daily)+' · Dias produtivos para a meta: '+Math.ceil(d.workdays).toLocaleString('pt-BR')),wrap,node('p','Média de 365,25 dias/ano; faturamento constante e aportes no fim de cada mês. Projeção final proporcional ao último mês, limitada a 100 anos. Aporte só é viável quando o orçamento comporta as despesas.','scale-caption'));
  if(d.rows.some(r=>r.remaining<0))root.append(node('p','Atenção: suas categorias ultrapassam o faturamento em pelo menos um cenário. O saldo negativo é mantido para facilitar a comparação.','scale-negative'));
 }
 async function renderAdmin(v){
  const d=await call('admin_list');if(v!==epoch)return;
  const panel=node('div',null,'scale-surface');panel.append(node('h3','Assinaturas da ferramenta'));
  const cards=node('div',null,'scale-cards');
  for(const [label,n] of [['Ativas',d.active_count],['Solicitações pendentes',d.pending_count],['Recebimentos registrados',cents(d.paid_cents)]]){const c=node('div',null,'scale-metric');c.append(node('span',label),node('strong',String(n)));cards.append(c)}
  panel.append(cards,node('p','Preço mensal: '+cents(d.price_cents)+'. Registre apenas pagamentos recebidos. O valor entra no caixa configurado do negócio e libera um mês de acesso; não há cobrança automática.'));
  if(!d.members.length)panel.append(node('p','Nenhuma solicitação registrada.'));
  for(const m of d.members){const card=node('article',null,'scale-member');card.append(node('strong',m.email),node('p',(m.active?'Ativa até '+date(m.active_until):'Sem acesso ativo')+(m.requested_at?' · Solicitação em '+date(m.requested_at):'')));
    if(m.requested_at){
     const form=node('form',null,'scale-fields'),ref=node('input'),method=node('select'),check=node('input'),label=node('label','Referência única do recebimento','form-field'),selectLabel=node('label','Forma de pagamento','form-field'),checkLabel=node('label',null,'check-field');
     Object.assign(ref,{required:true,minLength:8,maxLength:100,placeholder:'Identificador do comprovante'});label.append(ref);
     for(const [val,name] of [['pix','Pix'],['dinheiro','Dinheiro'],['credito','Crédito'],['debito','Débito'],['transferencia','Transferência'],['outro','Outro']]){const o=node('option',name);o.value=val;method.append(o)}selectLabel.append(method);
     check.type='checkbox';check.required=true;checkLabel.append(check,document.createTextNode(' Confirmo que recebi '+cents(d.price_cents)+'.'));
     const submit=node('button','Confirmar recebimento','btn primary');submit.type='submit';form.append(label,selectLabel,checkLabel,submit);
     form.onsubmit=async e=>{e.preventDefault();if(!confirm('Registrar a entrada de '+cents(d.price_cents)+' e liberar um mês de acesso para esta conta?'))return;submit.disabled=true;try{await call('admin_confirm',{user_id:m.user_id,reference:ref.value.trim(),method:method.value,amount_cents:d.price_cents,received:check.checked});await open()}catch(e){notice.textContent=e.message;submit.disabled=false}};
     card.append(form)
    }panel.append(card)
  }body.append(panel);
 }
})();
