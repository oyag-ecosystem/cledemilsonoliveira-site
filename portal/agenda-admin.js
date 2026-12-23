'use strict';
const aspaSlotMinute=s=>s>=0&&s<=3?420+Number(s)*150:Number(s)*10;const aspaSlotClock=m=>String(Math.floor(m/60)).padStart(2,'0')+':'+String(m%60).padStart(2,'0');const aspaSlotLabel=s=>aspaSlotClock(aspaSlotMinute(s))+' – '+aspaSlotClock(aspaSlotMinute(s)+150);
const aspaPaymentNames={pending:'Pagamento pendente',paid:'Pago',refunded:'Estornado'};
const aspaStateNames={held:'Aguardando pagamento',reserved:'Reservado',completed:'Concluído',blocked:'Bloqueado',hold:'Aguardando pagamento',active:'Confirmado',expired:'Prazo expirado',cancelled:'Cancelado',review:'Pagamento em revisão'};
let aspaOrderReferrals={},aspaOrderLinks=null,aspaVersion=0,aspaServices=[],aspaKey=false,aspaOnline=false,aspaManualPending=null,aspaDialogAction=null;
const ag=id=>document.getElementById(id);
const agDayPlus=(day,n)=>{const v=new Date(day+'T12:00:00Z');v.setUTCDate(v.getUTCDate()+n);return v.toISOString().slice(0,10)};
const aspaShown=()=>access&&currentArea==='auto_spa'&&activeBusinessTab==='agenda'&&!ag('pane-agenda').hidden;
async function agendaApi(action,data={}){
 if(!access)throw Error('Entre novamente na Central.');
 const r=await fetch(url+'/functions/v1/auto-spa-agenda',{method:'POST',headers:{apikey:apiKey,Authorization:'Bearer '+access,'Content-Type':'application/json'},body:JSON.stringify({action,...data}),cache:'no-store'});
 const b=await r.json().catch(()=>({}));if(r.status===401){endSession('Sua sessão expirou. Entre novamente.');throw Error('Sessão expirada.')}
 if(!r.ok)throw Error(b.error||'Não foi possível concluir a operação.');return b;
}
function clearAgenda(){
 aspaVersion++;aspaServices=[];aspaOrderReferrals={};aspaOrderLinks=null;aspaManualPending=null;aspaDialogAction=null;
 for(const id of ['agendaReminders','agendaTimeline','agendaMetrics','agendaClubSummary','agendaClubMembers','agendaLoyaltyVouchers','agendaPartners','agendaPayments','agendaReview','agendaServiceRules','agendaManualDates','agendaActionFields'])ag(id)?.replaceChildren();
 ag('agendaManualForm')?.reset();ag('agendaManualService')?.replaceChildren();ag('agendaDay').value='';
 if(ag('agendaActionDialog')?.open)ag('agendaActionDialog').close();
}
function agendaButtons(items){const row=el('div',undefined,'record-actions');items.forEach(([label,fn,cls])=>row.append(buttonFor(label,fn,cls||'btn small')));return row}
function agendaOrderDetails(o){return [o.customer_name,o.vehicle+(o.plate?' · Placa '+o.plate:''),o.phone?'WhatsApp: +'+o.phone:'',o.service_title+' · '+money(o.amount_cents),Number(o.headlight_addon_cents)>0?'Adicional: Polimento de faróis · '+money(o.headlight_addon_cents):'',(o.source==='online'?'Online':'Presencial')+' · '+aspaPaymentNames[o.payment_state]].filter(Boolean)}
function agendaOptions(select,values){select.replaceChildren(...values.map(([value,label])=>{const o=el('option',label);o.value=value;return o}))}
function agLabeled(type,name,label,value,opts){
 const l=el('label',label,'form-field');let input;
 if(opts){input=el('select');agendaOptions(input,opts)}else{input=el('input');input.type=type||'text'}
 input.name=name;input.required=true;if(value!==undefined)input.value=value;l.append(input);return l;
}
function agendaSlotFields(container,n,initial=ag('agendaDay').value||today(),slot=null,moving=null){
 container.replaceChildren();
 for(let i=0;i<n;i++){
  const row=el('div',undefined,'field-grid agenda-manual-dates'),date=agLabeled('date','day'+i,n>1?'Data '+(i+1):'Data',i===0?initial:''),di=date.querySelector('input');di.min=today();di.max=agDayPlus(today(),60);
  const time=agLabeled(null,'slot'+i,'Horário de início','',[['','Consultando...']]),sel=time.querySelector('select');row.append(date,time);container.append(row);
  const refresh=async preferred=>{
   const day=di.value;agendaOptions(sel,[['','Consultando...']]);sel.disabled=true;
   if(!day){agendaOptions(sel,[['','Escolha uma data']]);sel.disabled=false;return}
   try{
    const result=await agendaApi('slots',{day});if(di.value!==day)return;
    let choices=result.filter(v=>v.free);
    if(moving&&day===moving.day){
     const data=await agendaApi('admin_day',{day});if(di.value!==day)return;
     const start=aspaSlotMinute(moving.slot);
     choices=result.filter(v=>v.free||(Math.abs(aspaSlotMinute(v.slot)-start)<150&&new Date(day+'T'+aspaSlotClock(aspaSlotMinute(v.slot))+':00-03:00')>new Date()&&!data.slots.some(x=>x.id!==moving.id&&Math.abs(aspaSlotMinute(x.slot)-aspaSlotMinute(v.slot))<150)));
    }
    agendaOptions(sel,[['',choices.length?'Selecione um horário':'Sem horários disponíveis'],...choices.map(v=>[String(v.slot),aspaSlotLabel(v.slot)])]);
    if(preferred!=null){const found=choices.find(v=>aspaSlotMinute(v.slot)===aspaSlotMinute(preferred));if(found)sel.value=String(found.slot)}
   }catch(e){if(di.value===day)agendaOptions(sel,[['','Não foi possível consultar horários']])}
   finally{if(di.value===day)sel.disabled=false}
  };di.addEventListener('change',()=>refresh(null));refresh(slot);
 }
}
function agendaReadSlots(form,n){return Array.from({length:n},(_,i)=>{const day=form.elements['day'+i]?.value,sel=form.elements['slot'+i];if(!day||!sel||sel.disabled||sel.value==='')throw Error('Escolha todos os horários disponíveis.');return {day,slot:Number(sel.value)}})}
function setupManual(preserve=false){
 const form=ag('agendaManualForm'),select=ag('agendaManualService'),old=select.value,service=aspaServices.find(s=>s.id===old);
 if(!preserve||!select.options.length){agendaOptions(select,aspaServices.map(s=>[s.id,s.title]));if(service)select.value=old;updateManualService()}
}
function updateManualService(){const s=aspaServices.find(r=>r.id===ag('agendaManualService').value),form=ag('agendaManualForm');if(!s)return;
 ag('agendaManualPlateField').hidden=false;form.elements.plate.required=true;form.elements.plate.disabled=false;form.elements.amount.value=s.price_cents==null?'':decimal(s.price_cents);agendaSlotFields(ag('agendaManualDates'),s.visits,ag('agendaDay').value<today()?today():ag('agendaDay').value||today());
}
ag('agendaManualService').addEventListener('change',updateManualService);
ag('agendaManualForm').addEventListener('submit',async e=>{
 e.preventDefault();if(!aspaShown())return;
 const form=e.target,s=aspaServices.find(x=>x.id===form.elements.service_id.value),st=ag('agendaManualStatus');
 formBusy(form,true);
 try{if(!s)throw Error('Cadastre um serviço antes de reservar.');
  const f=new FormData(form),data={service_id:s.id,amount_cents:cents(f.get('amount')),customer_name:String(f.get('customer_name')).trim(),phone:String(f.get('phone')),vehicle:String(f.get('vehicle')).trim(),plate:String(f.get('plate')||'').trim().toUpperCase(),slots:agendaReadSlots(form,s.visits)};
  const sig=JSON.stringify(data);if(!aspaManualPending||aspaManualPending.sig!==sig)aspaManualPending={sig,id:crypto.randomUUID(),token:crypto.randomUUID()};
  await agendaApi('manual',{...data,id:aspaManualPending.id,token:aspaManualPending.token});
  aspaManualPending=null;if(!aspaShown())return;ag('agendaDay').value=data.slots[0].day;form.reset();updateManualService();status(st,'Atendimento reservado. O pagamento está pendente.',true);await loadAgenda(true);
 }catch(err){if(aspaShown())status(st,err.message)}finally{formBusy(form,false)}
});
function agendaDialog(title,description,fields,action,button='Confirmar'){
 ag('agendaActionTitle').textContent=title;ag('agendaActionDescription').textContent=description;ag('agendaActionFields').replaceChildren(...fields);ag('agendaActionSave').textContent=button;
 status(ag('agendaActionError'),'');aspaDialogAction=action;ag('agendaActionDialog').showModal();
}
ag('agendaActionClose').addEventListener('click',()=>ag('agendaActionDialog').close());
ag('agendaActionForm').addEventListener('submit',async e=>{
 e.preventDefault();if(!aspaShown()||!aspaDialogAction)return;const f=new FormData(e.target),btn=ag('agendaActionSave');btn.disabled=true;
 try{const outcome=await aspaDialogAction(f,e.target);if(outcome&&outcome.paid===false&&!outcome.refunded)throw Error('A InfinitePay ainda não confirmou esse pagamento.');if(ag('agendaActionDialog').open)ag('agendaActionDialog').close();if(aspaShown()){await loadAgenda(true);status(ag('agendaStatus'),'Operação concluída.',true)}}
 catch(err){status(ag('agendaActionError'),err.message)}finally{btn.disabled=false}
});
function confirmAgenda(title,message,action,data,label='Confirmar'){agendaDialog(title,message,[],()=>agendaApi(action,data),label)}
function receiveOrder(o){agendaDialog('Registrar pagamento',o.customer_name+' · '+o.service_title+' · '+money(o.amount_cents)+'. Confirme somente após receber o valor.',[agLabeled(null,'method','Forma de pagamento','pix',Object.entries(methodNames))],f=>agendaApi('pay',{id:o.id,method:f.get('method')}),'Registrar entrada')}
function refundOrder(o){agendaDialog('Registrar estorno já realizado','Não devolve valores ao cliente. Faça o reembolso integral pela InfinitePay ou pelo meio original antes de confirmar.',[(()=>{const l=el('label','Confirmo que o valor integral já foi devolvido.','check-field');const c=el('input');c.type='checkbox';c.required=true;c.name='refunded';l.prepend(c);return l})()],f=>{if(!f.has('refunded'))throw Error('Confirme a devolução realizada.');return agendaApi('refund',{id:o.id})},'Registrar estorno')}
function moveSlot(s){const wrap=el('div');agendaSlotFields(wrap,1,s.day<today()?today():s.day,s.slot,s);agendaDialog('Remarcar atendimento','Escolha um novo horário disponível. O pagamento original permanece vinculado.',[wrap],(f,form)=>{const [v]=agendaReadSlots(form,1);return agendaApi('move',{slot_id:s.id,...v})},'Salvar novo horário')}
function recoverOrder(o){const wrap=el('div');agendaSlotFields(wrap,o.visits,today());agendaDialog('Vincular pagamento à nova reserva','Escolha novos horários para este pedido já pago. Nenhuma nova entrada será registrada.',[wrap],(f,form)=>agendaApi('recover',{id:o.id,slots:agendaReadSlots(form,o.visits)}),'Reservar horários')}
function verifyOrder(o){agendaDialog('Conferir pagamento InfinitePay','Informe o identificador da transação e o código da cobrança disponíveis no retorno/comprovante da InfinitePay. A aprovação é consultada na operadora.',[agLabeled('text','transaction','Transaction NSU',o.provider_transaction||o.reconciliation?.transaction_nsu||''),agLabeled('text','slug','Slug da cobrança',o.provider_slug||o.reconciliation?.invoice_slug||'')],f=>agendaApi('admin_verify',{id:o.id,transaction:String(f.get('transaction')).trim(),slug:String(f.get('slug')).trim()}),'Conferir pagamento')}
function openManual(slot){if(!aspaServices.length)return;const day=ag('agendaDay').value;if(day<today()){status(ag('agendaStatus'),'Selecione hoje ou uma data futura.');return}agendaSlotFields(ag('agendaManualDates'),aspaServices.find(s=>s.id===ag('agendaManualService').value)?.visits||1,day,slot);ag('agendaManualForm').scrollIntoView({behavior:'smooth',block:'center'});ag('agendaManualForm').elements.customer_name.focus()}
function blockSlot(slot){const l=agLabeled('text','reason','Motivo (opcional)','');l.querySelector('input').required=false;l.querySelector('input').maxLength=160;agendaDialog('Bloquear horário','O horário ficará indisponível no site e na agenda manual.',[l],f=>agendaApi('block',{day:ag('agendaDay').value,slot,reason:String(f.get('reason')||'')}),'Bloquear')}
function aspaLinkState(o){return aspaOrderLinks&&Object.hasOwn(aspaOrderLinks,o.id)&&typeof aspaOrderLinks[o.id]==='boolean'?aspaOrderLinks[o.id]:null}
function aspaLinkStatus(o){const linked=aspaLinkState(o);return el('p',linked===true?'Conta do cliente vinculada':linked===false?'Cliente sem conta vinculada':'Status da conta indisponível','agenda-account-status '+(linked===true?'is-linked':linked===false?'is-unlinked':'is-unknown'))}
function linkClubOrder(o){agendaDialog('Vincular à conta do cliente','Confira a identidade e solicite o código de vinculação exibido no portal do cliente. Para compras online sem login, o e-mail confirmado da conta deve ser o mesmo da compra, e o pagamento deve estar confirmado. O vínculo é permanente; não confirma pagamento nem libera comissão por si só.',[agLabeled('text','member_code','Código de vinculação do cliente','')],f=>agendaApi('club_admin_link',{id:o.id,member_code:String(f.get('member_code')).trim()}),'Vincular à conta')}
function partnerMonth(d){return String(d).slice(0,7).split('-').reverse().join('/')}
function pixConfirmField(name,label){const l=el('label',label,'check-field'),c=el('input');c.type='checkbox';c.name=name;c.required=true;l.prepend(c);return l}
function renderPartners(data){const list=ag('agendaPartners');list.replaceChildren();if(!data?.partners?.length){list.append(el('p','Nenhum parceiro cadastrado.','muted'));return}for(const p of data.partners){const card=el('article',undefined,'manager-record');card.append(el('h3',p.name+' · Parceiro'),el('p',p.pix_configured?'Chave Pix cadastrada':'Aguardando chave Pix aleatória','agenda-help'));const init=p.initial||{},ir=el('div',undefined,'record-copy');ir.append(el('strong','Comissão inicial de 12,5% · '+(init.confirmed||0)+' clientes elegíveis'),el('p','Conquistado: '+money(init.earned_cents||0)+' · Disponível: '+money(init.available_cents||0)+' · Pago: '+money(init.paid_cents||0),'agenda-help'));if(Number(init.adjustment_cents)>0)ir.append(el('p','Estorno posterior: conferir bônus inicial.','agenda-help'));if(Number(init.available_cents)>0&&p.pix_configured&&!p.prepared)ir.append(agendaButtons([['Preparar próxima comissão',()=>confirmAgenda('Preparar comissão inicial','Reserva a comissão individual de um novo cliente. Confira o valor preparado antes de transferir. Não envia dinheiro.','club_admin_prepare_pix',{member_code:p.code,reward_kind:'initial'},'Preparar Pix'),'btn small primary']]));card.append(ir);for(const c of p.cycles){const row=el('div',undefined,'record-copy');row.append(el('strong',partnerMonth(c.cycle)+' · '+c.confirmed+' renovação(ões) paga(s)'),el('p','Conquistado: '+money(c.earned_cents)+' · Disponível: '+money(c.available_cents)+' · Em preparo: '+money(c.prepared_cents)+' · Pago: '+money(c.paid_cents),'agenda-help'));if(Number(c.adjustment_cents)>0)row.append(el('p','Atenção: estorno posterior. Confira antes de enviar o Pix.','agenda-help'));if(Number(c.available_cents)>0&&p.pix_configured&&!p.prepared)row.append(agendaButtons([['Preparar próximo grupo',()=>confirmAgenda('Preparar comissão de renovações','Reserva a comissão proporcional de quatro assinantes. Confira o valor preparado antes de transferir. Ainda não envia dinheiro.','club_admin_prepare_pix',{member_code:p.code,cycle:c.cycle,reward_kind:'renewal'},'Preparar Pix'),'btn small primary']]));card.append(row)}if(p.prepared){const x=p.prepared,pr=el('div',undefined,'record-copy'),cycle=x.reward_kind==='initial'?init:p.cycles.find(c=>c.cycle===x.cycle);pr.append(el('h3','Pix preparado · '+money(x.amount_cents)),el('p',(x.reward_kind==='initial'?'Bônus novos clientes':'Renovações '+partnerMonth(x.cycle))+' · Chave aleatória: '+x.key,'agenda-help'),el('p','Confira o titular no seu banco antes de transferir. Não transfira duas vezes.','agenda-help'));if(Number(cycle?.adjustment_cents)>0)pr.append(el('p','Estorno detectado: se ainda não enviou, cancele o preparo e revise.','agenda-help'));pr.append(agendaButtons([['Copiar chave',async()=>{try{await navigator.clipboard.writeText(x.key);status(ag('agendaStatus'),'Chave copiada.',true)}catch{status(ag('agendaStatus'),'Copie a chave exibida no cartão.')} }],['Registrar Pix enviado',()=>agendaDialog('Registrar Pix enviado','Registra no caixa uma saída de '+money(x.amount_cents)+'. Só confirme se o Pix já foi enviado para o titular correto.',[agLabeled('text','bank_reference','Identificador End-to-End do Pix (32 caracteres)',''),pixConfirmField('sent','Confirmo que a transferência foi efetuada.')],f=>agendaApi('club_admin_record_pix',{id:x.id,bank_reference:String(f.get('bank_reference')).trim(),sent:f.has('sent')}),'Registrar saída'),'btn small primary'],['Cancelar preparo',()=>agendaDialog('Cancelar preparo','Use somente se nenhum dinheiro foi transferido.',[pixConfirmField('not_sent','Confirmo que o Pix não foi enviado.')],f=>agendaApi('club_admin_cancel_pix',{id:x.id,not_sent:f.has('not_sent')}),'Cancelar preparo')]]));card.append(pr)}if(p.history.length){card.append(el('h4','Pix registrados'));for(const x of p.history)card.append(el('p',(x.reward_kind==='initial'?'Bônus inicial':partnerMonth(x.cycle)+' · Renovações')+' · '+money(x.amount_cents)+' · '+x.bank_reference,'agenda-help'))}list.append(card)}}
function loyaltySchedule(v){const wrap=el('div');agendaSlotFields(wrap,1,today());agendaDialog('Definir data do polimento e cristalização','O horário será reservado exclusivamente pela equipe, sem cobrança. Combine a data com o cliente.',[wrap],(f,form)=>agendaApi('club_admin_loyalty_schedule',{id:v.id,...agendaReadSlots(form,1)[0]}),'Confirmar data')}
function loyaltyActions(v){if(v.state==='available'&&v.valid)return [['Definir data',()=>loyaltySchedule(v),'btn small primary']];if(v.state==='scheduled')return [...(v.valid?[['Concluir serviço',()=>confirmAgenda('Concluir voucher','Confirme somente após a realização do polimento e cristalização.','club_admin_loyalty_complete',{id:v.id},'Concluir'),'btn small primary']]:[]),['Desmarcar',()=>confirmAgenda('Desmarcar voucher','Libera o horário; o voucher volta a aguardar uma nova data.','club_admin_loyalty_cancel',{id:v.id},'Desmarcar')]];return []}
function renderLoyalty(data){const list=ag('agendaLoyaltyVouchers');list.replaceChildren();if(!data?.loyalty){list.append(el('p','Fidelidade temporariamente indisponível.','muted'));return}const vouchers=data.loyalty.vouchers||[];if(!vouchers.length)list.append(el('p','Nenhum voucher conquistado ainda.','muted'));for(const v of vouchers){const card=el('article',undefined,'manager-record');card.append(el('h3',v.name+' · Polimento e cristalização'),el('p',(v.plan==='fortnightly'?'Quinzenal · ':'Mensal · ')+'Ciclo '+partnerMonth(v.period_start)+' a '+partnerMonth(v.period_end)+' · '+(!v.valid?'Em revisão de pagamento':v.state==='used'?'Utilizado':v.state==='scheduled'?'Agendado':'Aguardando definição da data'),'agenda-help'));if(v.day)card.append(el('p',v.day.split('-').reverse().join('/')+' · '+aspaSlotLabel(v.slot)+' · R$ 0,00','agenda-help'));const items=loyaltyActions(v);if(items.length)card.append(agendaButtons(items));list.append(card)}}
function renderClub(data){const summary=ag('agendaClubSummary'),list=ag('agendaClubMembers');summary.replaceChildren();list.replaceChildren();renderPartners(data);renderLoyalty(data);if(!data){list.append(el('p','Club temporariamente indisponível.','muted'));return}for(const [label,n] of [['Contas',data.members],['Indicações confirmadas',data.confirmed],['Aguardando pagamento',data.pending]]){const card=el('article',undefined,'metric-card');card.append(el('span',label),el('strong',String(n)));summary.append(card)}if(!data.member_rows.length)list.append(el('p','Nenhum cliente Club registrado.','muted'));for(const m of data.member_rows){const card=el('article',undefined,'manager-record');card.append(el('h3',m.name),el('p','Código: '+m.code,'agenda-help'),el('p',m.mode==='partner'?m.confirmed+' indicações confirmadas · Parceiro Pix':m.confirmed+' indicações confirmadas · '+Math.floor(m.confirmed/4)+' bônus conquistados · '+m.used+' agendados/utilizados · '+Math.max(0,Math.floor(m.confirmed/4)-m.used)+' disponíveis','agenda-help'));if(m.referred_by)card.append(el('p','Indicado por '+m.referred_by,'agenda-help'));list.append(card)}}
function renderTimeline(data){
 const list=ag('agendaTimeline');list.replaceChildren();const clubSlots=new Map((data.club?.bonuses||[]).map(b=>[b.slot_id,b]));const loyaltySlots=new Map((data.club?.loyalty?.vouchers||[]).filter(b=>b.slot_id).map(b=>[b.slot_id,b]));let free=0,reserved=0,held=0,done=0;
 const occupied=data.slots.slice().sort((x,y)=>aspaSlotMinute(x.slot)-aspaSlotMinute(y.slot));
 const available=(data.available_starts||[]).filter(v=>v.free);free=available.length;
 if(available.length){const panel=el('article',undefined,'manager-record'),sel=el('select');sel.setAttribute('aria-label','Horário livre');agendaOptions(sel,available.map(v=>[String(v.slot),aspaSlotLabel(v.slot)]));const l=el('label','Horários livres para iniciar','form-field');l.append(sel);panel.append(l,el('p','Cada opção corresponde a 2h30. Não representa um atendimento adicional simultâneo.','agenda-help'),agendaButtons([['Agendar',()=>openManual(Number(sel.value)),'btn small primary'],['Bloquear',()=>blockSlot(Number(sel.value))]]));list.append(panel)}else{list.append(el('p','Nenhum novo horário disponível nesta data.','agenda-help'))}
 if(!occupied.length)list.append(el('p','Nenhum atendimento ou bloqueio registrado neste dia.','agenda-help'));
 occupied.forEach(slot=>{
  const t=aspaSlotLabel(slot.slot),card=el('article',undefined,'agenda-slot-row agenda-'+slot.state);
  const time=el('div',undefined,'agenda-hour');time.append(el('strong',t),el('span',slot?aspaStateNames[slot.state]:'Livre','agenda-state'));card.append(time);
  const content=el('div',undefined,'agenda-slot-copy');
  if(slot.state==='blocked'&&loyaltySlots.has(slot.id)){const v=loyaltySlots.get(slot.id);content.append(el('h3',v.name+' · Polimento e cristalização Fidelidade'),el('p',!v.valid?'Voucher em revisão':v.state==='used'?'Concluído · R$ 0,00':'Voucher agendado · R$ 0,00','agenda-help'));if(v.state==='used')done++;else reserved++;const items=loyaltyActions(v);if(items.length)content.append(agendaButtons(items));}
  else if(slot.state==='blocked'&&clubSlots.has(slot.id)){const b=clubSlots.get(slot.id);content.append(el('h3',b.customer_name+' · Limpeza bônus Club'),el('p',b.vehicle+' · +'+b.phone,'agenda-help'),el('p',b.state==='completed'?'Concluída · R$ 0,00':'Resgate confirmado · R$ 0,00','agenda-help'));if(b.state==='completed'){done++}else{reserved++;content.append(agendaButtons([['Concluir bônus',()=>confirmAgenda('Concluir limpeza bônus','Confirme apenas após realizar o atendimento.','club_admin_complete_bonus',{id:b.id},'Concluir'),'btn small primary'],['Cancelar bônus',()=>confirmAgenda('Cancelar limpeza bônus','O horário será liberado e o bônus ficará disponível se houver saldo.','club_admin_cancel_bonus',{id:b.id},'Cancelar')]]))}}
  else if(slot.state==='blocked'){content.append(el('h3',slot.reason||'Bloqueado'),agendaButtons([['Desbloquear',()=>confirmAgenda('Desbloquear horário','O horário ficará disponível novamente.','unblock',{slot_id:slot.id},'Desbloquear')]]));}
  else if(slot.order){
   const o=slot.order;content.append(el('h3',o.customer_name));for(const line of agendaOrderDetails(o).slice(1))content.append(el('p',line,'agenda-help'));
   content.append(aspaLinkStatus(o));
   if(aspaOrderReferrals[o.id])content.append(el('p','Indicado por '+aspaOrderReferrals[o.id],'agenda-help'));
   if(o.visits>1)content.append(el('p','Pacote de '+o.visits+' atendimentos · '+o.id.slice(0,8).toUpperCase(),'agenda-help'));
   const actions=[];
   if(slot.state==='held'){held++;content.append(el('p','Aguardando aprovação; não liberar manualmente antes da expiração.','agenda-help'));actions.push(['Conferir cobrança',()=>verifyOrder(o)])}
   if(slot.state==='reserved'){reserved++;actions.push(['Concluir serviço',()=>confirmAgenda('Concluir atendimento','Registre somente quando o serviço estiver concluído. O pagamento é controlado separadamente.','complete',{slot_id:slot.id},'Concluir'),'btn small primary'],['Remarcar',()=>moveSlot(slot)],['Cancelar reserva',()=>confirmAgenda('Cancelar reserva','Libera os horários não concluídos. Se já recebeu, o valor permanece registrado até o estorno efetivo.','cancel',{id:o.id},'Cancelar reserva')])}
   if(slot.state==='completed')done++;
   if(o.source==='manual'&&o.payment_state==='pending'&&o.state==='active')actions.push(['Registrar recebimento',()=>receiveOrder(o),'btn small primary']);
   if(o.payment_state==='paid'&&slot.state==='completed')actions.push(['Registrar estorno realizado',()=>refundOrder(o)]);
   if(aspaLinkState(o)===false)actions.push(['Vincular à conta do cliente',()=>linkClubOrder(o)]);if(actions.length)content.append(agendaButtons(actions));
  }
  card.append(content);list.append(card)
 });
 ag('agendaMetrics').replaceChildren(...[['Opções de início',free],['Reservados',reserved],['Aguardando pagamento',held],['Concluídos',done]].map(([label,n])=>{const card=el('div',undefined,'metric-card');card.append(el('span',label),el('strong',String(n)));return card}));
}
function renderOrders(rows,target,review){target.replaceChildren();if(!rows.length){target.append(el('p','Nenhum pedido nesta situação.','muted'));return}
 rows.forEach(o=>{const card=el('article',undefined,'manager-record'),copy=el('div',undefined,'record-copy');copy.append(el('h3',o.customer_name+' · '+o.service_title),el('p',money(o.amount_cents)+' · '+aspaStateNames[o.state]+' · '+aspaPaymentNames[o.payment_state],'record-subtitle'),el('p',o.vehicle+(o.plate?' · Placa '+o.plate:'')+' · +'+o.phone),el('p','Pedido: '+o.id,'agenda-help'));if(Number(o.headlight_addon_cents)>0)copy.append(el('p','Adicional: Polimento de faróis · '+money(o.headlight_addon_cents),'agenda-help'));
 copy.append(aspaLinkStatus(o));
 if(aspaOrderReferrals[o.id])copy.append(el('p','Indicado por '+aspaOrderReferrals[o.id],'agenda-help'));
 if(!review){const q=o.reconciliation;const msg=!q?'Sem retorno identificável da InfinitePay. Aguardando aviso ou comprovante.':q.state==='review'?'Conciliação exige revisão após as tentativas automáticas.':q.state==='pending'?'Verificação automática na fila · '+q.attempts+' tentativa(s).':'Referência encerrada. Confira o pagamento no provedor.';copy.append(el('p',msg,'agenda-help'));}
 const actions=review?[...(o.state==='review'?[['Remarcar sem cobrar novamente',()=>recoverOrder(o),'btn small primary']]:[]),['Registrar estorno realizado',()=>refundOrder(o)]]:[['Conferir pagamento',()=>verifyOrder(o),'btn small']];
 if(aspaLinkState(o)===false)actions.push(['Vincular à conta do cliente',()=>linkClubOrder(o)]);card.append(copy);if(actions.length)card.append(agendaButtons(actions));target.append(card)})
}
function renderRules(){
 const root=ag('agendaServiceRules');root.replaceChildren();for(const s of aspaServices){const form=el('form',undefined,'manager-record agenda-rule');const title=el('h3',s.title+' · '+(s.price_cents==null?'Sob consulta':money(s.price_cents)));
 const visits=agLabeled(null,'visits','Atendimentos por compra',String(s.visits),[['1','1 atendimento'],['2','2 atendimentos'],['4','4 atendimentos']]);
 const label=el('label','Permitir reserva online','check-field');const check=el('input');check.type='checkbox';check.name='online';check.checked=!!s.online;check.disabled=!(s.price_cents>0);label.prepend(check);
 const save=el('button','Salvar regra','btn small primary');save.type='submit';form.append(title,visits,label,save);root.append(form);
 form.addEventListener('submit',async e=>{e.preventDefault();save.disabled=true;try{await agendaApi('rule',{service_id:s.id,visits:Number(new FormData(form).get('visits')),online:check.checked&&!check.disabled});if(aspaShown()){await loadAgenda(false);status(ag('agendaRuleStatus'),'Regra salva.',true)}}catch(err){status(ag('agendaRuleStatus'),err.message)}finally{save.disabled=false}})
 }}
