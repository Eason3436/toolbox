#!/usr/bin/env bash
# 在一次性的本機 PostgreSQL 驗證 schema.sql、ai-read.sql（虛構資料，不連任何正式專案）
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
bin="$(ls -d /usr/lib/postgresql/*/bin | tail -1)"
work="$(mktemp -d)"
as_pg() { if [ "$(id -u)" = 0 ]; then runuser -u postgres -- "$@"; else "$@"; fi; }
cleanup() { as_pg "$bin/pg_ctl" -D "$work/db" -m immediate stop >/dev/null 2>&1 || true; rm -rf "$work"; }
trap cleanup EXIT
cp "$here"/../*.sql "$here"/*.sql "$work"
chmod 755 "$work"
if [ "$(id -u)" = 0 ]; then chown -R postgres "$work"; fi
cd "$work"
as_pg "$bin/initdb" -D "$work/db" -U postgres -A trust >/dev/null
as_pg "$bin/pg_ctl" -D "$work/db" -o "-c listen_addresses='' -k $work" -w -l "$work/log" start >/dev/null
run() { as_pg psql -h "$work" -U postgres -v ON_ERROR_STOP=1 -qAt "$@"; }
run -c "create schema extensions; create role anon; create role authenticated;
        grant usage on schema public, extensions to anon, authenticated;"
# 執行兩次，確認可以重複執行
for _ in 1 2; do run -f schema.sql -f ai-read.sql 2>/dev/null; done
run -f ledger_test.sql
echo "通過"
