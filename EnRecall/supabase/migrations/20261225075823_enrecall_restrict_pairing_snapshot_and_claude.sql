create schema enrecall_private;
revoke all on schema enrecall_private from public, anon, authenticated;
grant usage on schema enrecall_private to service_role;

-- Only approved devices live in ios_devices. Public signups cannot become devices.
lock table public.ios_devices in share row exclusive mode;
-- Fresh installs need no bootstrap identity. Existing deployments must privately
-- verify every legacy device before allowing it to keep sync access.
do $
declare verified text[] := string_to_array(current_setting('enrecall.verified_hashes', true), ',');
begin
 if exists (select from public.ios_devices where not coalesce(code_hash = any(verified), false))
 then raise exception 'Review legacy enrollment before migration (see backend README)'; end if;
end $;
alter table public.ios_devices add column pattern_editor boolean not null default false,
 add column claude_allowed boolean not null default false;
-- Editor and paid access require separate explicit owner approval.

create table enrecall_private.pending (
 code_hash text primary key, created_at timestamptz not null default now()
);
alter table enrecall_private.pending enable row level security;
revoke all on enrecall_private.pending from public, anon, authenticated, service_role;

create table enrecall_private.usage (
 scope text primary key, minute_start timestamptz not null, minute_count int not null,
 day_start date not null, day_count int not null, day_bytes bigint not null, day_tokens bigint not null
);
alter table enrecall_private.usage enable row level security;
revoke all on enrecall_private.usage from public, anon, authenticated;
grant select,insert,update on enrecall_private.usage to service_role;

-- Fixed UTC windows. Update the same row under a lock across all Edge instances.
create function enrecall_private.reserve(k text, b int, t int, rpm int, rpd int, bytes_cap bigint, token_cap bigint)
returns text language plpgsql security invoker set search_path='' as $$
declare
 m timestamptz := date_trunc('minute',statement_timestamp());
 d date := (statement_timestamp() at time zone 'UTC')::date;
 u enrecall_private.usage%rowtype;
begin
 insert into enrecall_private.usage values(k,m,0,d,0,0,0) on conflict do nothing;
 select * into strict u from enrecall_private.usage where scope=k for update;
 if m>u.minute_start then u.minute_start:=m; u.minute_count:=0; end if;
 if d>u.day_start then u.day_start:=d; u.day_count:=0; u.day_bytes:=0; u.day_tokens:=0; end if;
 if u.minute_count>=rpm then return 'rate_limited'; end if;
 if u.day_count>=rpd or u.day_bytes+b>bytes_cap or u.day_tokens+t>token_cap then return 'quota_exhausted'; end if;
 update enrecall_private.usage set minute_start=u.minute_start, minute_count=u.minute_count+1,
 day_start=u.day_start,day_count=u.day_count+1,day_bytes=u.day_bytes+b,day_tokens=u.day_tokens+t where scope=k;
 return 'ok';
end $$;
revoke all on function enrecall_private.reserve from public, anon, authenticated;
grant execute on function enrecall_private.reserve to service_role;

create or replace function public.ios_register_device(p_code text) returns void
language plpgsql security definer set search_path='' as $$
declare h text := public.ios_code_hash(p_code);
begin
 if h is null then raise exception 'invalid code' using errcode='22023'; end if;
 if exists(select from public.ios_devices where code_hash=h) then
   update public.ios_devices set last_seen=now() where code_hash=h and last_seen<now()-interval '1 minute';
   return;
 end if;
 -- Pending entries never grant access. Keep re-registration idempotent.
 if exists(select from enrecall_private.pending where code_hash=h and created_at>now()-interval '24 hours') then return; end if;
 if not pg_try_advisory_xact_lock(62241225,1) then raise sqlstate 'PT429' using message='retry later'; end if;
 delete from enrecall_private.pending where created_at<=now()-interval '24 hours';
 if (select count(*) from enrecall_private.pending)>=8 or
   enrecall_private.reserve('signup',0,0,3,8,0,0)<>'ok' then
   raise sqlstate 'PT429' using message='registration limited';
 end if;
 insert into enrecall_private.pending(code_hash) values(h) on conflict do nothing;
end $$;

create or replace function public.ios_push_snapshot(p_code text,p_payload jsonb) returns void
language plpgsql security definer set search_path='' as $$
declare h text := public.ios_code_hash(p_code); n int;
begin
 perform from public.ios_devices where code_hash=h for key share;
 if not found then raise sqlstate 'PT403' using message='device approval required'; end if;
 if (jsonb_typeof(p_payload)='object' and p_payload->'v'='1'::jsonb
   and jsonb_typeof(p_payload->'decks')='array' and jsonb_typeof(p_payload->'cards')='array'
   and jsonb_typeof(p_payload->'logs')='array') is not true then
   raise exception 'invalid snapshot' using errcode='22023';
 end if;
 n:=octet_length(p_payload::text);
 if n>2097152 then raise sqlstate 'PT413' using message='snapshot too large'; end if;
 if enrecall_private.reserve('snapshot:'||h,n,0,12,360,134217728,0)<>'ok' then
   raise sqlstate 'PT429' using message='snapshot limit';
 end if;
 insert into public.ios_snapshots(code_hash,payload,updated_at) values(h,p_payload,now())
 on conflict(code_hash) do update set payload=excluded.payload,updated_at=excluded.updated_at;
end $$;

create or replace function public.ios_claim_inbox(p_code text) returns setof public.ios_inbox
language plpgsql security definer set search_path='' as $$
declare h text := public.ios_code_hash(p_code);
begin
 perform from public.ios_devices where code_hash=h for key share;
 if not found then raise sqlstate 'PT403' using message='device approval required'; end if;
 return query delete from public.ios_inbox where code_hash=h returning *;
end $$;

create or replace function public.ios_unregister_device(p_code text) returns void
language plpgsql security definer set search_path='' as $$
declare h text := public.ios_code_hash(p_code);
begin
 if h is null then raise exception 'invalid code' using errcode='22023'; end if;
 delete from public.ios_devices where code_hash=h;
 delete from enrecall_private.pending where code_hash=h;
end $$;

create function public.ios_reserve_claude(p_hash text,p_bytes int,p_tokens int)
returns text language plpgsql security invoker set search_path='' as $$
declare result text;
begin
 if (p_bytes between 1 and 25165824 and p_tokens between 1 and 16000) is not true
 or not exists(select from public.ios_devices where code_hash=p_hash and claude_allowed)
 then return 'unauthorized'; end if;
 begin
  result:=enrecall_private.reserve('claude:global',p_bytes,p_tokens,24,150,536870912,2400000);
  if result<>'ok' then return result; end if;
  result:=enrecall_private.reserve('claude:'||p_hash,p_bytes,p_tokens,15,100,268435456,1600000);
  if result<>'ok' then raise sqlstate 'PT429'; end if;
 exception when sqlstate 'PT429' then return result;
 end;
 return 'ok';
end $$;
revoke all on function public.ios_reserve_claude from public,anon,authenticated;
grant execute on function public.ios_reserve_claude to service_role;
alter function public.ios_code_hash(text) set search_path='';
notify pgrst,'reload schema';
