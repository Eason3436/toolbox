-- 集中授權與管理函式。錯誤碼：AH400 → HTTP 400、AH403 → 403、AH409 → 409。
begin;

create function ai_hub.memory_library_bootstrap(p_owner uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  insert into ai_hub.memory_acl_settings (owner_id) values (p_owner) on conflict do nothing;
  insert into ai_hub.memory_libraries (owner_id, kind, name)
  select p_owner, d.kind, d.name
  from (values ('private', '私人'), ('schoolwork', '課業'), ('development', '開發'), ('unclassified', '未分類')) d (kind, name)
  where not exists (select 1 from ai_hub.memory_libraries l where l.owner_id = p_owner and l.kind = d.kind)
  on conflict do nothing;
end $$;

-- 記憶目前的記憶庫；沒有分類過就是「未分類」。
create function ai_hub.memory_library_of(p_memory uuid) returns uuid
language sql stable security definer set search_path = '' as $$
  select coalesce(i.library_id, u.id)
  from ai_hub.memory_library_subjects s
  left join ai_hub.memory_library_items i on i.memory_id = s.memory_id and i.owner_id = s.owner_id
  left join ai_hub.memory_libraries u on u.owner_id = s.owner_id and u.kind = 'unclassified'
  where s.memory_id = p_memory;
$$;

create function ai_hub.memory_acl_rank(p_access text) returns integer
language sql immutable set search_path = '' as $$
  select case p_access when 'write' then 2 when 'read' then 1 else 0 end;
$$;

-- 已設定的權限，不看 mode（試算用）。擁有者以記憶本身為準，呼叫端傳不進來。
create function ai_hub.memory_acl_configured(p_agent text, p_memory uuid) returns text
language sql stable security definer set search_path = '' as $$
  select coalesce((
    select g.access
    from ai_hub.memory_library_subjects s
    join ai_hub.memory_library_grants g
      on g.owner_id = s.owner_id and g.agent_id = p_agent and g.library_id = ai_hub.memory_library_of(s.memory_id)
    where s.memory_id = p_memory
  ), 'deny');
$$;

-- 讀取路徑的 WHERE 條件：列表、搜尋、語意索引、圖譜節點與連線兩端、版本、統計、匯出都用這一個。
-- 只能縮限：回傳 true 之後仍要通過原本的 scope、profile、身分、visibility 檢查。
create function ai_hub.memory_acl_allows(p_agent text, p_memory uuid, p_need text) returns boolean
language sql stable security definer set search_path = '' as $$
  select case
    when p_need is null or p_need not in ('read', 'write') then false
    else coalesce((
      select t.mode = 'off'
          or ai_hub.memory_acl_rank(ai_hub.memory_acl_configured(p_agent, p_memory)) >= ai_hub.memory_acl_rank(p_need)
      from ai_hub.memory_library_subjects s
      join ai_hub.memory_acl_settings t on t.owner_id = s.owner_id
      where s.memory_id = p_memory
    -- 尚未導入的具名擁有者維持原行為。無法歸屬時，只要有人啟用就拒絕。
    ), exists (select 1 from ai_hub.memory_library_subjects s where s.memory_id = p_memory
      and (s.owner_id is not null or not exists (
        select 1 from ai_hub.memory_acl_settings active where active.mode = 'enforce'
      )))) end;
$$;

-- 單筆存取的入口。沒有讀取權限時跟「不存在」同一個訊息，不洩漏 ID 是否存在。
-- 寫入會鎖住設定列：權限撤銷或移動提交之後，還沒完成檢查的寫入一定看得到新設定。
create function ai_hub.assert_memory_access(p_agent text, p_memory uuid, p_need text) returns void
language plpgsql volatile security definer set search_path = '' as $$
begin
  if p_need = 'write' then
    perform 1 from ai_hub.memory_acl_settings t
    where t.owner_id = (select s.owner_id from ai_hub.memory_library_subjects s where s.memory_id = p_memory)
    for share;
  end if;
  if not ai_hub.memory_acl_allows(p_agent, p_memory, 'read') then
    raise exception 'memory not found' using errcode = 'AH403';
  end if;
  if not ai_hub.memory_acl_allows(p_agent, p_memory, p_need) then
    raise exception 'memory library is read-only for this agent' using errcode = 'AH403';
  end if;
end $$;

-- Agent 新增記憶前呼叫；回傳要登記的記憶庫（mode = off 且沒指定時是 null）。
-- 沒指定記憶庫＝未分類，所以舊 client 只有在「未分類」有讀寫權限時才能繼續新增。
create function ai_hub.assert_memory_create(p_owner uuid, p_agent text, p_library uuid default null) returns uuid
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_mode text;
  v_library uuid;
begin
  if p_owner is null and exists (
    select 1 from ai_hub.memory_acl_settings t where t.mode = 'enforce'
  ) then
    raise exception 'owner required' using errcode = 'AH403';
  end if;
  select t.mode into v_mode from ai_hub.memory_acl_settings t where t.owner_id = p_owner for share;
  if coalesce(v_mode, 'off') = 'off' and p_library is null then return null; end if;
  select l.id into v_library from ai_hub.memory_libraries l
  where l.owner_id = p_owner and (l.id = p_library or (p_library is null and l.kind = 'unclassified'));
  if v_library is null or (coalesce(v_mode, 'off') = 'enforce' and not exists (
    select 1 from ai_hub.memory_library_grants g
    where g.owner_id = p_owner and g.agent_id = p_agent and g.library_id = v_library and g.access = 'write'
  )) then
    raise exception 'no writable memory library; pass an allowed library_id' using errcode = 'AH403';
  end if;
  return v_library;
end $$;

-- 新記憶寫入後，在同一個交易登記記憶庫。已經分類過的記憶不會被改（移動只能走 memory_admin_call）。
create function ai_hub.memory_library_register(p_memory uuid, p_library uuid) returns void
language plpgsql volatile security definer set search_path = '' as $$
begin
  if p_library is null then return; end if;
  insert into ai_hub.memory_library_items (memory_id, owner_id, library_id)
  select s.memory_id, s.owner_id, p_library from ai_hub.memory_library_subjects s where s.memory_id = p_memory
  on conflict (memory_id) do nothing;
end $$;

-- App 畫面要的全部資料：記憶庫、Agent 矩陣、有效上限、試算影響、最近稽核。
create function ai_hub.memory_access_snapshot(p_owner uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'mode', t.mode,
    'acl_revision', t.acl_revision,
    'activated_at', t.activated_at,
    -- 無法歸屬的記憶筆數：不是 0 就不能啟用（只回筆數，不回內容）。
    'unowned_count', (select count(*) from ai_hub.memory_library_subjects s where s.owner_id is null),
    'libraries', (
      select jsonb_agg(jsonb_build_object('id', l.id, 'kind', l.kind, 'name', l.name, 'revision', l.revision,
                                          'count', coalesce(c.n, 0))
                       order by array_position(array['private', 'schoolwork', 'development', 'custom', 'unclassified'], l.kind),
                                l.created_at, l.id)
      from ai_hub.memory_libraries l
      left join (select ai_hub.memory_library_of(s.memory_id) as library_id, count(*) as n
                 from ai_hub.memory_library_subjects s
                 where s.owner_id = p_owner and not s.archived group by 1) c on c.library_id = l.id
      where l.owner_id = p_owner),
    'agents', (
      select coalesce(jsonb_agg(jsonb_build_object(
               'agent_id', a.agent_id, 'manageable', a.manageable, 'ceiling', a.ceiling, 'limits', a.limits,
               'grants', (select coalesce(jsonb_object_agg(g.library_id, g.access), '{}'::jsonb)
                          from ai_hub.memory_library_grants g where g.owner_id = p_owner and g.agent_id = a.agent_id),
               'impact', case when t.mode = 'off' then (
                 select jsonb_build_object(
                   'readable_now', count(*) filter (where x.r),
                   'readable_after', count(*) filter (where x.r and x.rank >= 1),
                   'writable_now', count(*) filter (where x.w),
                   'writable_after', count(*) filter (where x.w and x.rank >= 2))
                 from (select ai_hub.memory_legacy_allows(a.agent_id, s.memory_id, 'read') as r,
                              ai_hub.memory_legacy_allows(a.agent_id, s.memory_id, 'write') as w,
                              ai_hub.memory_acl_rank(ai_hub.memory_acl_configured(a.agent_id, s.memory_id)) as rank
                       from ai_hub.memory_library_subjects s where s.owner_id = p_owner) x) end
             ) order by a.agent_id), '[]'::jsonb)
      from ai_hub.memory_acl_agents(p_owner) a),
    'audit', (
      select coalesce(jsonb_agg(to_jsonb(e) - 'owner_id' - 'actor' order by e.id desc), '[]'::jsonb)
      from (select * from ai_hub.memory_access_audit u where u.owner_id = p_owner order by u.id desc limit 100) e))
  from ai_hub.memory_acl_settings t where t.owner_id = p_owner;
$$;

-- 管理入口。p_user 必須是 Edge Function 從使用者 access token 驗出來的 ID，不能取自請求內容；
-- Agent 的 Bearer／OAuth 路徑不能呼叫這個函式。
create function ai_hub.memory_admin_call(p_user uuid, p_action text, p_args jsonb default '{}'::jsonb) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_settings ai_hub.memory_acl_settings;
  v_library ai_hub.memory_libraries;
  v_item record;
  v_before text;
  v_count integer;
  v_name text := btrim(p_args ->> 'name');
begin
  if p_user is null or not coalesce(ai_hub.memory_admin_is_owner(p_user), false) then
    raise exception 'owner session required' using errcode = 'AH403';
  end if;
  perform ai_hub.memory_library_bootstrap(p_user);

  if p_action = 'memory_access' then
    return ai_hub.memory_access_snapshot(p_user);
  end if;

  -- 所有管理寫入都先鎖設定列：彼此排隊，也跟 assert_memory_access 的寫入檢查互斥。
  select * into v_settings from ai_hub.memory_acl_settings t where t.owner_id = p_user for update;

  case p_action
  when 'memory_library_create' then
    if v_name is null or char_length(v_name) not between 1 and 40 or p_args ->> 'request_key' is null then
      raise exception 'invalid library name or request_key' using errcode = 'AH400';
    end if;
    select * into v_library from ai_hub.memory_libraries l
    where l.owner_id = p_user and l.request_key = (p_args ->> 'request_key')::uuid;
    if not found then
      insert into ai_hub.memory_libraries (owner_id, kind, name, request_key)
      values (p_user, 'custom', v_name, (p_args ->> 'request_key')::uuid) returning * into v_library;
      insert into ai_hub.memory_access_audit (owner_id, actor, action, library_id, after_value)
      values (p_user, p_user, 'library_create', v_library.id, v_name);
    end if;
    return jsonb_build_object('ok', true, 'id', v_library.id, 'revision', v_library.revision);

  when 'memory_library_rename' then
    select * into v_library from ai_hub.memory_libraries l
    where l.owner_id = p_user and l.id = (p_args ->> 'library_id')::uuid;
    if not found then raise exception 'library not found' using errcode = 'AH403'; end if;
    if v_library.kind = 'unclassified' then
      raise exception 'the unclassified library cannot be renamed' using errcode = 'AH400';
    end if;
    if v_name is null or char_length(v_name) not between 1 and 40 then
      raise exception 'invalid library name' using errcode = 'AH400';
    end if;
    if v_library.revision is distinct from (p_args ->> 'expected_revision')::integer then
      raise exception 'library revision mismatch' using errcode = 'AH409';
    end if;
    update ai_hub.memory_libraries l set name = v_name, revision = l.revision + 1, updated_at = now()
    where l.id = v_library.id;
    insert into ai_hub.memory_access_audit (owner_id, actor, action, library_id, before_value, after_value)
    values (p_user, p_user, 'library_rename', v_library.id, v_library.name, v_name);
    return jsonb_build_object('ok', true, 'id', v_library.id, 'revision', v_library.revision + 1);

  when 'memory_move' then
    select * into v_library from ai_hub.memory_libraries l
    where l.owner_id = p_user and l.id = (p_args ->> 'library_id')::uuid;
    if not found then raise exception 'library not found' using errcode = 'AH403'; end if;
    if jsonb_typeof(p_args -> 'items') is distinct from 'array'
       or jsonb_array_length(p_args -> 'items') not between 1 and 100 then
      raise exception 'move 1 to 100 memories at a time' using errcode = 'AH400';
    end if;
    -- 移動會改變誰能讀：確認摘要是照當時的權限算的，權限變了就要重看。
    if v_settings.acl_revision is distinct from (p_args ->> 'expected_acl_revision')::integer then
      raise exception 'acl revision mismatch' using errcode = 'AH409';
    end if;
    for v_item in
      select (i ->> 'memory_id')::uuid as memory_id, (i ->> 'expected_library_id')::uuid as expected
      from jsonb_array_elements(p_args -> 'items') i
    loop
      if not exists (select 1 from ai_hub.memory_library_subjects s
                     where s.memory_id = v_item.memory_id and s.owner_id = p_user) then
        raise exception 'memory not found' using errcode = 'AH403';
      end if;
      v_before := ai_hub.memory_library_of(v_item.memory_id)::text;
      if v_before is distinct from v_item.expected::text then
        raise exception 'memory library changed' using errcode = 'AH409';
      end if;
      continue when v_before = v_library.id::text;
      insert into ai_hub.memory_library_items (memory_id, owner_id, library_id)
      values (v_item.memory_id, p_user, v_library.id)
      on conflict (memory_id) do update set library_id = excluded.library_id, updated_at = now();
      insert into ai_hub.memory_access_audit (owner_id, actor, action, library_id, memory_id, before_value, after_value)
      values (p_user, p_user, 'memory_move', v_library.id, v_item.memory_id, v_before, v_library.id::text);
    end loop;
    return jsonb_build_object('ok', true);

  when 'memory_access_update' then
    if v_settings.acl_revision is distinct from (p_args ->> 'expected_acl_revision')::integer then
      raise exception 'acl revision mismatch' using errcode = 'AH409';
    end if;
    if jsonb_typeof(p_args -> 'changes') is distinct from 'array'
       or jsonb_array_length(p_args -> 'changes') not between 1 and 200 then
      raise exception 'send 1 to 200 changes' using errcode = 'AH400';
    end if;
    select count(*) - count(distinct (c ->> 'agent_id', c ->> 'library_id')) into v_count
    from jsonb_array_elements(p_args -> 'changes') c;
    if v_count > 0 then raise exception 'duplicate change' using errcode = 'AH400'; end if;
    for v_item in
      select c ->> 'agent_id' as agent_id, (c ->> 'library_id')::uuid as library_id, c ->> 'access' as access
      from jsonb_array_elements(p_args -> 'changes') c
    loop
      if v_item.access is null or v_item.access not in ('deny', 'read', 'write') then
        raise exception 'invalid access' using errcode = 'AH400';
      end if;
      if not exists (select 1 from ai_hub.memory_libraries l where l.owner_id = p_user and l.id = v_item.library_id) then
        raise exception 'library not found' using errcode = 'AH403';
      end if;
      if not exists (select 1 from ai_hub.memory_acl_agents(p_user) a
                     where a.agent_id = v_item.agent_id and a.manageable) then
        raise exception 'agent is not manageable' using errcode = 'AH403';
      end if;
      select g.access into v_before from ai_hub.memory_library_grants g
      where g.owner_id = p_user and g.agent_id = v_item.agent_id and g.library_id = v_item.library_id;
      v_before := coalesce(v_before, 'deny');
      continue when v_before = v_item.access;
      insert into ai_hub.memory_library_grants (owner_id, agent_id, library_id, access)
      values (p_user, v_item.agent_id, v_item.library_id, v_item.access)
      on conflict (owner_id, agent_id, library_id) do update set access = excluded.access, updated_at = now();
      insert into ai_hub.memory_access_audit (owner_id, actor, action, agent_id, library_id, before_value, after_value)
      values (p_user, p_user, 'access_change', v_item.agent_id, v_item.library_id, v_before, v_item.access);
    end loop;
    update ai_hub.memory_acl_settings t set acl_revision = t.acl_revision + 1 where t.owner_id = p_user;
    return jsonb_build_object('ok', true, 'revision', v_settings.acl_revision + 1);

  when 'memory_access_activate' then
    if v_settings.acl_revision is distinct from (p_args ->> 'expected_acl_revision')::integer then
      raise exception 'acl revision mismatch' using errcode = 'AH409';
    end if;
    if v_settings.mode = 'off' then
      -- 未歸屬的舊記憶可能涉及限定授權。先核對歸屬，不自動轉移或撤銷。
      if exists (select 1 from ai_hub.memory_library_subjects s where s.owner_id is null) then
        raise exception 'unresolved memory ownership' using errcode = 'AH409';
      end if;
      update ai_hub.memory_acl_settings t
      set mode = 'enforce', activated_at = now(), acl_revision = t.acl_revision + 1 where t.owner_id = p_user;
      insert into ai_hub.memory_access_audit (owner_id, actor, action, before_value, after_value)
      values (p_user, p_user, 'activate', 'off', 'enforce');
    end if;
    return jsonb_build_object('ok', true);

  else
    raise exception 'unknown action' using errcode = 'AH400';
  end case;
exception
  when unique_violation then raise exception 'library name already exists' using errcode = 'AH400';
  when invalid_text_representation or numeric_value_out_of_range then
    raise exception 'invalid argument' using errcode = 'AH400';
end $$;

-- PostgREST 只看得到 public；給 ai-hub-ios 用 service_role 呼叫。
create function public.ai_hub_memory_admin(p_user uuid, p_action text, p_args jsonb default '{}'::jsonb) returns jsonb
language sql volatile security definer set search_path = '' as $$
  select ai_hub.memory_admin_call(p_user, p_action, p_args);
$$;

-- 只有 service_role 能執行；表與 view 誰都不能直接讀寫（函式以擁有者身分執行）。
do $$
declare v_name text;
begin
  for v_name in
    select p.oid::regprocedure::text from pg_catalog.pg_proc p
    join pg_catalog.pg_namespace n on n.oid = p.pronamespace
    where (n.nspname = 'ai_hub' and p.proname in (
             'memory_library_bootstrap', 'memory_library_of', 'memory_acl_rank', 'memory_acl_configured',
             'memory_acl_allows', 'assert_memory_access', 'assert_memory_create', 'memory_library_register',
             'memory_access_snapshot', 'memory_admin_call', 'memory_admin_is_owner', 'memory_acl_agents',
             'memory_legacy_allows', 'memory_access_audit_append_only'))
       or (n.nspname = 'public' and p.proname = 'ai_hub_memory_admin')
  loop
    execute format('revoke all on function %s from public, anon, authenticated', v_name);
  end loop;
  foreach v_name in array array['memory_acl_settings', 'memory_libraries', 'memory_library_items',
                                'memory_library_grants', 'memory_access_audit', 'memory_library_subjects']
  loop
    execute format('revoke all on ai_hub.%I from public, anon, authenticated, service_role', v_name);
  end loop;
end $$;
grant execute on function public.ai_hub_memory_admin(uuid, text, jsonb) to service_role;
grant execute on function ai_hub.memory_acl_allows(text, uuid, text) to service_role;
grant execute on function ai_hub.assert_memory_access(text, uuid, text) to service_role;
grant execute on function ai_hub.assert_memory_create(uuid, text, uuid) to service_role;
grant execute on function ai_hub.memory_library_register(uuid, uuid) to service_role;

commit;
