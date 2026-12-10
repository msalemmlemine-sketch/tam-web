const assert = require('node:assert/strict');
const fs = require('node:fs');
const { PGlite } = require('@electric-sql/pglite');
const sql = fs.readFileSync(__dirname + '/../013_member_activation_only.sql','utf8');
const id = n => 'dfca0b33-10d0-41e8-9bd2-' + String(n).padStart(12,'0');
async function run(memberIdType) {
  const db = new PGlite();
  const addUser = (n, address, userMeta = {}, appMeta = {}) => db.query(
    'insert into auth.users values ($1,$2,$3,$4)',
    [id(n),address,JSON.stringify(userMeta),JSON.stringify(appMeta)]
  );
  await db.exec(`
    create role anon; create role authenticated;
    create schema auth;
    create table auth.users(id uuid primary key, email text unique, raw_user_meta_data jsonb, raw_app_meta_data jsonb);
    create function auth.uid() returns uuid language sql stable
      as $$ select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid $$;
    create table public.members(id uuid primary key, sync_uuid uuid unique, legacy_id int,
       name text not null, guide text, is_archived boolean, membership_status text);
    create table public.profiles(id uuid primary key references auth.users,username text unique,
       display_name text,role text,is_active boolean,must_change_password boolean,
       member_id ${memberIdType}, member_sync_uuid uuid unique);
    insert into public.members values
      ('${id(10)}','${id(20)}',101,'مؤهل','Eligible',false,'active'),
      ('${id(11)}','${id(21)}',102,'بلا دليل','',false,'active'),
      ('${id(12)}','${id(22)}',103,'مكرر 1','duplicate',false,'active'),
      ('${id(13)}','${id(23)}',104,'مكرر 2',' DUPLICATE ',false,'active'),
      ('${id(14)}','${id(24)}',105,'قديم','archived',true,'active'),
      ('${id(15)}','${id(25)}',106,'مرتبط','linked',false,'active');
    insert into auth.users values ('${id(30)}','present@tam.local','{}','{}');
    insert into public.profiles values ('${id(30)}','present','مرتبط','member',true,false,
      '${memberIdType === 'uuid' ? id(15) : 106}', null);
  `);
  await db.exec(`create function public.existing_profile() returns trigger language plpgsql as $fn$
  begin insert into public.profiles(id,display_name,role,is_active,must_change_password)
    values(new.id, 'legacy trigger', 'member', true, false); return new; end $fn$;
  create trigger on_auth_user_created after insert on auth.users for each row execute function public.existing_profile();`);
  await db.exec(sql);
  await db.exec(sql); // idempotent deployment
  const rows = async () => (await db.query('select login_name from public.tam_members_awaiting_credentials()')).rows;
  const role = async n => db.exec(`reset role; set role authenticated; select set_config('request.jwt.claim.sub','${id(n)}',false)`);
  const profile = async n => (await db.query('select role,is_active,must_change_password,member_id,member_sync_uuid from public.profiles where id=$1',[id(n)])).rows[0];
  await addUser(1,'staff-test@tam.local',{display_name:'إدارة'},{});
  await db.query("update public.profiles set role='administrator' where id=$1",[id(1)]);
  await addUser(2,'unassigned@tam.local',{role:'member', display_name:'مستخدم غير مرتبط'});
  assert.equal((await profile(2)).is_active,true); // Existing account behavior is unchanged.
  await role(2); await assert.rejects(rows(), /Administrator required/);
  await role(1); assert.deepEqual(await rows(),[{login_name:'eligible'}]);
  await db.exec('reset role');
  await addUser(3,'eligible@tam.local',{}, {tam_purpose:'staff_issued_member',tam_member_sync_uuid:id(20),tam_issued_by:id(1)});
  assert.deepEqual(await profile(3), {
    role:'member', is_active:true, must_change_password:true,
    member_sync_uuid:id(20), member_id:memberIdType === 'uuid' ? id(10) : 101
  });
  await role(1); assert.deepEqual(await rows(),[]);
  await db.exec('reset role');
  await assert.rejects(addUser(8,'else@tam.local',{}, {tam_purpose:'staff_issued_member',tam_member_sync_uuid:id(20),tam_issued_by:id(2)}),/Administrator required/);
  await assert.rejects(addUser(4,'duplicate@tam.local',{}, {tam_purpose:'staff_issued_member',tam_member_sync_uuid:id(22),tam_issued_by:id(1)}),/ambiguous/);
  await assert.rejects(addUser(5,'linked@tam.local',{}, {tam_purpose:'staff_issued_member',tam_member_sync_uuid:id(25),tam_issued_by:id(1)}),/already linked/);
  assert.equal((await db.query('select count(*)::int count from auth.users')).rows[0].count,4);
  await db.close();
}
(async()=>{await run('integer');await run('uuid');console.log('Activations: PostgreSQL tests passed for both legacy and current member links.')})().catch(e=>{console.error(e);process.exit(1)});
