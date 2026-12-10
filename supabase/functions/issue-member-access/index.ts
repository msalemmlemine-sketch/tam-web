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
      const temporaryPassword = Array.from(crypto.getRandomValues(new Uint8Array(18)), x => x.toString(16).padStart(2,'0')).join('');
      const { data, error } = await admin.auth.admin.createUser({
        email: candidate.login_name + '@tam.local', email_confirm: true,
        password: temporaryPassword,
        app_metadata: { tam_purpose: 'staff_issued_member', tam_member_sync_uuid: candidate.member_key, tam_issued_by: user.id },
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

    return json({ error: 'Unsupported account action' }, 400);
  } catch (_) {
    return json({ error: 'Account administration failed' }, 500);
  }
});
