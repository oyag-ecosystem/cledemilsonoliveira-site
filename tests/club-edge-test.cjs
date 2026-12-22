const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { stripTypeScriptTypes } = require('node:module');
const path = require('node:path');

// Contract tests only. Every network request is intercepted; no real checkout or database writes.
(async () => {
  const js = stripTypeScriptTypes(
    readFileSync(path.join(__dirname, '../supabase/functions/auto-spa-agenda/index.ts'), 'utf8'),
    { mode: 'transform' }
  );
  const actor = 'aaaaaaaa-aaaa-4aaa-aaaa-aaaaaaaaaaaa';
  const id = 'bbbbbbbb-bbbb-4bbb-abbb-bbbbbbbbbbbb';
  const token = 'cccccccc-cccc-4ccc-accc-cccccccccccc';
  const ref = 'dddddddd-dddd-4ddd-addd-dddddddddddd';
  const email = 'test@example.invalid';
  let handler, confirmed = true;
  const events = [];
  const links = [];
  global.Deno = {
    env: { get: k => ({
      SUPABASE_URL: 'https://mock.supabase.test',
      SUPABASE_SERVICE_ROLE_KEY: 'mock-service',
      SUPABASE_ANON_KEY: 'mock-publishable',
      AUTO_SPA_INFINITEPAY_API_KEY: 'inchk_ONLYTEST123'
    })[k] },
    serve: fn => { handler = fn; }
  };
  const json = (b, status = 200) => new Response(JSON.stringify(b), {
    status, headers: { 'Content-Type': 'application/json' }
  });
  const held = () => ({ created: true, order: {
    id, token, state: 'hold', checkout_expires: new Date(Date.now() + 300000).toISOString(),
    amount_cents: 20000, service_title: 'Pacote mensal'
  } });
  global.fetch = async (url, init) => {
    const u = new URL(url), b = JSON.parse(init.body || '{}');
    if (u.hostname === 'mock.supabase.test') {
      if (u.pathname === '/auth/v1/user') {
        assert.equal(init.headers.Authorization, 'Bearer mockJWT');
        return json({ id: actor, email, email_confirmed_at: confirmed ? '2026-12-01' : null, is_anonymous: false });
      }
      if (u.pathname === '/rest/v1/co_portal_admin') return json([]);
      if (u.pathname.endsWith('/co_aspa_club_lookup_ref')) {
        assert.ok([ref, 'parceiro.teste'].includes(b.p_ref));
        return json({ valid: true, name: 'Parceiro Teste' });
      }
      if (u.pathname.endsWith('/co_aspa_guest_booking')) {
        events.push({ ...b, rpc: 'guest' });
        if (b.p_action === 'claim') {
          assert.equal(b.p_actor, actor);
          assert.equal(b.p_data.email, email);
          return json({ linked: 0 });
        }
        if (b.p_action === 'reserve') {
          assert.equal(b.p_actor, null);
          if (!b.p_data.email) return json({ code: 'P0001', message: 'Informe o e-mail.' }, 409);
          return json(held());
        }
      }
      if (u.pathname.endsWith('/co_aspa_loyalty')) {
        assert.equal(b.p_action, 'dashboard');
        assert.equal(b.p_actor, actor);
        events.push({ ...b, rpc: 'loyalty' });
        return json({ vouchers: [] });
      }
      if (u.pathname.endsWith('/co_aspa_club')) {
        events.push({ ...b, rpc: 'club' });
        assert.equal(b.p_actor, actor);
        return json(b.p_action === 'reserve' ? held() : { ok: true });
      }
      if (u.pathname.endsWith('/co_aspa_booking_plate')) {
        assert.equal(b.p_action, 'reserve');
        assert.equal(b.p_actor, null);
        events.push({ ...b, rpc: 'public' });
        return json(held());
      }
      if (u.pathname.endsWith('/co_aspa_agenda') && b.p_action === 'save_link') return json({ ok: true });
    }
    if (u.hostname === 'api.checkout.infinitepay.io') {
      assert.equal(u.pathname, '/links');
      assert.equal(b.handle, 'autospaoliveira');
      assert.equal(b.order_nsu, id);
      assert.equal(b.items[0].price, 20000);
      assert.equal(b.options.single_payment, true);
      assert.equal(b.customer_name, undefined);
      assert.equal(b.phone, undefined);
      assert.equal(b.plate, undefined);
      links.push(b);
      return json({ url: 'https://checkout.infinitepay.io/test' });
    }
    throw Error('Unexpected network: ' + url);
  };
  await import('data:text/javascript;base64,' + Buffer.from(js).toString('base64'));
  async function call(body, logged = false) {
    const r = await handler(new Request('https://mock.supabase.test/functions/v1/auto-spa-agenda', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', ...(logged ? { Authorization: 'Bearer mockJWT' } : {}) },
      body: JSON.stringify(body)
    }));
    return { status: r.status, body: await r.json() };
  }
  for (const code of [ref, 'parceiro.teste']) {
    const r = await call({ action: 'club_referral_lookup', code });
    assert.equal(r.status, 200);
    assert.equal(r.body.name, 'Parceiro Teste');
  }
  assert.equal((await call({ action: 'club_referral_lookup', code: 'invalid space' })).status, 400);
  assert.equal((await call({ action: 'club_profile', mode: 'partner', display_name: 'Teste', consent: true })).status, 401);
  assert.equal((await call({ action: 'club_dashboard' })).status, 401);
  assert.equal(events.length, 0);
  let r = await call({ action: 'club_dashboard', member_id: id }, true);
  assert.equal(r.status, 200);
  assert.deepEqual(events.map(e => e.rpc), ['guest', 'club', 'loyalty']);
  assert.deepEqual(events.find(e => e.rpc === 'club').p_data, {});
  assert.deepEqual(r.body.guest_claim, { linked: 0 });
  assert.deepEqual(r.body.loyalty, { vouchers: [] });
  r = await call({ action: 'club_profile', mode: 'partner', display_name: 'Teste', username: 'parceiro.teste', consent: true, pix_key: ref, member_id: id }, true);
  assert.equal(r.status, 200);
  assert.equal(events.at(-1).p_action, 'profile');
  assert.equal(events.at(-1).p_data.username, 'parceiro.teste');
  assert.equal(events.at(-1).p_data.member_id, undefined);
  assert.equal((await call({ action: 'club_admin_prepare_pix', member_code: ref, cycle: '2026-12-01', reward_kind: 'renewal' }, true)).status, 403);
  confirmed = false;
  assert.equal((await call({ action: 'club_dashboard' }, true)).status, 403);
  confirmed = true;
  const b = { action: 'reserve', id, token, service_id: id, expected_cents: 20000,
    referral_code: ref, phone: '(14) 99999-9999', customer_name: 'Teste', vehicle: 'Teste', plate: 'ABC1D23', slots: [] };
  const before = links.length;
  r = await call(b);
  assert.equal(r.status, 409);
  assert.equal(links.length, before);
  r = await call({ ...b, guest_email: email });
  assert.equal(r.status, 200);
  assert.equal(events.at(-1).rpc, 'guest');
  assert.equal(events.at(-1).p_data.referral_code, ref);
  assert.equal(events.at(-1).p_data.email, email);
  assert.equal(events.at(-1).p_data.plate, 'ABC1D23');
  r = await call(b, true);
  assert.equal(r.status, 200);
  assert.equal(events.at(-1).rpc, 'club');
  assert.equal(events.at(-1).p_data.referral_code, ref);
  assert.equal(events.at(-1).p_data.plate, 'ABC1D23');
  const { referral_code, ...plain } = b;
  r = await call(plain);
  assert.equal(r.status, 200);
  assert.equal(events.at(-1).rpc, 'public');
  assert.equal((await call({ action: 'club_admin_summary', day: '2026-12-21' }, true)).status, 403);
  r = await call({ action: 'club_book_bonus', id, day: '2026-12-22', slot: 42,
    customer_name: 'Teste', phone: '(14) 99999-9999', vehicle: 'Teste', member_id: token }, true);
  assert.equal(r.status, 200);
  assert.equal(events.at(-1).p_actor, actor);
  assert.equal(events.at(-1).p_data.member_id, undefined);
  assert.equal(events.at(-1).p_data.phone, '5514999999999');
  assert.equal(links.length, before + 3);
  console.log('Club Edge: consulta de indicação, visitante, conta verificada, fidelidade, autorização, resgate e checkout simulados: OK');
})().catch(e => { console.error(e); process.exitCode = 1; });
