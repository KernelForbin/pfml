"""scripts/build.py's checks on an export before it's counted (README,
Publish checks). Found 2026-11-30: an export missing a file, or holding a
row twice, built wrong numbers without a word. Each now prints a warning,
and scripts/publish.py (tests/test_publish.py) won't publish a build that
warned. Offline, made-up data."""
import contextlib
import io
import json
import unittest

from support import build, make_season, sandbox, uri, write_csv

ROUNDS = [
    {"id": "r1", "name": "Round One", "created": "2025-01-01T00:00:00Z",
     "subs": [("a", "p1"), ("b", "p2"), ("c", "p3")],
     "votes": [("p1", "b", 2), ("p2", "a", 2), ("p3", "a", 1), ("p4", "c", 1)]},
    {"id": "r2", "name": "Round Two", "created": "2025-01-08T00:00:00Z",
     "subs": [("e", "p1"), ("f", "p2")],
     "votes": [("p3", "e", 2), ("p4", "f", 1)]},
]
BOM = "﻿"


def built(change=None, **kw):
    """Builds the made-up season, after `change(folder)` has had its way with
    the files. Returns (the build's warning lines, season1.json)."""
    out = io.StringIO()
    with sandbox() as root, contextlib.redirect_stdout(out):
        folder = make_season(root / "data" / "season1", ROUNDS, **kw)
        if change:
            change(folder)
        build.main()
        season = json.loads((root / "site" / "data" / "season1.json").read_text(encoding="utf-8"))
    return [line.strip() for line in out.getvalue().splitlines() if line.lstrip().startswith("!")], season


def rows(kind, change):
    """A change that rewrites one of the four CSVs through `change(rows)`."""
    def apply(folder):
        path = folder / f"{kind}.csv"
        write_csv(path, kind, change(build.read_csv(path)))
    return apply


class ExportChecks(unittest.TestCase):
    def assert_warns(self, change, *wanted):
        warnings, _ = built(change)
        for text in wanted:
            self.assertTrue(any(text in w for w in warnings), f"no warning says {text!r}: {warnings}")
        return warnings

    def test_a_sound_export_warns_about_nothing(self):
        # the baseline every test below leans on
        self.assertEqual(built()[0], [])

    def test_a_missing_file_is_named(self):
        for name in ("votes.csv", "submissions.csv", "competitors.csv"):
            with self.subTest(name):
                self.assert_warns(lambda folder, name=name: (folder / name).unlink(), f"season1: {name} is missing")

    def test_rounds_with_tracks_and_no_vote_at_all_are_called_out(self):
        # the file is there, with its header and nothing under it
        warnings = self.assert_warns(rows("votes", lambda r: []), "2 round(s) and no vote at all")
        self.assertFalse(any("is missing" in w for w in warnings))

    def test_a_row_there_twice_is_counted(self):
        self.assert_warns(rows("rounds", lambda r: r + r[:1]), "rounds.csv has 1 round(s) a second time")
        self.assert_warns(rows("submissions", lambda r: r + r[:2]), "submissions.csv has 2 track(s) a second time")
        self.assert_warns(rows("votes", lambda r: r + r[:3]), "votes.csv has 3 vote(s) a second time")

    def test_a_row_pointing_at_nothing_is_counted(self):
        def elsewhere(field, value, n=1):
            return lambda r: [dict(x, **{field: value}) for x in r[:n]] + r[n:]
        self.assert_warns(rows("votes", elsewhere("Spotify URI", uri("zzz"))), "1 vote(s) for a track submissions.csv doesn't have")
        self.assert_warns(rows("submissions", elsewhere("Round ID", "r9")), "1 track(s) in a round rounds.csv doesn't have")
        self.assert_warns(rows("submissions", elsewhere("Submitter ID", "p9")), "1 track(s) from a player competitors.csv doesn't have")
        self.assert_warns(rows("votes", elsewhere("Voter ID", "p9", 2)), "2 vote(s) from a player competitors.csv doesn't have")

    def test_a_warning_counts_and_never_names(self):
        # the log can end up in a chat or a commit message; the repo is public
        warnings = self.assert_warns(rows("votes", lambda r: r + r), "a second time")
        for w in warnings:
            for private in ("Ann", "Ben", "Round One", "Song a", "p1", "r1", uri("a")):
                self.assertNotIn(private, w)

    def test_a_season_played_only_on_the_site_has_no_export_to_check(self):
        out = io.StringIO()
        with sandbox() as root, contextlib.redirect_stdout(out):
            build.check_export(root / "data" / "season4", [], [], [], [])
        self.assertEqual(out.getvalue(), "")


class HandKeptFilesWithAByteOrderMark(unittest.TestCase):
    """Windows editors, and PowerShell 5.1's own > and Out-File, start a file
    with a byte-order mark. json refused it ("Unexpected UTF-8 BOM"), which
    for prompt writers and translations meant "built without them", and for
    the Daily Double file stopped the build with a puzzling message."""

    def test_prompt_writers_still_load(self):
        entries = {"rounds": {"r1": {"prompters": ["p1"], "commissioner": True, "certainty": "confirmed"}}}
        warnings, season = built(lambda folder: (folder / "prompters.json").write_text(BOM + json.dumps(entries), encoding="utf-8"))
        self.assertEqual(warnings, [])
        self.assertEqual(season["rounds"][0]["promptBy"]["people"], [{"id": "p1", "name": "Ann"}])

    def test_translations_still_load(self):
        def change(folder):
            (folder.parent / "translations.json").write_text(BOM + json.dumps({"comments": {}, "notes": {}}), encoding="utf-8")
        self.assertEqual(built(change)[0], [])

    def test_the_daily_double_still_counts(self):
        doubles = {"reviewedRounds": [{"roundId": "r1"}, {"roundId": "r2"}],
                   "requests": [{"roundId": "r2", "spotifyUri": uri("e"), "submitterId": "p1", "decision": "accepted"}]}
        warnings, season = built(daily_doubles=BOM + json.dumps(doubles))
        self.assertEqual(warnings, [])
        ann = next(p for p in season["standings"] if p["id"] == "p1")
        self.assertEqual(ann["dailyDouble"]["bonus"], 2, "Ann's track e took 2 points, doubled")


if __name__ == "__main__":
    unittest.main()
