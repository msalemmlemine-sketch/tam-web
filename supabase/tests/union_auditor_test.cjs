const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const {PGlite} = require('@electric-sql/pglite');

async function main() {
  const pg = new PGlite();
  try {
    await pg.exec(`
      CREATE ROLE anon;
      CREATE ROLE authenticated;
      CREATE SCHEMA auth;
      CREATE TABLE auth.users(id uuid PRIMARY KEY,email text,raw_user_meta_data jsonb,raw_app_meta_data jsonb,encrypted_password text);
      CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $f$
        SELECT nullif(current_setting('request.jwt.claim.sub',true),'')::uuid
      $f$;
      GRANT USAGE ON SCHEMA auth TO authenticated,anon;
      CREATE PUBLICATION supabase_realtime;
    `);
    const root = path.resolve(__dirname, '..');
    for (const f of fs.readdirSync(root).filter(f => f.endsWith('.sql')).sort()) {
      await pg.exec(fs.readFileSync(path.join(root,f),'utf8')
          .replace(/create extension if not exists pgcrypto\s*;/ig,''));
    }
    await pg.exec(`
      -- The live schema already has this column from the cancellation migration.
      ALTER TABLE public.subscription_payments ADD COLUMN IF NOT EXISTS voided_at timestamptz;
      GRANT SELECT, UPDATE ON public.profiles TO authenticated;
      GRANT SELECT, INSERT, UPDATE, DELETE ON public.members, public.subscription_payments,
        public.audit_logs TO authenticated;
      INSERT INTO auth.users VALUES
        ('00000000-0000-0000-0000-000000000001','owner@example.test','{}','{}'),
        ('00000000-0000-0000-0000-000000000002','auditor@example.test','{}','{}'),
        ('00000000-0000-0000-0000-000000000003','ordinary@example.test','{}','{}');
      UPDATE public.profiles SET role='administrator',is_active=true,must_change_password=false
        WHERE id='00000000-0000-0000-0000-000000000001';
      UPDATE public.profiles SET role='member',is_active=true,must_change_password=false
        WHERE id IN ('00000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000003');
      INSERT INTO public.districts(id,sync_uuid,name) VALUES
        ('10000000-0000-0000-0000-000000000001','11000000-0000-0000-0000-000000000001','District A'),
        ('10000000-0000-0000-0000-000000000002','11000000-0000-0000-0000-000000000002','District B');
      INSERT INTO public.institutions(id,sync_uuid,district_id,name) VALUES
        ('20000000-0000-0000-0000-000000000001','21000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001','School A'),
        ('20000000-0000-0000-0000-000000000002','21000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-000000000002','School B');
      INSERT INTO public.members(id,sync_uuid,district_id,institution_id,name) VALUES
        ('30000000-0000-0000-0000-000000000001','31000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001','20000000-0000-0000-0000-000000000001','A'),
        ('30000000-0000-0000-0000-000000000002','31000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-000000000002','20000000-0000-0000-0000-000000000002','B');
      INSERT INTO public.subscription_payments(id,sync_uuid,member_id,payment_year,subscription_amount) VALUES
        ('40000000-0000-0000-0000-000000000001','41000000-0000-0000-0000-000000000001','30000000-0000-0000-0000-000000000001',2026,100),
        ('40000000-0000-0000-0000-000000000002','41000000-0000-0000-0000-000000000002','30000000-0000-0000-0000-000000000002',2026,140);
      INSERT INTO public.tam_executive_annual_dues(member_sync_uuid,due_year)
        VALUES('31000000-0000-0000-0000-000000000002',2026);
      SET ROLE authenticated;
    `);
    const id = (n) => '00000000-0000-0000-0000-00000000000' + n;
    const actor = (n) => pg.query("SELECT set_config('request.jwt.claim.sub',$1,false)",[id(n)]);
    const toggle = (value) => pg.query('SELECT public.set_tam_union_auditor($1,$2) AS value',[id(2),value]);
    const memberNames = async () => (await pg.query('SELECT name FROM public.members ORDER BY name')).rows.map(r=>r.name);
    await actor(3);
    assert.deepEqual(await memberNames(), []);
    await assert.rejects(()=>toggle(true), /Administrator approval required/);
    assert.equal((await pg.query('UPDATE public.profiles SET is_union_auditor=true WHERE id=$1 RETURNING id',[id(3)])).rows.length,0);
    await actor(1);
    assert.equal((await toggle(true)).rows[0].value,true);
    await actor(2);
    assert.deepEqual(await memberNames(), ['A','B']);
    assert.equal((await pg.query('SELECT id FROM public.subscription_payments')).rows.length,2);
    assert.equal((await pg.query('SELECT public.tam_ledger_inputs(2026) AS v')).rows[0].v.annual_dues.length,1);
    assert.equal((await pg.query('SELECT role FROM public.profiles WHERE id=$1',[id(2)])).rows[0].role,'member');
    assert.equal((await pg.query('UPDATE public.members SET name=$1 RETURNING id',['edited'])).rows.length,0);
    assert.equal((await pg.query('DELETE FROM public.subscription_payments RETURNING id')).rows.length,0);
    await assert.rejects(()=>pg.query(`
      INSERT INTO public.subscription_payments(member_id,payment_year,subscription_amount)
      VALUES('30000000-0000-0000-0000-000000000001',2026,999)
    `),/row-level security|permission denied/);
    await assert.rejects(()=>pg.query(
      "SELECT public.payment_receipt_snapshot('41000000-0000-0000-0000-000000000001',true,100,'A')"
    ), /Receipt not available/);
    await assert.rejects(()=>toggle(false), /Administrator approval required/);
    await actor(1);
    await pg.query('UPDATE public.profiles SET must_change_password=true WHERE id=$1',[id(2)]);
    await actor(2);
    assert.deepEqual(await memberNames(),[]);
    await actor(1);
    await pg.query('UPDATE public.profiles SET must_change_password=false WHERE id=$1',[id(2)]);
    assert.equal((await toggle(false)).rows[0].value,false);
    await actor(2);
    assert.deepEqual(await memberNames(),[]);
    await actor(1);
    assert.deepEqual(await memberNames(), ['A','B']);
    console.log('PASS: global cross-district read, no writes, unchanged regular role, admin assignment, password gate and revocation');
  } finally { await pg.close(); }
}
main().catch(e=>{console.error(e);process.exitCode=1});
