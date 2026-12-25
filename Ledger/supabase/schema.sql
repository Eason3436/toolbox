-- 記帳 App → 自己的 Supabase，給 Claude（官方 Supabase 連接器的 execute_sql）讀取分析。
-- App 用 publishable key 只能呼叫下面的 ledger_* 函式（要帶私人 Token），資料表本身 API 讀不到也寫不到。
-- 上傳前在手機上去識別：沒有精確時間、位置、分店、通知原文、卡號、餘額；交易 ID 是 HMAC。
-- 可以重複執行。

create extension if not exists pgcrypto with schema extensions;

-- 綁定的那支手機（只存 Token 的雜湊，最多一列）
create table if not exists public.ledger_owner (
  id int primary key default 1 check (id = 1),
  token_hash text not null,
  created_at timestamptz not null default now(),
  last_push_at timestamptz
);
alter table public.ledger_owner enable row level security; -- 沒有 policy：API 讀不到

create table if not exists public.ledger_entries (
  id text primary key,
  kind text not null check (kind in ('expense', 'income', 'transfer')),
  amount numeric not null check (amount >= 0),
  currency text not null default 'TWD',
  month text not null check (month ~ '^\d{4}-\d{2}$'),
  week date,
  day date,
  daypart text check (daypart in ('早上', '下午', '晚上', '深夜')),
  category text,
  subcategory text,
  merchant text,
  account_type text,
  account text,
  to_account text,
  pay_method text,
  recurring boolean not null default false,
  exclude_from_budget boolean not null default false,
  note text,
  items jsonb,
  updated_at timestamptz not null default now()
);
create index if not exists ledger_entries_month on public.ledger_entries (month);
create index if not exists ledger_entries_day on public.ledger_entries (day);
alter table public.ledger_entries enable row level security; -- 沒有 policy：只能透過下面的函式寫入

revoke all on public.ledger_owner, public.ledger_entries from anon, authenticated;

-- 內部用：Token 對不對
create or replace function public.ledger_token_ok(token text) returns boolean
language sql stable security definer set search_path = public, extensions as $$
  select exists (
    select 1 from public.ledger_owner
    where token_hash = encode(digest(coalesce(token, ''), 'sha256'), 'hex')
  );
$$;
revoke all on function public.ledger_token_ok(text) from public, anon, authenticated;

-- 連線時確認這支手機有沒有登記過。只查、不登記：publishable key 不是秘密，不能讓任何人搶先綁定。
-- 登記由管理員在 SQL Editor 做一次（README「登記手機」）
create or replace function public.ledger_claim(token text) returns boolean
language sql stable security definer set search_path = public, extensions as $$
  select public.ledger_token_ok(token);
$$;

-- ledger_claim 沒過時，讓 App 分得出「還沒登記」和「登記的是另一支手機」。不回傳雜湊
create or replace function public.ledger_binding_status(token text) returns text
language sql stable security definer set search_path = public, extensions as $$
  select case
    when public.ledger_token_ok(token) then 'bound'
    when exists (select 1 from public.ledger_owner) then 'other'
    else 'unregistered'
  end;
$$;

-- 新增／更新 entries（JSON 陣列，欄位同 ledger_entries），刪除 removed 裡的 ID
create or replace function public.ledger_push(token text, entries jsonb, removed text[]) returns integer
language plpgsql security definer set search_path = public, extensions as $$
declare n integer := 0;
begin
  if not public.ledger_token_ok(token) then
    raise exception 'unauthorized' using errcode = '28000';
  end if;
  delete from public.ledger_entries where id = any(coalesce(removed, '{}'));
  insert into public.ledger_entries as t (
    id, kind, amount, currency, month, week, day, daypart, category, subcategory, merchant,
    account_type, account, to_account, pay_method, recurring, exclude_from_budget, note, items
  )
  select id, kind, amount, coalesce(currency, 'TWD'), month, week, day, daypart, category, subcategory, merchant,
         account_type, account, to_account, pay_method, coalesce(recurring, false), coalesce(exclude_from_budget, false), note, items
  from jsonb_populate_recordset(null::public.ledger_entries, coalesce(entries, '[]'::jsonb))
  on conflict (id) do update set
    kind = excluded.kind, amount = excluded.amount, currency = excluded.currency,
    month = excluded.month, week = excluded.week, day = excluded.day, daypart = excluded.daypart,
    category = excluded.category, subcategory = excluded.subcategory, merchant = excluded.merchant,
    account_type = excluded.account_type, account = excluded.account, to_account = excluded.to_account,
    pay_method = excluded.pay_method, recurring = excluded.recurring,
    exclude_from_budget = excluded.exclude_from_budget, note = excluded.note, items = excluded.items,
    updated_at = now();
  get diagnostics n = row_count;
  update public.ledger_owner set last_push_at = now();
  return n;
