'use strict';
(()=>{
 const cfg=window.SITE_CONFIG||{},base=cfg.supabaseUrl,key=cfg.supabasePublishableKey,area=document.body.dataset.portalArea||'geral';
 if(!base||!key)return;
 const pages={auto_spa:['Auto Spa Oliveira','/auto-spa/'],digital:['Serviços Digitais','/digital/'],escala_prime:['Açougueiro Independente','/acougueiro/'],oyag:['OYAG Ecosystem','/projetos/'],educacao:['Educação e Conteúdos','/educacao/'],loja:['Top Mais Ofertas','/comercio/']};
 const platformInfo={instagram:['Instagram','IG','Fotos, bastidores e novidades'],facebook:['Facebook','f','Publicações e novidades'],youtube:['YouTube','▶','Vídeos e conteúdos'],tiktok:['TikTok','♪','Vídeos curtos e ideias'],linkedin:['LinkedIn','in','Conexões profissionais']};
 const defaultArt={auto_spa:'/portal/media/auto-spa.webp',digital:'/portal/media/digital.webp',escala_prime:'/portal/media/acougueiro.webp',oyag:'/portal/media/digital.webp',educacao:'/portal/media/digital.webp',loja:'/portal/media/digital.webp'};
 const qs=encodeURIComponent,by=id=>document.getElementById(id),money=n=>new Intl.NumberFormat('pt-BR',{style:'currency',currency:'BRL'}).format(Number(n)/100);
 const node=(tag,text,cls)=>{const e=document.createElement(tag);if(text!==undefined)e.textContent=text;if(cls)e.className=cls;return e};
 const get=async path=>{const r=await fetch(base+'/rest/v1/'+path,{headers:{apikey:key},cache:'no-store'});if(!r.ok)throw Error('Indisponível');return r.json()};
 const date=v=>/^\d{4}-\d{2}-\d{2}$/.test(v||'')?v.split('-').reverse().join('/'):'';
 const validPhone=v=>/^55[1-9]\d[2-9]\d{7,8}$/.test(v||'');
 const bookingConfig=area==='auto_spa'?fetch(base+'/functions/v1/auto-spa-agenda',{method:'POST',headers:{apikey:key,'Content-Type':'application/json'},body:JSON.stringify({action:'config'}),cache:'no-store'}).then(r=>r.ok?r.json():null).catch(()=>null):Promise.resolve(null);
 const phoneMap=get('co_portal_contacts?select=slug,whatsapp').then(rows=>Object.fromEntries(rows.map(r=>[r.slug,r.whatsapp]))).catch(()=>({}));
 async function contactButton(card,slug,message,label='Falar pelo WhatsApp'){
  const phones=await phoneMap,phone=phones[slug]||phones.geral;if(!validPhone(phone))return;
  const a=node('a',label,'btn primary'+(slug==='auto_spa'&&card.classList.contains('service-actions')?' booking-cta':''));a.href='https://wa.me/'+phone+'?text='+qs(message);a.target='_blank';a.rel='noopener noreferrer';card.append(a);
 }
 function priceCard(r){
  const card=node('article',undefined,'service-card');
  if(r.image_path){
   const media=node('div',undefined,'service-media'),img=node('img');
   img.alt='';img.width=1200;img.height=750;img.decoding='async';media.append(img);card.append(media);
   observeMedia(media,async()=>{try{img.addEventListener('error',()=>media.remove(),{once:true});img.src=await sign(r.image_path,'co-portal-services')}catch{media.remove()}});
  }
  const copy=node('div',undefined,'service-copy'),heading=node('div',undefined,'service-heading');
  heading.append(node('h3',r.title),node('strong',r.price_cents===null?(r.area==='auto_spa'?'A combinar':'Sob consulta'):money(r.price_cents),'service-price'));copy.append(heading);
  if(r.description){const description=node('div',undefined,'service-description');r.description.split(String.fromCharCode(10)).filter(line=>line.trim()).forEach(line=>description.append(node('p',line.trim())));copy.append(description)}
  const actions=node('div',undefined,'service-actions');
  if(r.area==='auto_spa'){
   const quote=r.price_cents===null;
   const message=quote?'Olá! Gostaria de iniciar um atendimento no Auto Spa Oliveira para '+r.title+'.':'Olá! Gostaria de agendar um horário no Auto Spa Oliveira para '+r.title+'. Qual a disponibilidade?';
   bookingConfig.then(config=>{
    const allowed=Boolean(config?.enabled&&config.services?.some(s=>s.id===r.id&&s.online))&&!quote;
    const cta=window.AutoSpaServiceCTA,label=cta?.label(r.title,{online:allowed,quote})||(allowed?'Agendar horário':'Consultar serviço');
    if(allowed){const link=node('a',label,'btn primary booking-cta');link.href=cta?.bookingHref(r.id,location.search)||'/auto-spa/agendar/?servico='+qs(r.id);actions.append(link)}
    else contactButton(actions,r.area,message,label);
   });
  }else contactButton(actions,r.area,'Olá! Gostaria de saber mais sobre '+r.title+'.','Consultar serviço');copy.append(actions);card.append(copy);return card
 }
 async function loadCatalogue(){const container=by('publicCatalog'),section=by('publicCatalogSection');if(!container||!pages[area])return;container.classList.add('service-grid');try{const rows=await get('co_portal_prices?select=id,area,title,description,price_cents,image_path&area=eq.'+qs(area)+'&published=eq.true&order=sort_order.asc,created_at.asc');container.replaceChildren();if(!rows.length){section.hidden=true;return}rows.forEach(r=>container.append(priceCard(r)));section.hidden=false}catch{if(area==='auto_spa'){container.replaceChildren(node('p','Não foi possível carregar os preços agora. Consulte pelo contato da área.','info-note'));section.hidden=false}}}
 function observeMedia(item,load){if('IntersectionObserver' in window){const observer=new IntersectionObserver(entries=>{if(entries.some(x=>x.isIntersecting)){observer.disconnect();load()}},{rootMargin:'300px'});observer.observe(item)}else load()}
 async function sign(path,bucket='co-portal-gallery'){const encoded=path.split('/').map(qs).join('/');const r=await fetch(base+'/storage/v1/object/sign/'+bucket+'/'+encoded,{method:'POST',headers:{apikey:key,'Content-Type':'application/json'},body:JSON.stringify({expiresIn:300})});if(!r.ok)throw Error('Imagem indisponível');const d=await r.json(),v=d.signedURL||d.signedUrl;if(typeof v!=='string')throw Error('Imagem indisponível');const resolved=new URL(v.startsWith('https://')||v.startsWith('/storage/v1/')?v:'/storage/v1'+(v.startsWith('/')?'':'/')+v,base);if(resolved.origin!==new URL(base).origin)throw Error('Imagem inválida');return resolved.href}
 function promotionCard(r){
  const card=node('article',undefined,'promotion-card'),media=node('div',undefined,'promotion-media'),img=node('img'),copy=node('div',undefined,'promotion-copy');
  img.alt='';img.loading='lazy';img.decoding='async';img.src=defaultArt[r.area]||defaultArt.digital;media.append(img,node('span','Oferta vigente','promotion-status'));
  if(r.image_path){observeMedia(media,async()=>{try{const src=await sign(r.image_path,'co-portal-promotions');img.addEventListener('error',()=>{img.src=defaultArt[r.area]||defaultArt.digital;media.classList.remove('custom-art')},{once:true});media.classList.add('custom-art');img.src=src;img.loading='eager';img.alt='Arte da promoção '+r.title}catch{}})}
  const heading=node('div',undefined,'promotion-heading');heading.append(node('small',pages[r.area]?.[0]||'','area-label'),node('h3',r.title));copy.append(heading,node('strong',r.price_cents===null?'Sob consulta':money(r.price_cents),'promotion-price'));
  if(r.description)copy.append(node('p',r.description,'promotion-description'));
  copy.append(node('p','Válida até '+date(r.end_on),'promotion-date'));
  const actions=node('div',undefined,'promotion-actions');if(area==='geral'&&pages[r.area]){const link=node('a','Conhecer área','btn');link.href=pages[r.area][1];actions.append(link)}contactButton(actions,r.area,'Olá, Cledemilson! Gostaria de saber mais sobre '+r.title+'.','Consultar promoção');copy.append(actions);card.append(media,copy);return card
 }
 function noPromotions(container){const empty=node('article',undefined,'promo-empty'),content=node('div',undefined,'promo-empty-copy');content.append(node('h3','Novas oportunidades em breve'),node('p','No momento não há promoções vigentes. Conheça as áreas de atuação e acompanhe as próximas ofertas.'));const link=node('a','Explorar serviços','btn primary');link.href='/#areas';content.append(link);const img=node('img');img.src=defaultArt.auto_spa;img.alt='';img.loading='lazy';img.decoding='async';empty.append(img,content);container.append(empty)}
 async function loadPromotions(){const container=by('publicPromotions'),section=by('promocoes');if(!container)return;try{const rows=await get('co_portal_promotions?select=area,title,description,price_cents,start_on,end_on,image_path&published=eq.true'+(pages[area]?'&area=eq.'+qs(area):'')+'&order=end_on.asc,created_at.desc');container.replaceChildren();if(!rows.length){if(area==='geral'){noPromotions(container);section.hidden=false}else section.hidden=true;return}rows.forEach(r=>container.append(promotionCard(r)));section.hidden=false}catch{if(area==='geral')container.replaceChildren(node('p','Consulte as condições nas páginas de cada área.','info-note'))}}
 async function photo(container,path,title,caption){const figure=node('figure',undefined,'gallery-photo');const img=node('img');img.alt=title;img.loading='lazy';img.decoding='async';figure.append(img);if(caption)figure.append(node('figcaption',caption));container.append(figure);const load=async()=>{try{img.loading='eager';img.src=await sign(path)}catch{figure.replaceChildren(node('p','Imagem temporariamente indisponível.','info-note'))}};if('IntersectionObserver' in window){const observer=new IntersectionObserver(entries=>{if(entries.some(x=>x.isIntersecting)){observer.disconnect();load()}},{rootMargin:'300px'});observer.observe(figure)}else await load()}
 async function loadGallery(){const section=by('publicGallerySection'),list=by('publicGallery');if(!section||!pages[area])return;try{const rows=await get('co_portal_gallery?select=title,description,image_path,after_path&area=eq.'+qs(area)+'&published=eq.true&title=not.like.'+qs('ASO-DIV: *')+'&order=created_at.desc');if(!rows.length)return;list.replaceChildren();for(const row of rows){const card=node('article',undefined,'gallery-card');const media=node('div',undefined,row.after_path?'gallery-pair':'gallery-single');card.append(media);const copy=node('div',undefined,'gallery-copy');copy.append(node('h3',row.title));if(row.description)copy.append(node('p',row.description));card.append(copy);list.append(card);photo(media,row.image_path,row.title+(row.after_path?' — antes':''),row.after_path?'Antes':'');if(row.after_path)photo(media,row.after_path,row.title+' — depois','Depois')}section.hidden=false}catch{}}
 async function loadHome(){if(area!=='geral')return;try{const rows=await get('co_portal_home_profile?select=headline,intro,purpose,vision,values_text');if(rows.length===1){const r=rows[0];for(const [id,k] of [['homeHeadline','headline'],['homeIntro','intro'],['homePurpose','purpose'],['homeVision','vision'],['homeValues','values_text']]){const n=by(id);if(n)n.textContent=r[k]}}}catch{}try{const data=await get('co_portal_socials?select=platform,url&url=not.is.null&order=platform');const list=by('publicSocials');if(!list)return;list.replaceChildren();for(const r of data){const info=platformInfo[r.platform];if(!info)continue;let link;try{link=new URL(r.url);if(link.protocol!=='https:')continue}catch{continue}const a=node('a',undefined,'social-link social-'+r.platform);a.href=link.href;a.target='_blank';a.rel='noopener noreferrer';const mark=node('span',r.platform==='instagram'?'':info[1],'social-mark');mark.setAttribute('aria-hidden','true');const copy=node('span',undefined,'social-copy');copy.append(node('strong',info[0]),node('small',info[2]));const action=node('span','Ver perfil','social-action');const arrow=node('span','↗','social-arrow');arrow.setAttribute('aria-hidden','true');action.append(arrow);a.append(mark,copy,action);list.append(a)}if(list.children.length){by('redes').hidden=false;const nav=by('navSocial');if(nav)nav.hidden=false}}catch{}}
 const feedbackLabels={auto_spa:'Auto Spa Oliveira',digital:'Serviços Digitais',escala_prime:'Açougueiro Independente',oyag:'OYAG Ecosystem',educacao:'Educação e Conteúdos',loja:'Top Mais Ofertas'};
 function feedbackCard(r){
  const card=node('article',undefined,'feedback-card'),rating=node('div','★'.repeat(r.rating)+'☆'.repeat(5-r.rating),'feedback-stars');
  rating.setAttribute('aria-label',r.rating+' de 5 estrelas');rating.setAttribute('role','img');
  const name=node('strong',r.display_name||'Cliente','feedback-name');card.append(rating,node('p',r.message,'feedback-comment'),name);
  if(area==='geral')card.append(node('small',feedbackLabels[r.area]||'','feedback-business'));return card
 }
 async function loadFeedback(){
  if(area!=='geral'&&!pages[area])return;
  const contact=by('contato');if(!contact)return;
  const section=by('avaliacoes')||node('section',undefined,'section feedback-section');section.id='avaliacoes';section.replaceChildren();
  const header=node('div',undefined,'section-head');header.append(node('h2','Avaliações e experiências'),node('p','Sua opinião nos ajuda a melhorar cada atendimento.'));section.append(header);
  const layout=node('div',undefined,'feedback-layout'),formWrap=node('div',undefined,'feedback-form-wrap'),intro=node('div',undefined,'feedback-form-intro');
  intro.append(node('h3','Conte como foi seu atendimento'),node('p','Envie sua avaliação. A publicação do comentário é opcional.'));formWrap.append(intro);
  const form=node('form',undefined,'feedback-form');form.innerHTML='<fieldset class="feedback-rating"><legend>Como você avalia o serviço?</legend><div class="rating-options"></div></fieldset><label class="feedback-field">Nome para exibição (opcional)<input name="display_name" maxlength="60" autocomplete="nickname" placeholder="Como quer ser identificado"></label><label class="feedback-field">Seu comentário<textarea name="message" required minlength="3" maxlength="600" rows="4" placeholder="Conte o que gostou ou o que podemos melhorar."></textarea></label><label class="feedback-consent"><input type="checkbox" name="consent_to_publish"><span>Autorizo a publicação do meu comentário e nome, após análise.</span></label><div class="feedback-trap" aria-hidden="true"><label>Deixe este campo vazio<input type="text" name="website" tabindex="-1" autocomplete="off"></label></div><button type="submit" class="btn primary">Enviar avaliação</button><p class="feedback-status" role="status" aria-live="polite"></p>';
  const ratings=form.querySelector('.rating-options');
  for(let value=1;value<=5;value++){const label=node('label',undefined,'rating-option'),input=node('input'),star=node('span','★');input.type='radio';input.name='rating';input.value=String(value);input.required=true;input.setAttribute('aria-label',value+' '+(value===1?'estrela':'estrelas'));star.setAttribute('aria-hidden','true');label.append(input,star,node('small',String(value)));ratings.append(label)}
  ratings.addEventListener('change',()=>{const v=Number(form.elements.rating.value);ratings.querySelectorAll('.rating-option').forEach((label,i)=>label.classList.toggle('selected',i<v))});
  if(area==='geral'){const field=node('label','Área de atendimento','feedback-field'),select=node('select');select.name='area';select.required=true;const option=node('option','Selecione uma área');option.value='';select.append(option);Object.entries(feedbackLabels).forEach(([k,label])=>{const o=node('option',label);o.value=k;select.append(o)});field.append(select);form.prepend(field)}
  const message=form.querySelector('.feedback-status');let busy=false,lastSent=0;
  form.addEventListener('submit',async e=>{
   e.preventDefault();if(busy)return;const f=new FormData(form),button=form.querySelector('button');message.className='feedback-status';message.textContent='';
   if(f.get('website'))return;
   const data={area:area==='geral'?String(f.get('area')):area,display_name:String(f.get('display_name')||'').trim(),rating:Number(f.get('rating')),message:String(f.get('message')||'').trim(),consent_to_publish:f.get('consent_to_publish')==='on'};
   if(!Object.hasOwn(feedbackLabels,data.area)||!Number.isInteger(data.rating)||data.rating<1||data.rating>5||data.message.length<3||data.message.length>600||data.display_name.length>60){message.textContent='Confira a nota e o comentário.';return}
   if(Date.now()-lastSent<30000){message.textContent='Sua avaliação já foi enviada. Aguarde antes de enviar outra.';return}
   busy=true;button.disabled=true;message.textContent='Enviando...';
   try{const res=await fetch(base+'/rest/v1/co_portal_feedback',{method:'POST',headers:{apikey:key,'Content-Type':'application/json',Prefer:'return=minimal'},body:JSON.stringify(data)});if(!res.ok)throw Error('Indisponível');lastSent=Date.now();form.reset();ratings.querySelectorAll('.rating-option').forEach(x=>x.classList.remove('selected'));message.classList.add('success');message.textContent='Obrigado pelo feedback! Sua avaliação foi recebida.'}
   catch{message.textContent='Não foi possível enviar agora. Tente novamente em instantes.'}finally{busy=false;button.disabled=false}
  });
  formWrap.append(form);const note=node('p','Não inclua telefone, endereço, placa ou informações pessoais no comentário.','feedback-privacy');formWrap.append(note);
  const published=node('div',undefined,'feedback-published');published.append(node('h3','O que os clientes dizem'));const list=node('div',undefined,'feedback-list');published.append(list);published.hidden=true;layout.classList.add('no-reviews');layout.append(published,formWrap);section.append(layout);if(!section.isConnected)contact.before(section);section.hidden=false;
  try{const rows=await get('co_portal_feedback?select=area,display_name,rating,message,created_at&status=eq.published'+(area==='geral'?'':'&area=eq.'+qs(area))+'&order=created_at.desc&limit=6');if(!rows.length){published.hidden=true;layout.classList.add('no-reviews')}else{rows.forEach(r=>list.append(feedbackCard(r)));published.hidden=false;layout.classList.remove('no-reviews')}}catch{published.hidden=true;layout.classList.add('no-reviews')}
 }
 loadCatalogue();loadPromotions();loadGallery();loadHome();loadFeedback();
})();

