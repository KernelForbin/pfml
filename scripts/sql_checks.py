#!/usr/bin/env python3
"""Runs the SQL for real, on a throwaway Postgres: never on the live database.

    PFML_PG=postgresql://postgres:postgres@localhost:5432/postgres python scripts/sql_checks.py

The suite reads SQL as text, so until this existed nothing but the user's
own run in the Supabase SQL Editor ever executed it (found 2026-11-30).
This makes a fresh database, pfml_checks, on the server PFML_PG names, and:

  1. loads supabase/local/supabase_stand_ins.sql (what Supabase provides)
     and supabase/schema.sql, as a new project would;
  2. recreates every function from its stored text with
     check_function_bodies on, so each body is checked against the finished
     database (schema.sql turns that check off while it loads);
  3. seeds made-up members (supabase/local/seed.sql) and runs every
     rehearsal in supabase/checks/. Each plays a feature as real roles and
     ends in an error on purpose, which undoes it: "Rehearsal passed: N
     checks held." is a pass, anything else a failure.

PFML_PG has to be a server on this machine; it refuses any other host. It
needs psql (on PATH, or at PSQL). Stdlib only.

A rehearsal in STALE is known to be out of date and is reported, not
failed, until it's repaired. One that passes while still listed fails the
run, so the list can't outlive its reasons.
"""
import os
import subprocess
import sys
from pathlib import Path
from urllib.parse import parse_qs, urlsplit, urlunsplit

ROOT = Path(__file__).resolve().parent.parent
SUPA = ROOT / "supabase"
DATABASE = "pfml_checks"
LOCAL_HOSTS = ("localhost", "127.0.0.1", "::1")

# file name -> why it can't pass today (found 2026-11-30, running all 21)
STALE = {
    "2026-10-25_commissioner_rehearsal.sql":
        "opens a round by hand in a way the site_rounds_opens_first check, added with seasons, refuses",
    "2026-10-25_extras_rehearsal.sql":
        "calls set_submission_note with three arguments; it has had four since the note switch",
    "2026-10-25_reminders_rehearsal.sql":
        "expects a round opened 7 hours ago to go unannounced; the announcing rule changed with seasons",
    "2026-10-25_site_voting_rehearsal.sql":
        "expects the ballot messages from before downvotes and Spectators",
    "2026-10-27_ballot_drafts_rehearsal.sql":
        "expects the 'only players with a track' message from before Spectators could vote",
    "2026-10-27_demo_ballots_rehearsal.sql":
        "needs a closed round with tracks, which the seed doesn't make",
}

VALIDATE = """
set check_function_bodies = on;
do $$
declare f record;
begin
  for f in select p.oid, p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.prokind = 'f' order by p.proname loop
    begin
      execute pg_get_functiondef(f.oid);
    exception when others then
      raise exception 'function % does not stand up: %', f.proname, sqlerrm;
    end;
  end loop;
end $$;
select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.prokind = 'f';
"""


def local_only(uri):
    """Raises unless `uri` names a Postgres on this machine. A rehearsal
    undoes itself, but loading the schema and the seed doesn't."""
    parts = urlsplit(uri)
    if parts.scheme not in ("postgresql", "postgres"):
        raise SystemExit("PFML_PG has to be a postgresql:// address.")
    hosts = [parts.hostname] if parts.hostname else []
    hosts += parse_qs(parts.query).get("host", [])
    if not hosts:
        raise SystemExit("PFML_PG has to name its host, so it can be checked.")
    for host in hosts:
        if host not in LOCAL_HOSTS and not host.startswith("/"):   # a path is a local socket
            raise SystemExit(f"PFML_PG points at {host}, which isn't this machine. This only ever runs on a throwaway local Postgres.")
    return uri


def with_database(uri, name):
    parts = urlsplit(uri)
    return urlunsplit((parts.scheme, parts.netloc, "/" + name, parts.query, parts.fragment))


def psql(uri, *args, text=None):
    """Options first and the address as -d: psql on Windows ignores every
    option that comes after a bare address, and then sits waiting at a
    prompt. -w never asks for a password, and with nothing to read it gets
    no terminal to wait on."""
    exe = os.environ.get("PSQL", "psql")
    return subprocess.run([exe, "-X", "-q", "-w", "-v", "ON_ERROR_STOP=1", *args, "-d", uri],
                          input=text, stdin=None if text is not None else subprocess.DEVNULL,
                          capture_output=True, text=True, encoding="utf-8")


def first_error(result):
    for line in (result.stderr or "").splitlines():
        if "ERROR:" in line:
            return line.split("ERROR:", 1)[1].strip()
    return (result.stderr or result.stdout or "").strip().splitlines()[-1] if (result.stderr or result.stdout).strip() else "no output"


def must(result, what):
    if result.returncode != 0:
        raise SystemExit(f"{what} failed: {first_error(result)}")


def rehearsals():
    return sorted((SUPA / "checks").glob("*.sql"))


def main():
    uri = os.environ.get("PFML_PG")
    if not uri:
        raise SystemExit("Set PFML_PG to a throwaway local Postgres, e.g. postgresql://postgres:postgres@localhost:5432/postgres")
    local_only(uri)

    must(psql(uri, "-c", f"drop database if exists {DATABASE} with (force)", "-c", f"create database {DATABASE}"), "making the database")
    db = with_database(uri, DATABASE)
    must(psql(db, "-f", str(SUPA / "local" / "supabase_stand_ins.sql")), "the Supabase stand-ins")
    must(psql(db, "-f", str(SUPA / "schema.sql")), "schema.sql")
    print("schema.sql loads on a new database.")

    checked = psql(db, "-t", "-A", text=VALIDATE)
    must(checked, "checking the function bodies")
    print(f"All {checked.stdout.strip().splitlines()[-1]} functions stand up against the finished database.")

    must(psql(db, "-f", str(SUPA / "local" / "seed.sql")), "the seed")

    failed, stale = [], []
    for path in rehearsals():
        line = first_error(psql(db, "-f", str(path)))
        passed = line.startswith("Rehearsal passed:")
        if path.name in STALE:
            if passed:
                failed.append(f"{path.name}: passes now, so take it off STALE in scripts/sql_checks.py")
            else:
                stale.append(path.name)
            continue
        if passed:
            print(f"  ok     {path.name}: {line}")
        else:
            failed.append(f"{path.name}: {line}")
    for name in stale:
        print(f"  stale  {name}: {STALE[name]}")
    missing = sorted(set(STALE) - {p.name for p in rehearsals()})
    failed += [f"{name}: listed in STALE, but there is no such rehearsal" for name in missing]
    for line in failed:
        print(f"  FAILED {line}")
    total = len(rehearsals())
    print(f"{total - len(stale) - len([f for f in failed if not f.endswith('no such rehearsal')])} of {total} rehearsals passed, "
          f"{len(stale)} known to be out of date, {len(failed)} failed.")
    must(psql(uri, "-c", f"drop database if exists {DATABASE} with (force)"), "dropping the database")
    if failed:
        sys.exit(1)


if __name__ == "__main__":
    main()
