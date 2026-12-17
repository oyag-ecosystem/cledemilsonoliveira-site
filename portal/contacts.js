'use strict';
(() => {
  const api = window.SITE_CONFIG || {};
  const base = api.supabaseUrl;
  const key = api.supabasePublishableKey;
  const clean = n => String(n || '').replace(/\D/g,'');
  const valid = n => /^55[1-9]\d[2-9]\d{7,8}$/.test(n);
  const area = document.body.dataset.portalArea || (
    location.pathname.startsWith('/servicos') ? 'digital' :
    location.pathname.startsWith('/parcerias') ? 'oyag' :
    location.pathname.startsWith('/loja') ? 'loja' :
    /\/(oyag|app)\//.test(location.pathname) ? 'oyag' :
    /\/(conteudos|curso-programacao)\//.test(location.pathname) ? 'educacao' : 'geral'
  );
  const nav = document.querySelector('.navlinks');
  document.querySelector('.menu-toggle')?.addEventListener('click', e => {
    const open=nav?.classList.toggle('open');
    e.currentTarget.setAttribute('aria-expanded',String(!!open));
  });
  document.querySelectorAll('[data-year]').forEach(e=>e.textContent=new Date().getFullYear());
  const legacy=[...document.querySelectorAll('a[data-legacy-contact]')];
  const targets=[...new Set([...document.querySelectorAll('a[data-contact]'),...legacy])];
  if (!targets.length) return;
  const unavailable=()=>{
    targets.forEach(a=>{if(a.hasAttribute('data-contact')){
      a.removeAttribute('href'); a.setAttribute('aria-disabled','true');
      a.title='WhatsApp indisponível no momento. Use o e-mail.';
      a.textContent='WhatsApp indisponível';
    }});
  };
  if (!base || !key){unavailable(); return;}
  fetch(base+'/rest/v1/co_portal_contacts?select=slug,whatsapp',{headers:{apikey:key},cache:'no-store'})
    .then(async r=>{if(!r.ok)throw Error('Contato indisponível');return r.json()})
    .then(rows=>{
      const contacts=Object.fromEntries(rows.map(x=>[x.slug,x.whatsapp]));
      const main=contacts.geral;
      targets.forEach(a=>{
        const slug=a.dataset.contact||area;
        const phone=contacts[slug]||main;
        if(!valid(phone)){if(a.hasAttribute('data-contact')){a.removeAttribute('href');a.setAttribute('aria-disabled','true');a.textContent='WhatsApp indisponível';}return;}
        let message=a.dataset.message||'';
        if(!message){try{message=new URL(a.href).searchParams.get('text')||''}catch{}}
        a.href='https://wa.me/'+phone+(message?'?text='+encodeURIComponent(message):'');
        a.target='_blank';a.rel='noopener noreferrer';
        a.removeAttribute('aria-disabled');
      });
    }).catch(unavailable);
})();