async function reminderAdmin(action,data={}){
 const r=await fetch(url+'/functions/v1/auto-spa-reminders',{method:'POST',headers:{apikey:apiKey,Authorization:'Bearer '+access,'Content-Type':'application/json'},body:JSON.stringify({action,...data}),cache:'no-store'});
 const b=await r.json().catch(()=>({}));if(!r.ok)throw Error(b.error||'Não foi possível consultar os lembretes.');return b;
}
function reminderDetails(x){
 const plate=agLabeled('text','plate','Placa do veículo',x.plate||''),phone=agLabeled('tel','phone','WhatsApp com DDD',x.phone||'');
 plate.querySelector('input').required=true;phone.querySelector('input').required=true;
 if(x.plate)plate.querySelector('input').readOnly=true;if(x.phone)phone.querySelector('input').readOnly=true;
 agendaDialog('Completar identificação','Informe os dados conferidos diretamente com o cliente.',[plate,phone],f=>reminderAdmin('admin_details',{slot_id:x.slot_id,plate:f.get('plate'),phone:f.get('phone')}),'Salvar dados');
}
function renderReminders(rows){
 const list=ag('agendaReminders');list.replaceChildren();
 if(!rows.length){list.append(el('p','Nenhum atendimento confirmado para amanhã.','agenda-help'));return}
 const pending=rows.filter(x=>x.response==='pending').length;
 list.append(el('p',rows.length+' atendimento(s) amanhã · '+pending+' aguardando confirmação de presença','agenda-help'));
 for(const x of rows){
  const card=el('article',undefined,'manager-record'),copy=el('div',undefined,'record-copy');const date=x.day.split('-').reverse().join('/'),time=aspaSlotLabel(x.slot),state=x.response==='confirmed'?'Presença confirmada':x.response==='reschedule'?'Solicitou remarcação':x.sent_at?'Lembrete enviado · aguardando resposta':'Lembrete a enviar';
  copy.append(el('h3',date+' · '+time),el('p',x.customer_name+' · '+x.service_title),el('p',x.vehicle+' · '+(x.plate?'Placa '+x.plate:'Placa a informar')),el('strong',state));card.append(copy);
  const actions=el('div',undefined,'record-actions');
  if(x.phone&&x.plate&&x.response==='pending'){
   const link=location.origin+'/auto-spa/confirmar/#'+x.token;
   const msg='Olá, '+x.customer_name+'! Aqui é do Auto Spa Oliveira. Lembramos que amanhã, '+date+', às '+aspaSlotClock(aspaSlotMinute(x.slot))+', está agendado seu atendimento de '+x.service_title+' para o veículo '+x.vehicle+', placa '+x.plate+'. Confirme sua presença ou solicite remarcação por este link: '+link;
   const a=el('a',x.sent_at?'Abrir mensagem novamente':'Enviar pelo WhatsApp','btn small primary');a.href='https://wa.me/'+x.phone+'?text='+encodeURIComponent(msg);a.target='_blank';a.rel='noopener noreferrer';actions.append(a);
   if(!x.sent_at)actions.append(buttonFor('Registrar mensagem enviada',()=>agendaDialog('Registrar envio','Confirme somente depois de enviar a mensagem pelo WhatsApp.',[],()=>reminderAdmin('admin_mark',{slot_id:x.slot_id,response:'sent'}),'Registrar'),'btn small'));
  }
  if(!x.phone||!x.plate)actions.append(buttonFor('Completar placa e contato',()=>reminderDetails(x),'btn small'));
  if(x.response!=='confirmed')actions.append(buttonFor('Registrar presença confirmada',()=>agendaDialog('Confirmar presença','Registre somente após a resposta do cliente.',[],()=>reminderAdmin('admin_mark',{slot_id:x.slot_id,response:'confirmed'}),'Confirmar'),'btn small'));
  if(x.response!=='reschedule')actions.append(buttonFor('Solicitou remarcação',()=>agendaDialog('Solicitação de remarcação','O horário original permanece reservado até você remarcar.',[],()=>reminderAdmin('admin_mark',{slot_id:x.slot_id,response:'reschedule'}),'Registrar'),'btn small'));
  card.append(actions);list.append(card);
 }
}
async function loadReminders(v){try{const data=await reminderAdmin('admin_list');if(aspaShown()&&v===aspaVersion)renderReminders(data)}catch(e){if(aspaShown()&&v===aspaVersion)ag('agendaReminders').replaceChildren(el('p',e.message,'form-error'))}}

