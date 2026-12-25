-- 由 run.sh 執行；任何一項不對就中止
create function expect(ok boolean, label text) returns void language plpgsql as $$
begin if ok is not true then raise exception '沒通過：%', label; end if; end $$;
create function denied(sql text) returns boolean language plpgsql as $$
begin execute sql; return false;
exception when invalid_authorization_specification or insufficient_privilege then return true; end $$;

select repeat('ab', 32) as phone, repeat('cd', 32) as other \gset

-- 空表：不會自動登記
set role anon;
select expect(not ledger_claim(:'phone'), '空表不接受');
select expect(ledger_binding_status(:'phone') = 'unregistered', '空表＝還沒登記');
select expect(denied(format('select ledger_push(%L, ''[]'', ''{}'')', :'phone')), '沒登記不能寫');
reset role;
select expect((select count(*) from ledger_owner) = 0, '認領沒有寫入');

-- 管理員登記
insert into ledger_owner (token_hash) values (encode(extensions.digest(:'phone', 'sha256'), 'hex'));
set role anon;
select expect(ledger_claim(:'phone'), '登記後接受');
select expect(ledger_binding_status(:'phone') = 'bound', 'bound');
select expect(not ledger_claim(:'other'), '另一支不接受');
select expect(not ledger_claim(null), 'null 不接受');
select expect(ledger_binding_status(:'other') = 'other', '另一支＝other');
select expect(ledger_push(:'phone', '[
  {"id":"1","kind":"expense","amount":85,"month":"2026-12","day":"2026-12-10","category":"餐飲","merchant":"測試店","note":"測試備註"},
  {"id":"2","kind":"expense","amount":15,"month":"2026-12","category":"餐飲"},
  {"id":"3","kind":"transfer","amount":9,"month":"2026-12"},
  {"id":"4","kind":"income","amount":1,"month":"2026-11"}]', '{}') = 4, '寫入 4 筆');
select expect(denied('select * from ledger_entries'), 'anon 讀不到交易');
select expect(denied('select * from ledger_monthly'), 'anon 讀不到彙總');
select expect(denied('select * from ledger_owner'), 'anon 讀不到登記');
select expect(denied('insert into ledger_owner (token_hash) values (''x'')'), 'anon 不能登記');
select expect(denied('select ledger_token_ok(''x'')'), '內部函式不開放');
select expect(denied(format('select ledger_reset(%L)', :'other')), '另一支不能清空');
select expect(denied(format('select ledger_disconnect(%L)', :'other')), '另一支不能解除');
reset role;
select expect((select count(*) from ledger_entries) = 4, '資料還在');

-- 換手機：只換雜湊，不動交易
update ledger_owner set token_hash = encode(extensions.digest(:'other', 'sha256'), 'hex');
select expect(ledger_claim(:'other') and not ledger_claim(:'phone'), '換手機');
select expect((select count(*) from ledger_entries) = 4, '換手機沒刪資料');

-- AI 唯讀
insert into ledger_ai_readers (agent, key_hash) values ('default', encode(extensions.digest('k-none', 'sha256'), 'hex'));
insert into ledger_ai_readers (agent, key_hash, access, expires_at) values
  ('sum', encode(extensions.digest('k-sum', 'sha256'), 'hex'), 'summary', null),
  ('all', encode(extensions.digest('k-all', 'sha256'), 'hex'), 'entries', null),
  ('old', encode(extensions.digest('k-old', 'sha256'), 'hex'), 'entries', now() - interval '1 day');
set role anon;
select expect(denied(format('select * from ledger_ai_summary(%L, ''2026-01'', ''2026-12'')', k)), 'summary 拒絕 ' || coalesce(k, 'null'))
from unnest(array['k-none', 'k-old', 'k-unknown', '', null]) k;
select expect(denied(format('select * from ledger_ai_entries(%L, ''2026-01'', ''2026-12'')', k)), 'entries 拒絕 ' || coalesce(k, 'null'))
from unnest(array['k-none', 'k-old', 'k-sum', 'k-unknown', '', null]) k;
select expect((select total from ledger_ai_summary('k-sum', '2026-12', '2026-12')) = 100, '合計不含轉帳');
select expect((select count(*) from ledger_ai_entries('k-all', '2026-12', '2026-12')) = 3, '逐筆照月份');
select expect((select count(*) from ledger_ai_entries('k-all', '2026-01', '2026-12', 1)) = 1, '筆數上限');
select expect(not exists (select 1 from ledger_ai_entries('k-all', '2026-01', '2026-12') e where to_jsonb(e)::text like '%測試備註%'), '不含備註');
select expect(denied('select * from ledger_ai_readers'), 'anon 讀不到金鑰表');
select expect(denied('select ledger_ai_access(''k-all'')'), '內部函式不開放');
reset role;
update ledger_ai_readers set access = 'none' where agent = 'all';
select expect(denied('select * from ledger_ai_entries(''k-all'', ''2026-01'', ''2026-12'')'), '撤銷立即生效');
