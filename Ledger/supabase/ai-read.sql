-- 提案（docs/adr/0011-ledger-ai-read-only.md），還沒部署。先執行 schema.sql。
-- 給 AI Hub 用的 Ledger 唯讀介面：每個 AI 一把金鑰、預設拒絕，只能呼叫下面兩個查詢函式。
-- 不給 service role，也不開放資料表。可以重複執行。

create table if not exists public.ledger_ai_readers (
  agent text primary key,
  key_hash text not null unique check (key_hash ~ '^[0-9a-f]{64}$'), -- 金鑰的 SHA-256，不存金鑰
  access text not null default 'none' check (access in ('none', 'summary', 'entries')),
  expires_at timestamptz,
  created_at timestamptz not null default now()
);
alter table public.ledger_ai_readers enable row level security; -- 沒有 policy：只有管理員能改
revoke all on public.ledger_ai_readers from anon, authenticated;

-- 內部用：這把金鑰現在的權限；沒登記、過期都是 none
create or replace function public.ledger_ai_access(agent_key text) returns text
language sql stable security definer set search_path = public, extensions as $$
  select coalesce((
    select access from public.ledger_ai_readers
    where key_hash = encode(digest(coalesce(agent_key, ''), 'sha256'), 'hex')
      and (expires_at is null or expires_at > now())
  ), 'none');
$$;
revoke all on function public.ledger_ai_access(text) from public, anon, authenticated;

-- 每月 × 收支 × 分類合計（summary、entries 都能用）
create or replace function public.ledger_ai_summary(agent_key text, from_month text, to_month text)
returns table (month text, kind text, category text, currency text, total numeric, n bigint)
language plpgsql stable security definer set search_path = public, extensions as $$
begin
  if public.ledger_ai_access(agent_key) not in ('summary', 'entries') then
    raise exception 'unauthorized' using errcode = '28000';
  end if;
  return query
    select m.month, m.kind, m.category, m.currency, m.total, m.n
    from public.ledger_monthly m
    where m.month between from_month and to_month
    order by m.month desc, m.total desc;
end;
$$;

-- 逐筆（只有 entries 能用）。不回傳帳戶名稱、付款方式、備註、發票品項，就算 App 有上傳；一次最多 500 筆
create or replace function public.ledger_ai_entries(agent_key text, from_month text, to_month text, max_rows integer default 200)
returns table (
  month text, day date, kind text, amount numeric, currency text, category text, subcategory text,
  merchant text, account_type text, recurring boolean, exclude_from_budget boolean
)
language plpgsql stable security definer set search_path = public, extensions as $$
begin
  if public.ledger_ai_access(agent_key) <> 'entries' then
    raise exception 'unauthorized' using errcode = '28000';
  end if;
  return query
    select e.month, e.day, e.kind, e.amount, e.currency, e.category, e.subcategory,
           e.merchant, e.account_type, e.recurring, e.exclude_from_budget
    from public.ledger_entries e
    where e.month between from_month and to_month
    order by e.month desc, e.day desc nulls last, e.id
    limit least(greatest(coalesce(max_rows, 200), 0), 500);
end;
$$;

revoke all on function public.ledger_ai_summary(text, text, text) from public;
revoke all on function public.ledger_ai_entries(text, text, text, integer) from public;
grant execute on function public.ledger_ai_summary(text, text, text) to anon, authenticated;
grant execute on function public.ledger_ai_entries(text, text, text, integer) to anon, authenticated;
