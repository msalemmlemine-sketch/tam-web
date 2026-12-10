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
    const auth = req.headers.get('Authorization');
    if (!auth) return json({ error: 'Unauthorized' }, 401);
    const url = Deno.env.get('SUPABASE_URL')!;
    const caller = createClient(url, Deno.env.get('SUPABASE_ANON_KEY')!, {
      global: { headers: { Authorization: auth } },
    });
    const admin = createClient(url, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!);
    const { data: { user } } = await caller.auth.getUser();
    if (!user) return json({ error: 'Unauthorized' }, 401);
    const { data: actor } = await admin.from('profiles').select('role,is_active').eq('id', user.id).maybeSingle();
    if (!actor?.is_active || !['administrator', 'admin', 'organization_secretary'].includes(actor.role)) {
      return json({ error: 'Forbidden' }, 403);
    }

    const body = await req.json();
    const memberUuid = String(body.member_sync_uuid ?? '').toLowerCase();
    if (!uuid.test(memberUuid)) return json({ error: 'Invalid member identifier' }, 400);
    const { data: member, error: memberError } = await admin.from('members')
      .select('sync_uuid, name, guide').eq('sync_uuid', memberUuid).eq('is_archived', false).maybeSingle();
    if (memberError) throw memberError;
    if (!member) return json({ error: 'Member is not eligible' }, 404);

    const lookup = async () => {
      const { data, error } = await admin.from('profiles').select('id,username')
        .eq('member_sync_uuid', memberUuid).maybeSingle();
      if (error) throw error;
      return data;
    };
    const existing = await lookup();
    if (existing) return json({ ok: true, user_id: existing.id, username: existing.username });
    // A member starts with a unique non-recoverable secret. A verified
    // administrator can issue replacement temporary credentials separately.
    const password = `${crypto.randomUUID()}${crypto.randomUUID()}`;
    const guide = (member.guide ?? '').trim().toLowerCase();
    const fallback = `tam-member-${memberUuid}`;
    const choices = /^[a-z0-9][a-z0-9._-]{0,44}$/.test(guide) ? [guide, fallback] : [fallback];
    for (const username of choices) {
      const { data, error } = await admin.auth.admin.createUser({
        email: `${username}@tam.local`, password, email_confirm: true,
        user_metadata: { username, display_name: member.name },
        app_metadata: { tam_purpose: 'member_provisioning', tam_member_sync_uuid: memberUuid },
      });
      const linked = await lookup();
      if (linked) return json({ ok: true, user_id: linked.id, username: linked.username });
      if (!error && data.user) {
        // Migration/trigger not installed as expected: do not keep an unlinked login.
        await admin.auth.admin.deleteUser(data.user.id);
        return json({ error: 'Account migration is required' }, 503);
      }
    }
    return json({ error: 'Could not create a uniquely linked member account' }, 409);
  } catch (error) {
    console.error('member provisioning failed', String(error));
    return json({ error: 'Member provisioning failed' }, 500);
  }
});
