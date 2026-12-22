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
   if(s.active)renderCalculator(admin?s.defaults:{});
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
 ['hours','Horas produtivas por dia',8,.25,24,.25],['hourly','Faturamento por hora (R$)',35,.01,100000,.01],['target','Meta de faturamento acumulado (R$)',1000000,1,1e10,1],
 ['commission','Comissão de aquisição (%)',0,0,100,.1],['commissionable','Faturamento sujeito à comissão (%)',0,0,100,.1],
 ['pension','Reserva para pensão (%)',0,0,100,.1],['tithe','Dízimo / doações (%)',0,0,100,.1],['contribution','Aporte mensal (% do faturamento)',0,0,100,.1],
 ['operatingPercent','Custos, impostos e taxas (%)',0,0,100,.1],['fixedCosts','Custos fixos e comissões recorrentes (R$/mês)',0,0,1e8,.01],['netRate','Rentabilidade líquida hipotética (% ao mês)',0,-10,10,.01]
 ];
 function renderCalculator(defaults={}){
  const section=node('div',null,'scale-surface'),form=node('form',null,'scale-form'),grid=node('div',null,'scale-fields'),results=node('div',null,'scale-results'),error=node('p',null,'scale-status');error.setAttribute('role','status');
  section.append(node('h3','Simulador de cenários'),node('p','Defina seus valores. Os percentuais de reserva e aporte incidem sobre o faturamento bruto informado; a comissão incide apenas sobre a parcela comissionável. Não representa a base legal de pensão ou tributação. Use custos reais.'));
  for(const [name,label,u,min,max,step] of fields){
   const l=node('label',label,'form-field'),input=node('input');Object.assign(input,{type:'number',name,min:String(min),max:String(max),step:String(step),value:String(typeof defaults[name]==='number'&&Number.isFinite(defaults[name])?defaults[name]:u),required:true});l.append(input);grid.append(l);
  }
  const calc=node('button','Comparar escalas','btn primary');calc.type='submit';form.append(grid,calc,error);
  form.onsubmit=async e=>{e.preventDefault();const v=epoch;calc.disabled=true;error.textContent='Calculando...';results.replaceChildren();try{
   const inputs=Object.fromEntries(fields.map(([name])=>[name,form.elements[name].valueAsNumber]));const data=await call('calculate',{},inputs);if(v!==epoch)return;
   renderResults(results,data);error.textContent='';
  }catch(e){if(v===epoch)error.textContent=e.message}finally{calc.disabled=false}};
  section.append(form,results,node('p','Projeção educacional, não promessa de rendimento ou recomendação de investimento. Juros, taxas, inflação e resultados reais podem mudar. Nenhum aporte ou aplicação é realizado pela ferramenta. Os dados da simulação não são gravados no servidor.','scale-caption'));
  body.append(section);
 }
 function renderResults(root,d){
  const cards=node('div',null,'scale-cards');
  for(const r of d.rows){
   const c=node('article',null,'scale-metric');c.append(node('span',r.days===7?'7 dias por semana':r.days===6?'6×1':'5×2'),node('strong',money(r.remaining),r.remaining<0?'scale-negative':''),node('small','Saldo mensal para despesas básicas'));cards.append(c);
  }
  const wrap=node('div',null,'table-wrap'),table=node('table',null,'scale-table'),head=node('thead'),headRow=node('tr');
  for(const x of ['Indicador','7 dias','6×1','5×2'])headRow.append(node('th',x));head.append(headRow);table.append(head);
  const tbody=node('tbody');
  const rows=[['Faturamento bruto','gross'],['Comissões de aquisição','commission'],['Pensão (reserva)','pension'],['Dízimo / doações','tithe'],['Aporte planejado','contribution'],['Custos e taxas','operating'],['Saldo mensal','remaining'],['Tempo até meta','months'],['Total aportado','totalContributed'],['Saldo projetado','projected'],['Rendimento hipotético','interest']];
  for(const [label,key] of rows){const tr=node('tr');tr.append(node('th',label));for(const r of d.rows){const val=r[key];tr.append(node('td',val===null?'Fora do horizonte':key==='months'?(val/12).toLocaleString('pt-BR',{maximumFractionDigits:1})+' anos':money(val),key==='remaining'&&val<0?'scale-negative':''))}tbody.append(tr)}
  table.append(tbody);wrap.append(table);
  root.append(node('h3','Comparação mensal'),cards,node('p','Faturamento por dia: '+money(d.daily)+' · Dias produtivos para a meta: '+Math.ceil(d.workdays).toLocaleString('pt-BR')),wrap,node('p','Média de 365,25 dias/ano; faturamento constante e aportes no fim de cada mês. Projeção final proporcional ao último mês, limitada a 100 anos. Aporte só é viável quando o orçamento comporta as despesas.','scale-caption'));
  if(d.rows.some(r=>r.remaining<0))root.append(node('p','Atenção: os compromissos ultrapassam o faturamento em pelo menos um cenário. Ajuste os custos e percentuais antes de considerar aportes.','scale-negative'));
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
