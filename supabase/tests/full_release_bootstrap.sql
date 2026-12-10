-- For a fresh disposable PostgreSQL database only, never Supabase production.
create schema auth;
create table auth.users(
 id uuid primary key, email text, raw_user_meta_data jsonb,
 raw_app_meta_data jsonb, encrypted_password text
);
create function auth.uid() returns uuid language sql stable as $$
 select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid
$$;
grant usage on schema auth to authenticated, anon;
create publication supabase_realtime;
