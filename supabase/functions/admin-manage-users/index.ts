import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json' } });
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const staff = ['administrator', 'organization_secretary', 'finance_secretary', 'regional_captain'];

Deno.serve(async (req) => {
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
    const versionProbe = await caller.rpc('pending_member_provisions', {
      after_id: 'ffffffff-ffff-ffff-ffff-ffffffffffff',
    });
    if (versionProbe.error) return json({ error: 'Account migration is required' }, 503);
    const body = await req.json();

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
      const username = String(body.username ?? '').trim().toLowerCase();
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
  } catch (error) {
    console.error('account administration failed', String(error));
    return json({ error: 'Account administration failed' }, 500);
  }
});
