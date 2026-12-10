import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

const cors = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Cache-Control': 'no-store',
};
const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), {
  status, headers: { ...cors, 'Content-Type': 'application/json' },
});
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const staff = ['administrator', 'organization_secretary', 'finance_secretary', 'regional_captain'];

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response(null, { status: 204, headers: cors });
  if (req.method !== 'POST') return json({ error: 'Method not allowed' }, 405);
  try {
    const authorization = req.headers.get('Authorization');
    if (!authorization) return json({ error: 'Unauthorized' }, 401);
    const url = Deno.env.get('SUPABASE_URL')!;
    const caller = createClient(url, Deno.env.get('SUPABASE_ANON_KEY')!, {
      global: { headers: { Authorization: authorization } },
    });
    const admin = createClient(url, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!);
    const { data: { user } } = await caller.auth.getUser();
    if (!user) return json({ error: 'Unauthorized' }, 401);
    const { data: actor } = await admin.from('profiles').select('role,is_active')
      .eq('id', user.id).maybeSingle();
    if (!actor?.is_active || !['administrator','admin'].includes(actor.role)) {
      return json({ error: 'Administrator permission required' }, 403);
    }
    const body = await req.json();
    if (body.action === 'list_pending_members' || body.action === 'issue_member') {
      const issuing = body.action === 'issue_member';
      const target = String(body.member_key ?? '');
      if (issuing && !uuid.test(target)) return json({ error: 'Invalid member' }, 400);
      const { data: candidates, error: listError } = await caller.rpc(
        'tam_members_awaiting_credentials', { target: issuing ? target : null });
      if (listError) return json({ error: 'Member-account migration is required' }, 503);
      if (!issuing) return json({ ok: true, members: candidates });
      const candidate = candidates?.[0];
      if (!candidate) return json({ error: 'Member is no longer eligible, or already has an account' }, 409);
      // Generated server-side, returned once to the authenticated manager.
      const temporaryPassword = crypto.randomUUID() + crypto.randomUUID();
      const { data, error } = await admin.auth.admin.createUser({
        email: candidate.login_name + '@tam.local', email_confirm: true,
        password: temporaryPassword,
        app_metadata: { tam_purpose: 'staff_issued_member', tam_member_sync_uuid: candidate.member_key },
      });
      if (error || !data?.user) return json({ error: 'Account creation was not confirmed' }, 409);
      const { data: created, error: verification } = await admin.from('profiles')
        .select('role,username,member_sync_uuid,is_active,must_change_password').eq('id', data.user.id).maybeSingle();
      if (verification) return json({ error: 'Account was created but could not be verified; refresh the list' }, 503);
      if (created?.role !== 'member' || created.username !== candidate.login_name ||
          created.member_sync_uuid !== candidate.member_key || !created.is_active || !created.must_change_password) {
        await admin.auth.admin.deleteUser(data.user.id);
        return json({ error: 'Account migration is required' }, 503);
      }
      return json({ ok: true, username: created.username, temporary_password: temporaryPassword });
    }

    // This verifies the schema without exposing or modifying another account.
    const versionProbe = await caller.rpc('tam_members_awaiting_credentials', {
      target: 'ffffffff-ffff-ffff-ffff-ffffffffffff',
    });
    if (versionProbe.error) return json({ error: 'Account migration is required' }, 503);

    if (body.action === 'reset_password') {
      const target = String(body.target_user_id ?? '');
      const password = String(body.new_password ?? '');
      if (!uuid.test(target) || target === user.id || password.length < 8 || password.length > 128) {
        return json({ error: 'Invalid password request' }, 400);
      }
      const { data: profile, error: profileError } = await admin.from('profiles')
        .select('id').eq('id', target).maybeSingle();
      if (profileError) throw profileError;
      if (!profile) return json({ error: 'Account not found' }, 404);
      const { data: current, error: lookupError } = await admin.auth.admin.getUserById(target);
      if (lookupError || !current.user) return json({ error: 'Account not found' }, 404);
      const { error } = await admin.auth.admin.updateUserById(target, {
        password, app_metadata: {
          ...current.user.app_metadata, tam_temporary_password_issuance: crypto.randomUUID(),
        },
      });
      if (error) throw error;
      return json({ ok: true });
    }

    if (body.action === 'create_user') {
      const username = String(body.username ?? body.email ?? '').trim().toLowerCase();
      const displayName = String(body.display_name ?? '').trim();
      const password = String(body.password ?? '');
      const role = String(body.role ?? '');
      if (!/^[a-z0-9][a-z0-9._-]{0,44}(?:@[a-z0-9.-]+\.[a-z]{2,})?$/.test(username) ||
          !displayName || displayName.length > 120 || password.length < 8 || password.length > 128 ||
          !staff.includes(role)) return json({ error: 'Invalid staff account details' }, 400);
      const email = username.includes('@') ? username : `${username}@tam.local`;
      const { data, error } = await admin.auth.admin.createUser({
        email, password, email_confirm: true,
        user_metadata: { username, display_name: displayName },
        app_metadata: { tam_purpose: 'admin_staff_creation', tam_role: role },
      });
      if (error) throw error;
      const { data: profile, error: profileError } = await admin.from('profiles')
        .select('role,must_change_password').eq('id', data.user.id).maybeSingle();
      if (profileError || profile?.role !== role || !profile.must_change_password) {
        await admin.auth.admin.deleteUser(data.user.id);
        return json({ error: 'Account migration is required' }, 503);
      }
      return json({ ok: true });
    }
    return json({ error: 'Unsupported account action' }, 400);
  } catch (_) {
    return json({ error: 'Account administration failed' }, 500);
  }
});
