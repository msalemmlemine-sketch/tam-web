import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json' } });

Deno.serve(async (req) => {
  if (req.method !== 'POST') return json({ error: 'Method not allowed' }, 405);
  try {
    const auth = req.headers.get('Authorization');
    if (!auth) return json({ error: 'Unauthorized' }, 401);
    const url = Deno.env.get('SUPABASE_URL')!;
    const anon = Deno.env.get('SUPABASE_ANON_KEY')!;
    const service = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;
    const caller = createClient(url, anon, { global: { headers: { Authorization: auth } } });
    const admin = createClient(url, service);
    const { data: { user } } = await caller.auth.getUser();
    if (!user) return json({ error: 'Unauthorized' }, 401);
    const { data: profile } = await admin.from('profiles').select('role,is_active').eq('id', user.id).maybeSingle();
    if (!profile?.is_active || !['administrator','admin'].includes(profile.role)) return json({ error: 'Forbidden' }, 403);
    const body = await req.json();
    const targetUserId = String(body.user_id || '');
    const password = String(body.new_password ?? '');
    if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(targetUserId) ||
        targetUserId === user.id || password.length < 8 || password.length > 128) {
      return json({ error: 'Invalid password request' }, 400);
    }
    const versionProbe = await caller.rpc('pending_member_provisions', {
      after_id: 'ffffffff-ffff-ffff-ffff-ffffffffffff',
    });
    if (versionProbe.error) return json({ error: 'Account migration is required' }, 503);
    const { data: target, error } = await admin.from('profiles')
      .select('id').eq('id', targetUserId).maybeSingle();
    if (error) throw error;
    if (!target) return json({ error: 'Account not found' }, 404);
    const { data: current, error: lookupError } = await admin.auth.admin.getUserById(targetUserId);
    if (lookupError || !current.user) return json({ error: 'Account not found' }, 404);
    const updated = await admin.auth.admin.updateUserById(targetUserId, {
      password, app_metadata: {
        ...current.user.app_metadata, tam_temporary_password_issuance: crypto.randomUUID(),
      },
    });
    if (updated.error) throw updated.error;
    return json({ ok: true });
  } catch (e) {
    console.error('credential reset failed', String(e));
    return json({ error: 'Credential reset failed' }, 500);
  }
});