async function loadAgenda(preserve=true){
 if(!aspaShown())return;const v=++aspaVersion,st=ag('agendaStatus'),day=ag('agendaDay');if(!day.value)day.value=today();status(st,'Carregando agenda...');ag('agendaReminders').replaceChildren(el('p','Consultando confirmações de amanhã...','agenda-help'));loadReminders(v);
 try{const [cfg,data,clubData]=await Promise.all([agendaApi('admin_config'),agendaApi('admin_day',{day:day.value}),agendaApi('club_admin_summary',{day:day.value}).catch(()=>null)]);data.club=clubData;if(!aspaShown()||v!==aspaVersion)return;
  aspaOrderReferrals=clubData?.order_referrals||{};aspaOrderLinks=clubData?.order_links??null;aspaKey=cfg.key_configured;aspaOnline=cfg.enabled;aspaServices=cfg.services;const toggle=ag('agendaOnlineToggle');toggle.disabled=!aspaKey;toggle.textContent=aspaOnline?'Pausar reservas online':'Ativar reservas online';ag('agendaConnectionText').textContent=!aspaKey?'A chave da InfinitePay ainda não foi detectada no servidor.':aspaOnline?'Reservas online ativadas. Pagamentos confirmados pela InfinitePay.':'Chave configurada. Reservas online pausadas.';
  setupManual(preserve);renderRules();renderTimeline(data);renderClub(clubData);renderOrders(data.payments||[],ag('agendaPayments'),false);renderOrders(data.review||[],ag('agendaReview'),true);status(st,data.reconciliation_unavailable?'Agenda disponível; fila de conciliação temporariamente indisponível.':'Agenda atualizada.',!data.reconciliation_unavailable);
 }catch(err){if(aspaShown()&&v===aspaVersion)status(st,err.message)}
}
ag('agendaOnlineToggle').addEventListener('click',()=>{if(!aspaKey)return;confirmAgenda(aspaOnline?'Pausar reservas online':'Ativar reservas online',aspaOnline?'Novas reservas online serão suspensas. Pagamentos e reservas existentes continuam válidos.':'O site passará a aceitar reservas pagas pela InfinitePay. Confirme se a chave é da sua conta.','toggle',{enabled:!aspaOnline},aspaOnline?'Pausar':'Ativar')});
ag('agendaDay').addEventListener('change',()=>loadAgenda(true));
ag('agendaPrev').addEventListener('click',()=>{ag('agendaDay').value=agDayPlus(ag('agendaDay').value||today(),-1);loadAgenda(true)});
ag('agendaNext').addEventListener('click',()=>{ag('agendaDay').value=agDayPlus(ag('agendaDay').value||today(),1);loadAgenda(true)});
ag('agendaToday').addEventListener('click',()=>{ag('agendaDay').value=today();loadAgenda(true)});
ag('agendaRefresh').addEventListener('click',()=>loadAgenda(true));

