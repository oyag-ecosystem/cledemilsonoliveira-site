'use strict';
(()=>{
 const PREFIX='ASO-DIV: ',AREA='auto_spa',BUCKET='co-portal-gallery',TABLE='co_portal_gallery';
 const $id=id=>document.getElementById(id),encode=encodeURIComponent;
 const make=(tag,text,cls)=>{const e=document.createElement(tag);if(text!=null)e.textContent=text;if(cls)e.className=cls;return e};
 const button=(label,fn,cls='btn small')=>{const b=make('button',label,cls);b.type='button';b.addEventListener('click',fn);return b};
 const filter='area=eq.auto_spa&title=like.'+encode(PREFIX+'*')+'&after_path=is.null';
 const select='?select=id,title,description,image_path,published,created_at&'+filter+'&order=created_at.desc&limit=1000';
 const isMaterial=r=>typeof r.title==='string'&&r.title.startsWith(PREFIX)&&/^auto_spa\/[a-f0-9-]{36}\.(jpg|png|webp)$/.test(r.image_path);
 const label=r=>r.title.slice(PREFIX.length);
 const cfg=window.SITE_CONFIG;
 const pathFor=p=>p.split('/').map(encode).join('/');
 const adminRoot=$id('pane-marketing'),clubRoot=$id('clubMarketing');
 let editing=null,adminEpoch=0,clubEpoch=0,clubData=null;
 const adminShown=()=>typeof access==='string'&&currentArea===AREA&&activeBusinessTab==='marketing'&&!adminRoot.hidden;
 const adminStatus=(msg,ok=false)=>status($id('marketingStatus'),msg,ok);
 function resetAdmin(){
  if(!adminRoot)return;
  adminEpoch++;editing=null;$id('marketingForm').reset();
  $id('marketingForm').elements.image.required=true;$id('marketingFormTitle').textContent='Novo material de divulgação';
  $id('marketingCancel').hidden=true;$id('marketingList').replaceChildren();adminStatus('');
 }
 function resetEditor(){editing=null;const f=$id('marketingForm');f.reset();f.elements.image.required=true;$id('marketingFormTitle').textContent='Novo material de divulgação';$id('marketingCancel').hidden=true}
 function edit(r){
  if(!adminShown())return;editing=r;const f=$id('marketingForm');f.reset();f.elements.title.value=label(r);f.elements.description.value=r.description;f.elements.published.checked=r.published;f.elements.image.required=false;
  $id('marketingFormTitle').textContent='Editar material';$id('marketingCancel').hidden=false;adminStatus('Deixe a imagem em branco para manter a arte atual.');f.elements.title.focus();
 }
 async function squarePng(file){
  if(!file||!file.size||file.size>15*1024*1024||!['image/png','image/jpeg','image/webp'].includes(file.type))throw Error('Escolha uma imagem PNG, JPG ou WEBP de até 15 MB.');
  const src=URL.createObjectURL(file);
  try{
   const img=new Image();img.src=src;await img.decode();
   if(!img.naturalWidth||img.naturalWidth!==img.naturalHeight)throw Error('A arte precisa ser quadrada (1:1). Nenhuma imagem será cortada.');
   const canvas=document.createElement('canvas');canvas.width=canvas.height=1080;canvas.getContext('2d').drawImage(img,0,0,1080,1080);
   const blob=await new Promise(resolve=>canvas.toBlob(resolve,'image/png'));if(!blob||blob.size>5242880)throw Error('Não foi possível preparar a arte de até 5 MB.');return blob;
  }finally{URL.revokeObjectURL(src)}
 }
 async function upload(file,token){
  const blob=await squarePng(file);if(!adminShown()||access!==token)throw Error('Sessão alterada. Abra a Central novamente.');
  const path=AREA+'/'+crypto.randomUUID()+'.png';
  const response=await fetch(cfg.supabaseUrl+'/storage/v1/object/'+BUCKET+'/'+pathFor(path),{method:'POST',headers:{apikey:cfg.supabasePublishableKey,Authorization:'Bearer '+token,'Content-Type':'image/png','x-upsert':'false'},body:blob});
  if(!response.ok)throw Error('Não foi possível enviar a arte. Confira a conexão e tente novamente.');return path;
 }
 async function listAdmin(){
  if(!adminRoot||!adminShown())return;
  const v=++adminEpoch,list=$id('marketingList');list.replaceChildren(make('p','Carregando materiais…','muted'));
  try{
   const rows=(await api('/rest/v1/'+TABLE+select,{auth:true})).filter(isMaterial);if(v!==adminEpoch||!adminShown())return;list.replaceChildren();
   if(!rows.length){list.append(make('p','Nenhum material cadastrado. Envie a primeira arte.','muted'));return}
   for(const r of rows){
    const card=make('article',null,'manager-record marketing-admin-card'),visual=make('div',null,'marketing-thumb'),img=make('img');img.alt=label(r);img.loading='lazy';visual.append(img);
    signedImage(r.image_path,BUCKET).then(src=>{if(v===adminEpoch&&adminShown())img.src=src}).catch(()=>{visual.replaceChildren(make('p','Imagem indisponível','muted'))});
    const copy=make('div',null,'record-copy');copy.append(make('h3',label(r)),make('p',r.published?'Publicado no Club':'Rascunho privado','record-subtitle'),make('p',r.description,'marketing-caption'));
    const actions=make('div',null,'record-actions');
    actions.append(button('Editar',()=>edit(r)),button(r.published?'Despublicar':'Publicar',async()=>{
     if(!adminShown())return;
     try{await mutateRecord(TABLE,AREA,r.id,{published:!r.published});if(adminShown()){adminStatus(r.published?'Material despublicado.':'Material publicado no Club.',true);await listAdmin()}}catch(e){if(adminShown())adminStatus(e.message)}
    },r.published?'btn small':'btn small primary'));
    card.append(visual,copy,actions);list.append(card);
   }
  }catch(e){if(v===adminEpoch&&adminShown())list.replaceChildren(make('p','Não foi possível carregar os materiais. Atualize para tentar novamente.','muted'))}
 }
 if(adminRoot){
  const f=$id('marketingForm');
  $id('marketingCancel').onclick=()=>{resetEditor();adminStatus('')};
  $id('marketingRefresh').onclick=listAdmin;
  f.addEventListener('submit',async e=>{
   e.preventDefault();if(!adminShown())return;
   const fd=new FormData(f),title=String(fd.get('title')||'').trim(),description=String(fd.get('description')||'').trim(),old=editing,token=access,id=old?.id||crypto.randomUUID();
   if(!title||title.length>91||!description||description.length>500){adminStatus('Informe o título e a legenda dentro dos limites.');return}
   let newPath=null,attempted=false,saved=false,verified=false;formBusy(f,true);
   try{
    const image=fd.get('image');if(image?.size){adminStatus('Preparando arte de 1080 × 1080…');newPath=await upload(image,token)}else if(!old)throw Error('Selecione a arte.');
    if(!adminShown()||access!==token)throw Error('Sessão alterada. Entre novamente.');
    const data={title:PREFIX+title,description,published:fd.get('published')==='on',image_path:newPath||old.image_path};
    attempted=true;await mutateRecord(TABLE,AREA,old?.id||null,old?data:{...data,id,area:AREA,after_path:null},old?'PATCH':'POST');saved=verified=true;
   }catch(err){
    if(attempted&&access===token){
     try{const rows=await api('/rest/v1/'+TABLE+'?select=id,title,description,published,image_path&id=eq.'+encode(id)+'&'+filter,{auth:true});const r=rows[0];verified=true;saved=!!r&&r.title===PREFIX+title&&r.description===description&&r.published===(fd.get('published')==='on')&&(!newPath||r.image_path===newPath)}catch{}
    }else if(!attempted)verified=true;
    if(verified&&!saved&&newPath&&access===token){try{await removeMedia([newPath],BUCKET)}catch{}}
    if(!saved&&adminShown()&&access===token)adminStatus(err.message+(verified?'':' Atualize a lista antes de tentar novamente.'))
   }finally{formBusy(f,false)}
   if(saved&&access===token){
    if(old&&newPath&&old.image_path!==newPath){try{await removeMedia([old.image_path],BUCKET)}catch{}}
    if(adminShown()){resetEditor();adminStatus('Material salvo com sucesso.',true);await listAdmin()}
   }
  });
 }
 function resetClub(){if(!clubRoot)return;clubEpoch++;clubData=null;clubRoot.hidden=true;$id('clubMarketingGrid').replaceChildren();$id('clubMarketingNotice').textContent=''}
 function partnerLink(d){if(!d?.can_refer||!d.profile?.username)return '';const url=new URL('/auto-spa/agendar/',location.origin);url.searchParams.set('ref',d.profile.username);return url.href}
 async function clubRequest(path,token,options={}){
  const r=await fetch(cfg.supabaseUrl+path,{...options,headers:{apikey:cfg.supabasePublishableKey,Authorization:'Bearer '+token,...(options.headers||{})},cache:'no-store'});
  if(!r.ok)throw Error('Material indisponível. Atualize a lista.');return r;
 }
 async function signed(path,token){
  const r=await clubRequest('/storage/v1/object/sign/'+BUCKET+'/'+pathFor(path),token,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({expiresIn:300})});
  const b=await r.json(),raw=b.signedURL||b.signedUrl;
  if(typeof raw!=='string')throw Error('Imagem indisponível.');
  const value=raw.startsWith('https://')||raw.startsWith('/storage/v1/')?raw:'/storage/v1'+(raw.startsWith('/')?'':'/')+raw;
  const resolved=new URL(value,cfg.supabaseUrl);if(resolved.origin!==new URL(cfg.supabaseUrl).origin)throw Error('Link inválido.');return resolved.href;
 }
 const notice=text=>{$id('clubMarketingNotice').textContent=text};
 async function copyText(text){
  try{await navigator.clipboard.writeText(text);notice('Legenda com seu link copiada!')}catch{
   const t=make('textarea');t.value=text;t.setAttribute('aria-label','Legenda para copiar');$id('clubMarketingNotice').replaceChildren(t);t.focus();t.select();if(document.execCommand('copy'))notice('Legenda com seu link copiada!');else t.setAttribute('readonly','');
  }
 }
 function filename(r){return 'auto-spa-'+label(r).normalize('NFD').replace(/[\u0300-\u036f]/g,'').toLowerCase().replace(/[^a-z0-9]+/g,'-').replace(/^-|-$/g,'').slice(0,60)+'.'+r.image_path.split('.').at(-1)}
 async function download(r,btn,v){
  btn.disabled=true;
  try{const token=await window.AutoSpaClub.restore();if(!token||v!==clubEpoch||!clubData)return;
   const src=await signed(r.image_path,token);const res=await fetch(src,{cache:'no-store'});if(!res.ok)throw Error();const blob=await res.blob();
   if(v!==clubEpoch||!clubData)return;
   const href=URL.createObjectURL(blob),a=make('a');a.href=href;a.download=filename(r);document.body.append(a);a.click();a.remove();setTimeout(()=>URL.revokeObjectURL(href),30000);notice('Arte pronta para compartilhar. Copie também a legenda com seu link.');
  }catch{if(v===clubEpoch)notice('Não foi possível baixar a arte. Atualize a lista e tente novamente.')}finally{btn.disabled=false}
 }
 async function loadClub(){
  if(!clubRoot||!clubData)return;
  const d=clubData,v=++clubEpoch,link=partnerLink(d),grid=$id('clubMarketingGrid');clubRoot.hidden=false;grid.replaceChildren(make('p','Carregando artes oficiais…','club-small'));notice(link?'':'Salve seu perfil e libere o link de indicação para copiar as legendas personalizadas.');
  try{
   const token=await window.AutoSpaClub.restore();if(!token||v!==clubEpoch)return;
   const r=await clubRequest('/rest/v1/'+TABLE+select+'&published=eq.true',token),rows=(await r.json()).filter(x=>x.published&&isMaterial(x));if(v!==clubEpoch)return;
   grid.replaceChildren();
   if(!rows.length){grid.append(make('p','Ainda não há materiais publicados. Novas artes aparecerão aqui assim que forem disponibilizadas.','club-small'));return}
   for(const item of rows){
    const card=make('article',null,'marketing-card'),art=make('div',null,'marketing-art'),img=make('img');img.alt=label(item);img.loading='lazy';img.width=1080;img.height=1080;art.append(img);
    signed(item.image_path,token).then(src=>{if(v===clubEpoch)img.src=src}).catch(()=>{if(v===clubEpoch)art.replaceChildren(make('p','Arte indisponível','club-small'))});
    const content=make('div',null,'marketing-content');content.append(make('h3',label(item)),make('p',item.description,'marketing-caption'));
    const controls=make('div',null,'marketing-actions');
    const dl=button('Baixar arte',()=>download(item,dl,v),'btn primary');controls.append(dl);
    const caption=item.description.trim()+'\n\n'+link,copy=button('Copiar legenda + link',()=>copyText(caption));copy.disabled=!link;controls.append(copy);
    if(link){const share=make('a','Enviar texto no WhatsApp','btn small');share.href='https://wa.me/?text='+encode(caption);share.target='_blank';share.rel='noopener noreferrer';controls.append(share)}
    content.append(controls);card.append(art,content);grid.append(card);
   }
  }catch{if(v===clubEpoch){grid.replaceChildren(make('p','Não foi possível carregar os materiais. Use Atualizar materiais.','club-small'));notice('Verifique a conexão.');}}
 }
 if(clubRoot)$id('clubMarketingRefresh').onclick=loadClub;
 window.AutoSpaMarketing={resetAdmin,loadAdmin:listAdmin,resetClub,renderClub(d){if(!clubRoot)return;clubData=d;loadClub()}};
})();