-- 不能照原樣套用：2026-12-22 已確認下面的表名與欄位跟正式 schema 不符，要先改寫（見 AIHub/docs/MEMORY-LIBRARIES-BACKEND.md）。
-- 唯一會碰到既有 schema 的地方。
-- !! 欄位與函式名稱是假設的，沒有對照過正式資料庫。部署前逐一核對並改成實際名稱；
--    回傳的欄位、型別與意思不能改（03_functions.sql 依賴它們）。
begin;

-- 全部記憶（含已封存）的 ID 與擁有者。
create view ai_hub.memory_library_subjects as
  select m.id as memory_id, m.owner_id, m.archived
  from ai_hub.memories m;

-- 這個登入帳號是不是可以管理的擁有者（跟 ai-hub-ios 其他管理 action 同一個判斷）。
create function ai_hub.memory_admin_is_owner(p_user uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from ai_hub.owners o where o.user_id = p_user);
$$;

-- 擁有者的每個 Agent：App 能不能改它、記憶 ACL 以外的條件最多允許到哪裡、被什麼限制。
-- ceiling：deny／read／write；limits：disabled、expired、profile、oauth_scope、identity。
create function ai_hub.memory_acl_agents(p_owner uuid)
returns table (agent_id text, manageable boolean, ceiling text, limits text[])
language sql stable security definer set search_path = '' as $$
  select a.id,
         a.manageable,
         case when not a.enabled or a.expires_at <= now() then 'deny'
              when 'write_memory' = any (a.capabilities) then 'write'
              when 'read_memory' = any (a.capabilities) then 'read'
              else 'deny' end,
         array_remove(array[
           case when not a.enabled then 'disabled' end,
           case when a.expires_at <= now() then 'expired' end,
           case when not ('write_memory' = any (a.capabilities)) then 'profile' end
         ], null)
  from ai_hub.agents a
  where a.owner_id = p_owner;
$$;

-- 導入記憶庫之前就有的授權判斷（身分、visibility、既有的限定例外）。只用來試算影響，不放寬任何東西。
create function ai_hub.memory_legacy_allows(p_agent text, p_memory uuid, p_need text) returns boolean
language sql stable security definer set search_path = '' as $$
  select ai_hub.project_memory_allowed(p_agent, p_memory, p_need);
$$;

commit;