end;
$$;

-- 清空雲端交易（App 的「清空雲端並重新上傳」）
create or replace function public.ledger_reset(token text) returns integer
language plpgsql security definer set search_path = public, extensions as $$
declare n integer := 0;
begin
  if not public.ledger_token_ok(token) then
    raise exception 'unauthorized' using errcode = '28000';
  end if;
  delete from public.ledger_entries;
  get diagnostics n = row_count;
  return n;
end;
$$;

-- 中斷連線：刪掉所有交易並解除綁定
create or replace function public.ledger_disconnect(token text) returns boolean
language plpgsql security definer set search_path = public, extensions as $$
begin
  if not public.ledger_token_ok(token) then
    raise exception 'unauthorized' using errcode = '28000';
  end if;
  delete from public.ledger_entries;
  delete from public.ledger_owner;
  return true;
end;
$$;

revoke all on function public.ledger_claim(text) from public;
revoke all on function public.ledger_binding_status(text) from public;
revoke all on function public.ledger_push(text, jsonb, text[]) from public;
revoke all on function public.ledger_reset(text) from public;
revoke all on function public.ledger_disconnect(text) from public;
grant execute on function public.ledger_claim(text) to anon, authenticated;
grant execute on function public.ledger_binding_status(text) to anon, authenticated;
grant execute on function public.ledger_push(text, jsonb, text[]) to anon, authenticated;
grant execute on function public.ledger_reset(text) to anon, authenticated;
grant execute on function public.ledger_disconnect(text) to anon, authenticated;

-- 給 AI 用的每月彙總（轉帳不算收支）
create or replace view public.ledger_monthly with (security_invoker = true) as
select month, kind, category, currency, sum(amount) as total, count(*) as n
from public.ledger_entries
where kind <> 'transfer'
group by month, kind, category, currency;
revoke all on public.ledger_monthly from anon, authenticated;

comment on table public.ledger_entries is
  '記帳 App 的交易（每筆一列），由 App 自動同步。已去識別：沒有幾點幾分、位置、分店、通知原文、卡號、餘額；id 是 HMAC，跟 App 內的 ID 對不起來。'
  ' 欄位依使用者在 App 的設定可能是 null（代表沒上傳，不代表沒有）。amount 永遠是正數，正負看 kind。'
  ' 分析收支時排除 kind=transfer（帳戶間轉帳）；exclude_from_budget=true 的交易使用者標成不計入預算。';
comment on column public.ledger_entries.kind is 'expense 支出、income 收入、transfer 轉帳（不是收支）';
comment on column public.ledger_entries.amount is '金額（正數），幣別看 currency';
comment on column public.ledger_entries.month is '交易月份 YYYY-MM（台灣時間）';
comment on column public.ledger_entries.week is '交易那一週的星期一；使用者選「只到月」時為 null';
comment on column public.ledger_entries.day is '交易日期；使用者選「只到週／月」時為 null';
comment on column public.ledger_entries.daypart is '時段：早上 05–11、下午 11–17、晚上 17–22、深夜 22–05；預設不上傳（null）';
comment on column public.ledger_entries.category is '主分類（例如 餐飲、交通）';
comment on column public.ledger_entries.subcategory is '子分類，沒有就是 null';
comment on column public.ledger_entries.merchant is '商家或交易標題（例如 全家、Netflix）';
comment on column public.ledger_entries.account_type is '帳戶類型：簽帳金融卡、信用卡、現金、電子支付、存款帳戶';
comment on column public.ledger_entries.account is '帳戶名稱（預設不上傳）';
comment on column public.ledger_entries.to_account is '轉帳的轉入帳戶名稱（預設不上傳）';
comment on column public.ledger_entries.pay_method is '付款方式，例如 Apple Pay、LINE Pay（預設不上傳）';
comment on column public.ledger_entries.recurring is '是否來自帳單／訂閱（自動扣款）';
comment on column public.ledger_entries.items is '發票品項 [{name, quantity, price}]（預設不上傳）';
comment on column public.ledger_entries.updated_at is '這一列最後同步的時間（不是交易時間）';
comment on view public.ledger_monthly is '每月 × 收支 × 分類的合計（不含轉帳）';
comment on table public.ledger_owner is '綁定的手機 Token 雜湊；last_push_at 是 App 最後一次同步。由管理員登記，App 不能自己寫入；換手機的做法見 Ledger/supabase/README.md。';
