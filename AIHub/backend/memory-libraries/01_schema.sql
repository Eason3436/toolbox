-- 記憶庫分類與各 Agent 存取權限：表與集中授權函式。
-- 只新增物件，不修改既有的記憶、版本、關聯或 Agent 資料。套用後 mode = 'off'，行為跟以前一樣；
-- 使用者在 App 確認權限並啟用（memory_access_activate）之後才會開始限制。
-- 部署順序與核對事項見 AIHub/docs/MEMORY-LIBRARIES-BACKEND.md。
begin;

create table ai_hub.memory_acl_settings (
  owner_id     uuid primary key,
  mode         text not null default 'off' check (mode in ('off', 'enforce')),
  acl_revision integer not null default 1,
  activated_at timestamptz
);

create table ai_hub.memory_libraries (
  id          uuid primary key default gen_random_uuid(),
  owner_id    uuid not null references ai_hub.memory_acl_settings (owner_id),
  kind        text not null check (kind in ('private', 'schoolwork', 'development', 'unclassified', 'custom')),
  name        text not null check (name = btrim(name) and char_length(name) between 1 and 40),
  revision    integer not null default 1,
  request_key uuid,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  unique (owner_id, id),
  unique (owner_id, request_key)
);
create unique index memory_libraries_name_key on ai_hub.memory_libraries (owner_id, lower(name));
create unique index memory_libraries_default_key on ai_hub.memory_libraries (owner_id, kind) where kind <> 'custom';

-- 一筆記憶只屬於一個記憶庫；沒有列就是「未分類」。
create table ai_hub.memory_library_items (
  memory_id  uuid primary key,
  owner_id   uuid not null,
  library_id uuid not null,
  updated_at timestamptz not null default now(),
  foreign key (owner_id, library_id) references ai_hub.memory_libraries (owner_id, id)
);
create index memory_library_items_library_idx on ai_hub.memory_library_items (owner_id, library_id);

-- owner × agent × 記憶庫；沒有列就是拒絕。
create table ai_hub.memory_library_grants (
  owner_id   uuid not null,
  agent_id   text not null check (agent_id <> ''),
  library_id uuid not null,
  access     text not null check (access in ('deny', 'read', 'write')),
  updated_at timestamptz not null default now(),
  primary key (owner_id, agent_id, library_id),
  foreign key (owner_id, library_id) references ai_hub.memory_libraries (owner_id, id)
);

-- 只放 ID 與設定值，不放記憶標題或正文。
create table ai_hub.memory_access_audit (
  id           bigint generated always as identity primary key,
  owner_id     uuid not null,
  at           timestamptz not null default clock_timestamp(),
  actor        uuid,
  action       text not null,
  agent_id     text,
  library_id   uuid,
  memory_id    uuid,
  before_value text,
  after_value  text
);
create index memory_access_audit_owner_idx on ai_hub.memory_access_audit (owner_id, id desc);

create function ai_hub.memory_access_audit_append_only() returns trigger
language plpgsql set search_path = '' as $$
begin
  raise exception 'memory access audit is append-only' using errcode = 'AH403';
end $$;
create trigger memory_access_audit_append_only
  before update or delete or truncate on ai_hub.memory_access_audit
  for each statement execute function ai_hub.memory_access_audit_append_only();

alter table ai_hub.memory_acl_settings   enable row level security;
alter table ai_hub.memory_libraries      enable row level security;
alter table ai_hub.memory_library_items  enable row level security;
alter table ai_hub.memory_library_grants enable row level security;
alter table ai_hub.memory_access_audit   enable row level security;

commit;
