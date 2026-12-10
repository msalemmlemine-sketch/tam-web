-- Disposable CI PostgreSQL instance only. Never run on production.
create role anon;
create role authenticated;
create schema auth;
create function auth.uid() returns uuid language sql stable as $$
 select nullif(current_setting('request.jwt.claim.sub', true),'')::uuid
$$;
grant usage on schema auth to authenticated;
create table public.profiles(id uuid primary key, role text not null,is_active boolean not null,
 must_change_password boolean not null default false,member_sync_uuid uuid);
create table public.districts(id uuid primary key,name text not null);
create table public.institutions(id uuid primary key,name text not null,district_id uuid not null references public.districts(id));
create table public.members(id uuid primary key,sync_uuid uuid unique not null,institution_id uuid not null references public.institutions(id),
 name text not null,is_archived boolean not null default false,membership_status text not null default 'active',status_date date,joined_on date);
create table public.subscription_payments(id uuid primary key,member_id uuid references public.members(id),
 payment_year integer not null,payment_month integer,payment_date date,subscription_amount numeric not null,
 card_fee numeric default 0,total_amount numeric not null,created_at timestamptz not null default now(),direct_to_executive boolean default false,voided_at timestamptz);
create table public.audit_logs(actor_id uuid,actor_role text,action text,entity text,entity_id text,details jsonb);
create function public.current_role() returns text language sql stable security definer set search_path='' as $$
 select role from public.profiles where id=auth.uid() and is_active
$$;
insert into public.districts values ('00000000-0000-0000-0000-000000000091','D1'),('00000000-0000-0000-0000-000000000092','D2');
insert into public.institutions values ('00000000-0000-0000-0000-000000000001','A','00000000-0000-0000-0000-000000000091'),('00000000-0000-0000-0000-000000000002','B','00000000-0000-0000-0000-000000000092'),('00000000-0000-0000-0000-000000000003','C','00000000-0000-0000-0000-000000000091');
insert into public.members(id,sync_uuid,institution_id,name) values
 ('00000000-0000-0000-0000-000000000011','00000000-0000-0000-0000-000000000021','00000000-0000-0000-0000-000000000001','Rep A'),
 ('00000000-0000-0000-0000-000000000012','00000000-0000-0000-0000-000000000022','00000000-0000-0000-0000-000000000001','Member A'),
 ('00000000-0000-0000-0000-000000000013','00000000-0000-0000-0000-000000000023','00000000-0000-0000-0000-000000000002','Member B'),
 ('00000000-0000-0000-0000-000000000014','00000000-0000-0000-0000-000000000024','00000000-0000-0000-0000-000000000003','Member C');
insert into public.profiles(id,role,is_active,member_sync_uuid) values
 ('00000000-0000-0000-0000-000000000031','administrator',true,null),
 ('00000000-0000-0000-0000-000000000032','member',true,'00000000-0000-0000-0000-000000000021'),
 ('00000000-0000-0000-0000-000000000033','member',true,'00000000-0000-0000-0000-000000000023');
insert into public.subscription_payments(id,member_id,payment_year,payment_date,subscription_amount,total_amount,voided_at) values
 ('00000000-0000-0000-0000-000000000041','00000000-0000-0000-0000-000000000012',2026,'2026-01-02',100,100,null),
 ('00000000-0000-0000-0000-000000000042','00000000-0000-0000-0000-000000000013',2026,'2026-01-02',200,200,null),
 ('00000000-0000-0000-0000-000000000043','00000000-0000-0000-0000-000000000012',2026,'2026-01-03',500,500,now()),
 ('00000000-0000-0000-0000-000000000044','00000000-0000-0000-0000-000000000012',2025,'2025-01-03',500,500,null);
