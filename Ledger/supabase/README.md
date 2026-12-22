# 記帳 → Supabase（給 Claude 分析）

App 把交易去識別後同步到使用者自己的 Supabase，Claude 用官方 Supabase 連接器（`execute_sql`）讀取分析。

## 設定

1. 在 Supabase 專案的 SQL Editor 執行 `schema.sql`（可以重複執行）。
2. App：設定 → 同步到 Supabase，複製「這支手機的登記碼」，由管理員登記（下一節）。
3. App：填專案網址（`https://<ref>.supabase.co`）和 publishable key（`sb_publishable_…` 或舊的 anon key），按「連線」。
4. 之後打開、離開 App 時自動同步。

## 登記手機（管理員在 SQL Editor 做）

登記碼是私人 Token 的 SHA-256（64 個小寫十六進位字）。只收登記碼，不要跟使用者要 Token。

```sql
-- 第一次：已經有登記時會因為主鍵重複而失敗，不會蓋掉
insert into public.ledger_owner (token_hash)
select h from (values ('<登記碼>')) v(h) where h ~ '^[0-9a-f]{64}$'
returning created_at; -- 要剛好回一列

-- 換手機（先跟使用者確認）：不刪交易
update public.ledger_owner set token_hash = '<新登記碼>' where id = 1;
```

換手機後要在新手機按「清空雲端並重新上傳」：交易 ID 是用舊 Token 算的，不重傳會重複計算。App 按「中斷連線並刪除雲端資料」會解除登記，要再連線得重新登記（登記碼不變）。

App 顯示的狀態：`ledger_claim` 沒過時再問 `ledger_binding_status`，分成「還沒登記」和「登記的是另一支手機」；後端沒有這個函式時，App 會說兩種都有可能。

## 測試

`Ledger/supabase/tests/run.sh`：在一次性的本機 PostgreSQL 跑 `schema.sql`、`ai-read.sql` 和權限測試，不連正式專案。

## 給 AI Hub 的唯讀介面（提案，還沒部署）

`ai-read.sql`，設計與部署步驟在 `docs/adr/0011-ledger-ai-read-only.md`。

網址、key、私人 Token 都存在 iPhone 鑰匙圈，不進 repo／IPA。

## 權限

- `ledger_entries`、`ledger_owner` 開了 RLS、沒有 policy，也 revoke 了 anon／authenticated：用 publishable key 讀不到、寫不到。
- App 只能呼叫 `ledger_claim`／`ledger_binding_status`／`ledger_push`／`ledger_reset`／`ledger_disconnect`，每次都帶私人 Token（資料庫只存 SHA-256）。
- 手機不能自己認領：publishable key 不是秘密，誰先連誰就綁走會被搶先。一定由管理員登記，一次一支。
- Claude 透過 Supabase 連接器用專案擁有者身分讀，不受 RLS 影響。

## 上傳什麼

| 欄位 | 內容 | 預設 |
|---|---|---|
| `id` | HMAC-SHA256(Token, App 內 UUID) 前 16 bytes，對不回手機的資料 | 一定 |
| `kind`、`amount`、`currency` | 支出／收入／轉帳、金額、幣別 | 一定 |
| `month`、`week`、`day` | 月份、該週星期一、日期；可選只到週或月 | 到日 |
| `daypart` | 早上／下午／晚上／深夜 | 關 |
| `category`、`subcategory` | 主分類、子分類 | 一定 |
| `merchant` | 商家／標題 | 開 |
| `account_type` | 帳戶類型（信用卡、現金…） | 一定 |
| `account`、`to_account`、`pay_method` | 帳戶名稱、轉入帳戶、付款方式 | 關 |
| `recurring`、`exclude_from_budget` | 是否來自帳單／訂閱、不計入預算 | 一定 |
| `note` | 備註 | 關 |
| `items` | 發票品項 `[{name, quantity, price}]` | 關 |

**永遠不上傳**：幾點幾分、建立時間、經緯度、分店與地址、捷徑收到的通知原文、卡號末四碼、帳戶餘額、資產。

關掉的欄位下次同步時會把雲端的值改成 null；縮小範圍（最近 3 個月／1 年）時，範圍外的交易會從雲端刪掉。

## 給 Claude 的查詢範例

```sql
-- 最近 6 個月每月支出
select month, sum(amount) from ledger_entries
where kind = 'expense' and not exclude_from_budget
group by month order by month desc limit 6;

-- 這個月各分類
select category, total, n from ledger_monthly
where month = to_char(now() at time zone 'Asia/Taipei', 'YYYY-MM') and kind = 'expense'
order by total desc;

-- 最常去的店
select merchant, count(*), sum(amount) from ledger_entries
where kind = 'expense' and merchant is not null
group by merchant order by 3 desc limit 20;

-- 資料多新
select last_push_at from ledger_owner;
```
