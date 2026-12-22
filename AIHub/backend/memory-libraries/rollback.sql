-- 移除記憶庫分類與權限。既有的記憶、版本、關聯沒有被改過，所以不用還原資料。
-- 先把整合進 RPC 的呼叫移除（或還原 RPC 舊版），再執行這個檔案；分類、權限設定與稽核會一起刪除，要保留請先匯出。
-- 只想暫停限制、不移除：update ai_hub.memory_acl_settings set mode = 'off' where owner_id = '<owner>';
-- 注意：兩種做法都會讓 Agent 回到導入前的存取範圍，要先得到使用者同意。
begin;
drop function public.ai_hub_memory_admin(uuid, text, jsonb);
drop function ai_hub.memory_admin_call(uuid, text, jsonb);
drop function ai_hub.memory_access_snapshot(uuid);
drop function ai_hub.memory_library_register(uuid, uuid);
drop function ai_hub.assert_memory_create(uuid, text, uuid);
drop function ai_hub.assert_memory_access(text, uuid, text);
drop function ai_hub.memory_acl_allows(text, uuid, text);
drop function ai_hub.memory_acl_configured(text, uuid);
drop function ai_hub.memory_acl_rank(text);
drop function ai_hub.memory_library_of(uuid);
drop function ai_hub.memory_library_bootstrap(uuid);
drop function ai_hub.memory_legacy_allows(text, uuid, text);
drop function ai_hub.memory_acl_agents(uuid);
drop function ai_hub.memory_admin_is_owner(uuid);
drop view ai_hub.memory_library_subjects;
drop table ai_hub.memory_access_audit;
drop table ai_hub.memory_library_grants;
drop table ai_hub.memory_library_items;
drop table ai_hub.memory_libraries;
drop table ai_hub.memory_acl_settings;
drop function ai_hub.memory_access_audit_append_only();
commit;
