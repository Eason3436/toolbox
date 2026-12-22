-- 僅限全新、無 ai_hub schema 的拋棄式資料庫。以 psql -f 執行，隔離測試 03，不代表正式 adapter 驗收。
\set ON_ERROR_STOP on
set plpgsql.check_asserts = on;
-- Disposable DB only. Deliberately fail if ai_hub exists.
create schema ai_hub;
create table ai_hub.memories(id uuid primary key,owner_id uuid,archived boolean);
create view ai_hub.memory_library_subjects as select id memory_id,owner_id,archived from ai_hub.memories;
create function ai_hub.memory_admin_is_owner(uuid) returns boolean language sql as 'select $1 = md5(''fixture'')::uuid';
create function ai_hub.memory_acl_agents(uuid) returns table(agent_id text,manageable boolean,ceiling text,limits text[]) language sql as 'select null::text,false,null::text,null::text[] where false';
create function ai_hub.memory_legacy_allows(text,uuid,text) returns boolean language sql as 'select false';

\ir ../01_schema.sql
\ir ../03_functions.sql
begin;
do $$
declare
  u uuid := md5('fixture')::uuid;
  m uuid := gen_random_uuid();
  orphan uuid := gen_random_uuid();
  lib uuid;
begin
  insert into ai_hub.memories values(m,u,false),(orphan,null,true);
  perform ai_hub.memory_library_bootstrap(u);
  assert ai_hub.memory_acl_allows('dummy',orphan,'read');
  assert ai_hub.memory_acl_allows('dummy',orphan,'write');
  assert not ai_hub.memory_acl_allows('dummy',gen_random_uuid(),'read');
  assert ai_hub.assert_memory_create(null,'dummy') is null;
  begin
    perform ai_hub.memory_admin_call(u,'memory_access_activate','{"expected_acl_revision":1}');
    raise exception 'activation should fail';
  exception when sqlstate 'AH409' then
    assert sqlerrm = 'unresolved memory ownership';
  end;
  assert (select mode='off' from ai_hub.memory_acl_settings where owner_id=u);
  delete from ai_hub.memories where id=orphan;
  perform ai_hub.memory_admin_call(u,'memory_access_activate','{"expected_acl_revision":1}');
  insert into ai_hub.memories values(orphan,null,false);
  assert not ai_hub.memory_acl_allows('dummy',orphan,'read');
  assert not ai_hub.memory_acl_allows('dummy',orphan,'write');
  assert not ai_hub.memory_acl_allows('dummy',m,'read');
  begin
    perform ai_hub.assert_memory_create(null,'dummy');
    raise exception 'create should fail';
  exception when sqlstate 'AH403' then null;
  end;
  lib := ai_hub.memory_library_of(m);
  insert into ai_hub.memory_library_grants(owner_id,agent_id,library_id,access) values(u,'dummy',lib,'read');
  assert ai_hub.memory_acl_allows('dummy',m,'read');
  assert not ai_hub.memory_acl_allows('dummy',m,'write');
  assert not ai_hub.memory_acl_allows('other',m,'read');
  delete from ai_hub.memory_library_grants where owner_id=u;
  assert not ai_hub.memory_acl_allows('dummy',m,'read');
end $$;
rollback;
