"""記憶庫權限的資料庫測試：在暫時的本機 PostgreSQL 跑，資料全部虛構，不連任何正式服務。

python3 AIHub/backend/memory-libraries/tests/test_memory_libraries.py
需要 PostgreSQL 15 以上的 initdb、pg_ctl、psql（PG_BIN 可以指定資料夾）。
"""

import glob
import json
import os
import pwd
import shutil
import subprocess
import tempfile
import time
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
BACKEND = HERE.parent
OWNER = "00000000-0000-4000-8000-0000000000a1"
OTHER = "00000000-0000-4000-8000-0000000000b1"
PRIVATE, SCHOOL, DEV, SCHOOL2, FOREIGN = (f"00000000-0000-4000-8000-00000000000{n}" for n in (1, 2, 3, 4, 9))


def pg_bin():
    found = sorted(glob.glob("/usr/lib/postgresql/*/bin"), key=lambda p: int(p.split("/")[4]))
    return os.environ.get("PG_BIN") or (found[-1] if found else os.path.dirname(shutil.which("initdb") or ""))


class DatabaseError(Exception):
    pass


class MemoryLibraryTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.bin = pg_bin()
        cls.dir = tempfile.mkdtemp(prefix="hubpg")
        cls.user = {}
        if os.geteuid() == 0:  # postgres 不能用 root 執行
            entry = pwd.getpwnam("postgres")
            os.chown(cls.dir, entry.pw_uid, entry.pw_gid)
            cls.user = {"user": entry.pw_uid, "group": entry.pw_gid, "extra_groups": []}
        cls.run_tool("initdb", "-D", f"{cls.dir}/data", "-U", "postgres", "-A", "trust", "-E", "UTF8", "--locale=C.UTF-8")
        cls.run_tool("pg_ctl", "-D", f"{cls.dir}/data", "-l", f"{cls.dir}/log", "-w",
                     "-o", f"-k {cls.dir} -c listen_addresses=''", "start")

    @classmethod
    def tearDownClass(cls):
        cls.run_tool("pg_ctl", "-D", f"{cls.dir}/data", "-m", "immediate", "stop")
        shutil.rmtree(cls.dir, ignore_errors=True)

    @classmethod
    def run_tool(cls, name, *args):
        subprocess.run([f"{cls.bin}/{name}", *args], check=True, stdout=subprocess.DEVNULL, cwd="/", **cls.user)

    def setUp(self):
        self.sql("drop database if exists t with (force)", db="postgres")
        self.sql("create database t", db="postgres")
        for path in (HERE / "base_stub.sql", BACKEND / "01_schema.sql", BACKEND / "02_adapters.sql",
                     BACKEND / "03_functions.sql", HERE / "agent_paths_stub.sql"):
            self.sql(path.read_text())
        self.before = self.memories()

    def args(self, db="t"):
        return [f"{self.bin}/psql", "-h", self.dir, "-U", "postgres", "-d", db, "-XqAt", "-v", "ON_ERROR_STOP=1",
                "-v", "VERBOSITY=verbose"]

    def sql(self, text, db="t"):
        result = subprocess.run(self.args(db), input=text, capture_output=True, text=True)
        if result.returncode:
            raise DatabaseError(result.stderr)
        return result.stdout.strip()

    def fails(self, code, text):
        with self.assertRaises(DatabaseError) as caught:
            self.sql(text)
        self.assertIn(code, str(caught.exception))
        return str(caught.exception)

    def memories(self):
        return self.sql("select * from ai_hub.memories order by id; select * from ai_hub.memory_versions order by 1, 2")

    def admin_sql(self, action, args=None, user=OWNER):
        return f"select public.ai_hub_memory_admin('{user}', '{action}', $j${json.dumps(args or {})}$j$)"

    def admin(self, action, args=None, user=OWNER):
        return json.loads(self.sql(self.admin_sql(action, args, user)))

    def snapshot(self):
        return self.admin("memory_access")

    def library(self, kind):
        return next(item["id"] for item in self.snapshot()["libraries"] if item["kind"] == kind)

    def grant(self, agent, kind, access):
        state = self.snapshot()
        return self.admin("memory_access_update", {
            "expected_acl_revision": state["acl_revision"],
            "changes": [{"agent_id": agent, "library_id": self.library(kind), "access": access}]})

    def move(self, target, *memories, source="unclassified"):
        return self.admin("memory_move", {
            "library_id": self.library(target), "expected_acl_revision": self.snapshot()["acl_revision"],
            "items": [{"memory_id": m, "expected_library_id": self.library(source)} for m in memories]})

    def activate(self):
        return self.admin("memory_access_activate", {"expected_acl_revision": self.snapshot()["acl_revision"]})

    def classify(self):
        self.move("private", PRIVATE)
        self.move("schoolwork", SCHOOL)
        self.move("development", DEV)

    def search(self, agent):
        return self.sql(f"select title, total from ai_hub.t_search('{agent}', '虛構')").splitlines()

    def test_deploy_changes_nothing_until_activated(self):
        self.assertEqual(len(self.search("alpha")), 4)
        state = self.snapshot()
        self.assertEqual(state["mode"], "off")
        self.assertEqual([x["name"] for x in state["libraries"]], ["私人", "課業", "開發", "未分類"])
        self.assertEqual(state["libraries"][3]["count"], 4)
        self.assertEqual(len(self.search("alpha")), 4)
        self.sql(f"select ai_hub.t_update('alpha', '{DEV}', 'legacy client still works')")
        self.assertTrue(self.sql(f"select ai_hub.t_create('{OWNER}', 'alpha', '虛構新')"))

    def test_matrix_and_every_read_path(self):
        self.classify()
        self.grant("alpha", "development", "write")
        self.grant("alpha", "schoolwork", "read")
        self.grant("beta", "schoolwork", "read")
        self.activate()
        self.assertEqual(self.search("alpha"), ["虛構課業|2", "虛構開發|2"])
        self.assertEqual(self.search("beta"), ["虛構課業|1"])
        for agent, memory in (("alpha", PRIVATE), ("alpha", SCHOOL2), ("beta", DEV), ("beta", PRIVATE)):
            missing = self.fails("AH403", f"select ai_hub.t_get('{agent}', gen_random_uuid())").splitlines()[0]
            self.assertEqual(self.fails("AH403", f"select ai_hub.t_get('{agent}', '{memory}')").splitlines()[0], missing)
            self.fails("AH403", f"select ai_hub.t_version('{agent}', '{memory}', 1)")
            self.fails("memory not found", f"select ai_hub.t_update('{agent}', '{memory}', 'x')")
        self.assertEqual(self.sql("select ai_hub.t_links('alpha'), ai_hub.t_links('beta')"), "1|0")
        self.assertEqual(self.sql(f"select ai_hub.t_version('beta', '{SCHOOL}', 1)"), "S")
        self.fails("read-only", f"select ai_hub.t_update('alpha', '{SCHOOL}', 'x')")
        self.sql(f"select ai_hub.t_update('alpha', '{DEV}', 'ok')")

    def test_acl_only_narrows(self):
        self.classify()
        for agent in ("beta", "limited", "paused", "expired"):
            self.grant(agent, "development", "write")
            self.grant(agent, "schoolwork", "write")
        self.activate()
        self.fails("not allowed", f"select ai_hub.t_update('beta', '{DEV}', 'x')")
        self.assertEqual(self.search("paused") + self.search("expired"), [])
        # 限定例外：沒有因為給了整個記憶庫就看到其他 personal 記憶，也沒有失去原本那一筆。
        self.move("schoolwork", SCHOOL2)
        self.assertEqual(self.search("limited"), ["虛構課業|1"])

    def test_cross_owner(self):
        self.classify()
        self.grant("alpha", "development", "write")
        self.activate()
        self.assertEqual(self.sql(f"select ai_hub.memory_acl_allows('other', '{DEV}', 'read')"), "f")
        self.fails("AH403", f"select ai_hub.t_get('alpha', '{FOREIGN}')")
        self.fails("AH403", self.admin_sql("memory_move", {
            "library_id": self.library("development"), "expected_acl_revision": self.snapshot()["acl_revision"],
            "items": [{"memory_id": FOREIGN, "expected_library_id": self.library("unclassified")}]}))
        self.fails("AH403", self.admin_sql("memory_library_rename", {
            "library_id": self.library("development"), "name": "x", "expected_revision": 1}, OTHER))

    def test_agents_cannot_administer(self):
        for user in ("null", "'00000000-0000-4000-8000-0000000000c1'"):
            self.fails("AH403", f"select ai_hub.memory_admin_call({user}, 'memory_access')")
        for role in ("anon", "authenticated"):
            self.fails("42501", f"set role {role}; {self.admin_sql('memory_access')}")
        for table in ("memory_library_grants", "memory_library_items", "memory_acl_settings", "memory_access_audit"):
            self.fails("42501", f"set role service_role; select * from ai_hub.{table}")
        self.snapshot()
        self.fails("AH403", self.admin_sql("memory_access_update", {
            "expected_acl_revision": 1,
            "changes": [{"agent_id": "locked", "library_id": self.library("private"), "access": "read"}]}))
        self.assertEqual(self.sql("select count(*) from ai_hub.memory_library_grants"), "0")

    def test_new_library_new_agent_and_unclassified_default_to_deny(self):
        self.classify()
        self.grant("alpha", "development", "write")
        self.activate()
        key = "00000000-0000-4000-8000-0000000000f1"
        made = self.admin("memory_library_create", {"name": " 旅行 ", "request_key": key})
        self.assertEqual(self.admin("memory_library_create", {"name": "旅行", "request_key": key})["id"], made["id"])
        self.fails("AH400", self.admin_sql("memory_library_create", {"name": "課業", "request_key": OWNER}))
        self.admin("memory_move", {"library_id": made["id"], "expected_acl_revision": self.snapshot()["acl_revision"],
                                   "items": [{"memory_id": DEV, "expected_library_id": self.library("development")}]})
        self.assertEqual(self.search("alpha"), [])
        self.sql(f"insert into ai_hub.agents values ('fresh', '{OWNER}', true, null, true, '{{read_memory,write_memory}}')")
        self.assertEqual(self.search("fresh"), [])
        self.fails("AH403", f"select ai_hub.t_create('{OWNER}', 'alpha', '虛構新')")
        self.assertEqual(self.sql("select count(*) from ai_hub.memories where title = '虛構新'"), "0")
        library = self.library("development")
        created = self.sql(f"select ai_hub.t_create('{OWNER}', 'alpha', '虛構新', '{library}')")
        self.assertEqual(self.sql(f"select ai_hub.memory_library_of('{created}')"), library)
        self.fails("AH403", f"select ai_hub.t_create('{OWNER}', 'alpha', 'x', '{self.library('private')}')")

    def test_conflicts_are_atomic(self):
        self.classify()
        args = {"library_id": self.library("development"), "expected_acl_revision": self.snapshot()["acl_revision"],
                "items": [{"memory_id": SCHOOL2, "expected_library_id": self.library("unclassified")},
                          {"memory_id": PRIVATE, "expected_library_id": self.library("unclassified")}]}
        self.fails("AH409", self.admin_sql("memory_move", args))
        self.assertEqual(self.sql(f"select ai_hub.memory_library_of('{SCHOOL2}')"), self.library("unclassified"))
        stale = self.snapshot()["acl_revision"]
        self.grant("alpha", "private", "read")
        for action in ("memory_access_activate", "memory_access_update"):
            self.fails("AH409", self.admin_sql(action, {"expected_acl_revision": stale, "changes": [{}]}))
        self.fails("AH409", self.admin_sql("memory_access_activate"))
        library = self.library("schoolwork")
        self.admin("memory_library_rename", {"library_id": library, "name": "學校", "expected_revision": 1})
        self.fails("AH409", self.admin_sql("memory_library_rename", {"library_id": library, "name": "x", "expected_revision": 1}))
        self.fails("AH400", self.admin_sql("memory_library_rename", {"library_id": "nope", "name": "x"}))
        self.fails("AH400", self.admin_sql("nope"))

    def test_unowned_memories(self):
        """沒有擁有者的記憶：啟用被擋下並說明筆數；啟用後才出現的一律拒絕（另在乾淨的資料庫跑隔離測試）。"""
        self.assertEqual(self.snapshot()["unowned_count"], 0)
        self.sql("alter table ai_hub.memories alter owner_id drop not null;"
                 f"update ai_hub.memories set owner_id = null where id = '{SCHOOL2}'")
        self.assertEqual(self.snapshot()["unowned_count"], 1)
        self.fails("AH409", self.admin_sql("memory_access_activate", {"expected_acl_revision": self.snapshot()["acl_revision"]}))
        self.assertEqual(self.snapshot()["mode"], "off")
        self.sql("drop database if exists isolated with (force)", db="postgres")
        self.sql("create database isolated", db="postgres")
        result = subprocess.run([*self.args("isolated"), "-f", str(HERE / "null_owner_isolated.sql")], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_audit_is_complete_and_append_only(self):
        self.classify()
        self.grant("alpha", "development", "read")
        self.grant("alpha", "development", "read")
        self.activate()
        audit = self.snapshot()["audit"]
        self.assertEqual([a["action"] for a in audit], ["activate", "access_change"] + ["memory_move"] * 3)
        self.assertEqual((audit[1]["before_value"], audit[1]["after_value"]), ("deny", "read"))
        self.assertNotIn("虛構", json.dumps(audit, ensure_ascii=False))
        for statement in ("delete from", "truncate"):
            self.fails("append-only", f"{statement} ai_hub.memory_access_audit")
        self.fails("append-only", "update ai_hub.memory_access_audit set action = 'x'")

    def test_impact_preview(self):
        self.classify()
        self.grant("alpha", "development", "read")
        agents = {a["agent_id"]: a for a in self.snapshot()["agents"]}
        self.assertEqual(agents["alpha"]["impact"],
                         {"readable_now": 4, "readable_after": 1, "writable_now": 4, "writable_after": 0})
        self.assertEqual(agents["limited"]["impact"]["readable_after"], 0)
        self.assertEqual((agents["paused"]["ceiling"], agents["paused"]["limits"]), ("deny", ["disabled"]))
        self.activate()
        self.assertIsNone(self.snapshot()["agents"][0]["impact"])

    def race(self, admin_sql):
        """寫入跟管理變更同時發生：管理交易先鎖住還沒提交，寫入要等它，提交後依新設定被拒。"""
        blocker = subprocess.Popen(self.args(), stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        blocker.stdin.write(f"begin; {admin_sql}; \\echo ready\n")
        blocker.stdin.flush()
        while blocker.stdout.readline().strip() != "ready":
            pass
        writer = subprocess.Popen(self.args(), stdin=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        writer.stdin.write(f"select ai_hub.t_update('alpha', '{DEV}', 'raced');")
        writer.stdin.close()
        time.sleep(0.5)
        self.assertIsNone(writer.poll(), "寫入應該等管理交易")
        blocker.communicate("commit;\n")
        error = writer.stderr.read()
        writer.stderr.close()
        self.assertNotEqual(writer.wait(), 0)
        self.assertIn("AH403", error)
        self.assertEqual(self.sql(f"select content from ai_hub.memories where id = '{DEV}'"), "D")

    def test_revoke_race(self):
        self.classify()
        self.grant("alpha", "development", "write")
        self.activate()
        self.race(self.admin_sql("memory_access_update", {
            "expected_acl_revision": self.snapshot()["acl_revision"],
            "changes": [{"agent_id": "alpha", "library_id": self.library("development"), "access": "deny"}]}))

    def test_move_race(self):
        self.classify()
        self.grant("alpha", "development", "write")
        self.activate()
        self.race(self.admin_sql("memory_move", {
            "library_id": self.library("private"), "expected_acl_revision": self.snapshot()["acl_revision"],
            "items": [{"memory_id": DEV, "expected_library_id": self.library("development")}]}))

    def test_revocation_applies_to_open_session(self):
        self.classify()
        self.grant("alpha", "development", "read")
        self.activate()
        session = subprocess.Popen(self.args(), stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        session.stdin.write(f"select ai_hub.t_get('alpha', '{DEV}');\n")
        session.stdin.flush()
        self.assertEqual(session.stdout.readline().strip(), "D")
        self.grant("alpha", "development", "deny")
        _, error = session.communicate(f"select ai_hub.t_get('alpha', '{DEV}');\n")
        self.assertIn("AH403", error)

    def test_memories_untouched_and_rollback(self):
        self.classify()
        self.move("private", DEV, source="development")
        self.activate()
        self.assertEqual(self.memories(), self.before)
        self.sql((BACKEND / "rollback.sql").read_text())
        self.assertEqual(self.memories(), self.before)
        left = self.sql("select count(*) from pg_class c join pg_namespace n on n.oid = c.relnamespace "
                        "where n.nspname = 'ai_hub' and (relname ~ 'librar|acl|access')")
        self.assertEqual(left, "0")
        for name in ("01_schema.sql", "02_adapters.sql", "03_functions.sql"):
            self.sql((BACKEND / name).read_text())


if __name__ == "__main__":
    unittest.main()
