-- 測試用的假 schema，不是正式資料庫的樣子。全部是虛構資料。
create schema ai_hub;
do $$ begin
  create role anon nologin; create role authenticated nologin; create role service_role nologin;
exception when duplicate_object then null; end $$;
grant usage on schema ai_hub to service_role;

create table ai_hub.owners (user_id uuid primary key);
create table ai_hub.agents (
  id text, owner_id uuid, enabled boolean, expires_at timestamptz, manageable boolean, capabilities text[],
  primary key (owner_id, id));
create table ai_hub.memories (
  id uuid primary key default gen_random_uuid(), owner_id uuid not null, title text not null, content text not null,
  visibility text not null default 'personal', revision integer not null default 1, archived boolean not null default false);
create table ai_hub.memory_versions (memory_id uuid, revision integer, content text, primary key (memory_id, revision));
create table ai_hub.memory_links (source uuid, target uuid);
-- 既有的限定例外：limited 只能唯讀指定的 personal 記憶。
create table ai_hub.limited_reads (agent_id text, memory_id uuid);

create function ai_hub.project_memory_allowed(p_agent text, p_memory uuid, p_need text) returns boolean
language sql stable as $$
  select exists (
    select 1 from ai_hub.memories m join ai_hub.agents a on a.owner_id = m.owner_id and a.id = p_agent
    where m.id = p_memory and a.enabled and (a.expires_at is null or a.expires_at > now())
      and ((case p_need when 'write' then 'write_memory' else 'read_memory' end) = any (a.capabilities))
      and (p_agent <> 'limited' or m.visibility = 'shared'
           or (p_need = 'read' and exists (select 1 from ai_hub.limited_reads l where l.agent_id = p_agent and l.memory_id = m.id))));
$$;

insert into ai_hub.owners values ('00000000-0000-4000-8000-0000000000a1'), ('00000000-0000-4000-8000-0000000000b1');
insert into ai_hub.agents values
  ('alpha', '00000000-0000-4000-8000-0000000000a1', true, null, true, '{read_memory,write_memory}'),
  ('beta', '00000000-0000-4000-8000-0000000000a1', true, null, true, '{read_memory}'),
  ('limited', '00000000-0000-4000-8000-0000000000a1', true, null, true, '{read_memory}'),
  ('locked', '00000000-0000-4000-8000-0000000000a1', true, null, false, '{read_memory,write_memory}'),
  ('paused', '00000000-0000-4000-8000-0000000000a1', false, null, true, '{read_memory,write_memory}'),
  ('expired', '00000000-0000-4000-8000-0000000000a1', true, now() - interval '1 day', true, '{read_memory,write_memory}'),
  ('other', '00000000-0000-4000-8000-0000000000b1', true, null, true, '{read_memory,write_memory}');
insert into ai_hub.memories (id, owner_id, title, content) values
  ('00000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-0000000000a1', '虛構私人', 'P'),
  ('00000000-0000-4000-8000-000000000002', '00000000-0000-4000-8000-0000000000a1', '虛構課業', 'S'),
  ('00000000-0000-4000-8000-000000000003', '00000000-0000-4000-8000-0000000000a1', '虛構開發', 'D'),
  ('00000000-0000-4000-8000-000000000004', '00000000-0000-4000-8000-0000000000a1', '虛構課業二', 'S2'),
  ('00000000-0000-4000-8000-000000000009', '00000000-0000-4000-8000-0000000000b1', '虛構他人', 'O');
insert into ai_hub.memory_versions select id, 1, content from ai_hub.memories;
insert into ai_hub.memory_links values
  ('00000000-0000-4000-8000-000000000002', '00000000-0000-4000-8000-000000000001'),
  ('00000000-0000-4000-8000-000000000002', '00000000-0000-4000-8000-000000000003');
insert into ai_hub.limited_reads values ('limited', '00000000-0000-4000-8000-000000000002');
