-- 照整合規格改過的 Agent 路徑替身：示範每種 RPC 要在哪裡加檢查，也讓測試能打「直接 ID、版本、圖譜、統計」。
create function ai_hub.t_search(p_agent text, p_query text) returns table (id uuid, title text, total bigint)
language sql volatile as $$
  select m.id, m.title, count(*) over () from ai_hub.memories m
  where m.title like '%' || p_query || '%' and not m.archived
    and ai_hub.project_memory_allowed(p_agent, m.id, 'read')
    and ai_hub.memory_acl_allows(p_agent, m.id, 'read') order by m.id;
$$;
create function ai_hub.t_legacy(p_agent text, p_memory uuid, p_need text) returns void language plpgsql as $$
begin
  if not ai_hub.project_memory_allowed(p_agent, p_memory, 'read') then raise exception 'memory not found' using errcode = 'AH403'; end if;
  if not ai_hub.project_memory_allowed(p_agent, p_memory, p_need) then raise exception 'not allowed' using errcode = 'AH403'; end if;
end $$;
create function ai_hub.t_get(p_agent text, p_memory uuid) returns text language plpgsql as $$
begin
  perform ai_hub.assert_memory_access(p_agent, p_memory, 'read');
  perform ai_hub.t_legacy(p_agent, p_memory, 'read');
  return (select content from ai_hub.memories where id = p_memory);
end $$;
create function ai_hub.t_version(p_agent text, p_memory uuid, p_revision integer) returns text language plpgsql as $$
begin
  perform ai_hub.assert_memory_access(p_agent, p_memory, 'read');
  perform ai_hub.t_legacy(p_agent, p_memory, 'read');
  return (select content from ai_hub.memory_versions where memory_id = p_memory and revision = p_revision);
end $$;
create function ai_hub.t_links(p_agent text) returns bigint language sql volatile as $$
  select count(*) from ai_hub.memory_links l
  where ai_hub.project_memory_allowed(p_agent, l.source, 'read') and ai_hub.project_memory_allowed(p_agent, l.target, 'read')
    and ai_hub.memory_acl_allows(p_agent, l.source, 'read') and ai_hub.memory_acl_allows(p_agent, l.target, 'read');
$$;
create function ai_hub.t_update(p_agent text, p_memory uuid, p_content text) returns void language plpgsql as $$
begin
  perform ai_hub.assert_memory_access(p_agent, p_memory, 'write');
  perform ai_hub.t_legacy(p_agent, p_memory, 'write');
  update ai_hub.memories set content = p_content, revision = revision + 1 where id = p_memory;
  insert into ai_hub.memory_versions select id, revision, content from ai_hub.memories where id = p_memory;
end $$;
create function ai_hub.t_create(p_owner uuid, p_agent text, p_title text, p_library uuid default null) returns uuid language plpgsql as $$
declare v_library uuid; v_id uuid;
begin
  v_library := ai_hub.assert_memory_create(p_owner, p_agent, p_library);
  insert into ai_hub.memories (owner_id, title, content) values (p_owner, p_title, 'new') returning id into v_id;
  perform ai_hub.memory_library_register(v_id, v_library);
  return v_id;
end $$;
