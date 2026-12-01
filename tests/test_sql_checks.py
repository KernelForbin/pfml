"""The SQL itself runs in scripts/sql_checks.py, on a throwaway Postgres
(the SQL checks workflow, and by hand: README, SQL checks). This suite has
no database, so these hold what can be held without one: the shape that
keeps schema.sql a definition and not a replay of the migrations, the way
every rehearsal undoes itself, and that the runner can't be pointed at a
real database."""
import re
import unittest

import support
import sql_checks  # noqa: E402  (support puts scripts/ on the path)

SCHEMA = support.SCHEMA.read_text(encoding="utf-8").replace("\r\n", "\n")
CHECKS = sorted((support.ROOT / "supabase" / "checks").glob("*.sql"))


class TheSchemaIsADefinition(unittest.TestCase):
    def test_each_function_is_written_once(self):
        # It had become a replay of the migrations: 175 functions with 224
        # definitions, the superseded bodies still in place (2026-11-30).
        # To change a function, change it where it stands, and write a
        # migration for the live database. An overload (other argument
        # types) is another function.
        seen = {}
        for m in re.finditer(r"^create or replace function public\.(\w+)\((.*?)\)\s*\n?\s*returns ", SCHEMA, re.M | re.S):
            args = re.sub(r"\s+", " ", m.group(2)).strip()
            types = tuple(" ".join(re.sub(r"\s+default\s+.*$", "", a.strip(), flags=re.I).split()[1:]).lower()
                          for a in re.split(r",(?![^()]*\))", args) if a.strip())
            key = (m.group(1), types)
            line = SCHEMA.count("\n", 0, m.start()) + 1
            self.assertNotIn(key, seen, f"{m.group(1)} is defined at line {seen.get(key)} and again at {line}")
            seen[key] = line
        self.assertGreater(len(seen), 150)

    def test_no_function_is_made_and_then_dropped(self):
        made = set(re.findall(r"^create or replace function public\.(\w+)\(", SCHEMA, re.M))
        for name, args in re.findall(r"^drop function if exists public\.(\w+)\((.*?)\);", SCHEMA, re.M):
            with self.subTest(name):
                # a drop left for an old overload is fine; the same signature made here isn't
                made_with = re.search(r"^create or replace function public\." + name + r"\(([^)]*)\)", SCHEMA, re.M)
                if name in made and made_with:
                    kept = [" ".join(a.split()[1:]) for a in made_with.group(1).split(",") if a.strip()]
                    self.assertNotEqual([a.strip() for a in args.split(",") if a.strip()], [re.sub(r"\s+default.*", "", k) for k in kept])

    def test_bodies_wait_to_be_checked_together(self):
        # a final body can name a table made further down; sql_checks.py
        # checks them all once the file has loaded
        self.assertEqual(SCHEMA.count("set check_function_bodies = off;"), 1)
        self.assertLess(SCHEMA.index("set check_function_bodies = off;"), SCHEMA.index("create table"))
        self.assertIn("set check_function_bodies = on;", sql_checks.VALIDATE)
        self.assertIn("execute pg_get_functiondef(f.oid);", sql_checks.VALIDATE)


class TheExtractorRefusesToGuess(unittest.TestCase):
    """support.sql_function: the tests once took the first of several
    definitions, and so checked rules against code that no longer ran."""
    ONE = "create or replace function public.f(a int)\nreturns int language sql as $$ select a $$;\n"
    TWO = ONE + "create or replace function public.f(a int, b int)\nreturns int language sql as $$ select a + b $$;\n"

    def test_it_returns_the_one_definition_whole(self):
        self.assertEqual(support.sql_function("f", self.ONE), self.ONE.rstrip("\n"))
        self.assertIn("create or replace function public.is_admin()", support.sql_function("is_admin"))

    def test_two_definitions_need_the_caller_to_say_which(self):
        with self.assertRaises(LookupError):
            support.sql_function("f", self.TWO)
        self.assertIn("select a + b", support.sql_function("f", self.TWO, "a int, b int"))
        self.assertNotIn("select a + b", support.sql_function("f", self.TWO, "a int)"))

    def test_none_or_no_ending_is_an_error_not_the_rest_of_the_file(self):
        with self.assertRaises(LookupError):
            support.sql_function("g", self.ONE)
        with self.assertRaises(LookupError):
            support.sql_function("f", self.ONE.replace("$$;", "$$") + "create or replace function public.h()\nreturns int language sql as $$ select 1 $$;\n")
        with self.assertRaises(LookupError):
            support.sql_function("f", self.ONE.replace("$$;", "$$"))


class EveryRehearsalUndoesItself(unittest.TestCase):
    def test_each_ends_by_raising_whatever_happened(self):
        # A rehearsal runs on the live database, as real members, and is
        # undone only by ending in an error. Only 8 of the 21 had that held
        # by a test (2026-11-30); one that stopped raising would leave what
        # it did: notes in inboxes, pushes queued.
        self.assertGreaterEqual(len(CHECKS), 21)
        for path in CHECKS:
            with self.subTest(path.name):
                sql = path.read_text(encoding="utf-8").replace("\r\n", "\n")
                code = re.sub(r"^\s*--.*$", "", sql, flags=re.M).rstrip()
                tail = re.search(r"\n  raise exception 'Rehearsal passed: % checks held\. Nothing was kept\.', checks;\nend;?\s*\$\$;$", code)
                self.assertIsNotNone(tail, "its last statement has to be the unconditional raise")
                self.assertEqual(len(re.findall(r"^do \$\$", code, re.M)), 1, "one block, so one error undoes all of it")
                self.assertNotRegex(code, r"(?im)^\s*commit\b")

    def test_the_known_stale_ones_are_real_files_with_a_reason(self):
        names = {p.name for p in CHECKS}
        for name, why in sql_checks.STALE.items():
            with self.subTest(name):
                self.assertIn(name, names)
                self.assertGreater(len(why), 20)


class TheRunnerStaysOffRealDatabases(unittest.TestCase):
    def test_only_this_machine(self):
        for ok in ("postgresql://postgres:x@localhost:5432/postgres", "postgresql://u@127.0.0.1:61265/postgres",
                   "postgresql://u@[::1]/postgres", "postgresql:///postgres?host=/var/run/postgresql"):
            with self.subTest(ok):
                self.assertEqual(sql_checks.local_only(ok), ok)
        for bad in ("postgresql://postgres:x@db.abcdefgh.supabase.co:5432/postgres", "postgresql://u@10.0.0.5/postgres",
                    "postgresql://u@localhost.example.com/postgres", "postgresql:///postgres", "https://localhost/",
                    "postgresql://u@localhost/postgres?host=db.example.com"):
            with self.subTest(bad):
                with self.assertRaises(SystemExit):
                    sql_checks.local_only(bad)

    def test_it_makes_its_own_database_and_touches_no_other(self):
        self.assertEqual(sql_checks.DATABASE, "pfml_checks")
        self.assertEqual(sql_checks.with_database("postgresql://u:p@localhost:5432/postgres?sslmode=disable", "pfml_checks"),
                         "postgresql://u:p@localhost:5432/pfml_checks?sslmode=disable")
        src = (support.ROOT / "scripts" / "sql_checks.py").read_text(encoding="utf-8")
        self.assertEqual(re.findall(r"drop database if exists (\{?\w+\}?)", src), ["{DATABASE}", "{DATABASE}"])
        self.assertLess(src.index("    local_only(uri)\n"), src.index("must(psql("))


if __name__ == "__main__":
    unittest.main()
