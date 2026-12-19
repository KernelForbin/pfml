"""Gift rounds (asked 2026-12-19, for the Secret Santa round): each track on
a gift round's results says who it was from and who it was for, from the
hand-kept data/seasonN/gifts.json. Made-up seasons only (support.py); the
browser code is read as text, not run. README, Gift rounds."""
import contextlib
import io
import json
import unittest

from support import ROOT, build, make_season, publish, quiet, sandbox, uri
from test_publish import Supabase
from test_reminders import js_body

SITE = ROOT / "site"

# Ann, Ben and Cat each give one track; Dan only votes.
GIFT_ROUND = {
    "id": "r1", "name": "Gift Round", "created": "2025-01-01T00:00:00Z",
    "subs": [("a", "p1", "A gift for Benny"), ("b", "p2"), ("c", "p3")],
    "votes": [("p1", "b", 2), ("p2", "c", 2), ("p3", "a", 2), ("p4", "a", 1)],
}
GIFTS = {"rounds": {"r1": {"round": "Gift Round", "gifts": {uri("a"): "p2", uri("b"): "p3"}}}}


def build_with(gifts):
    out = io.StringIO()
    with sandbox() as root, contextlib.redirect_stdout(out):
        folder = make_season(root / "data" / "season1", [GIFT_ROUND])
        if gifts is not None:
            (folder / "gifts.json").write_text(gifts if isinstance(gifts, str) else json.dumps(gifts), encoding="utf-8")
        build.main()
        season = json.loads((root / "site" / "data" / "season1.json").read_text(encoding="utf-8"))
    return {s["spotifyId"]: s for s in season["rounds"][0]["songs"]}, out.getvalue()


class GiftsInTheBuild(unittest.TestCase):
    def test_each_gift_says_who_it_was_for(self):
        songs, printed = build_with(GIFTS)
        self.assertEqual(songs["a"]["giftTo"], {"id": "p2", "name": "Ben"})
        self.assertEqual(songs["b"]["giftTo"], {"id": "p3", "name": "Cat"})
        self.assertNotIn("giftTo", songs["c"], "a track nobody recorded stays as it was")
        # the sender and the note are untouched: From is the submitter
        self.assertEqual((songs["a"]["submitterId"], songs["a"]["note"]), ("p1", "A gift for Benny"))
        self.assertNotIn("!", printed)

    def test_without_the_file_there_are_no_gifts_and_no_warning(self):
        songs, printed = build_with(None)
        self.assertFalse(any("giftTo" in s for s in songs.values()))
        self.assertNotIn("gifts.json", printed)

    def test_a_giftee_must_be_one_of_the_seasons_players(self):
        songs, printed = build_with({"rounds": {"r1": {"gifts": {uri("a"): "nobody", uri("b"): "p3"}}}})
        self.assertNotIn("giftTo", songs["a"])
        self.assertIn("giftee has to be one of this season's player ids", printed)
        self.assertEqual(songs["b"]["giftTo"]["id"], "p3", "the good entry still counts")

    def test_a_gift_to_its_own_sender_is_skipped(self):
        songs, printed = build_with({"rounds": {"r1": {"gifts": {uri("a"): "p1"}}}})
        self.assertNotIn("giftTo", songs["a"])
        self.assertIn("a gift from its own sender", printed)

    def test_a_track_not_in_its_round_is_named(self):
        _, printed = build_with({"rounds": {"r1": {"gifts": {uri("zzz"): "p2"}}, "r9": {"gifts": {uri("a"): "p2"}}}})
        self.assertIn(f"round r1 has no track {uri('zzz')}", printed)
        self.assertIn(f"round r9 has no track {uri('a')}", printed)

    def test_a_bad_entry_or_file_is_skipped_not_fatal(self):
        songs, printed = build_with({"rounds": {"r1": ["p2"]}})
        self.assertIn('round r1 needs "gifts"', printed)
        self.assertFalse(any("giftTo" in s for s in songs.values()))
        songs, printed = build_with("{not json")
        self.assertIn("unreadable", printed)
        self.assertFalse(any("giftTo" in s for s in songs.values()))

    def test_the_file_is_backed_up_with_the_exports(self):
        # hand-kept and local-only, so the export bucket is its only other copy
        with sandbox() as root:
            folder = make_season(root / "data" / "season1", [GIFT_ROUND])
            (folder / "gifts.json").write_text(json.dumps(GIFTS), encoding="utf-8")
            self.assertIn(folder / "gifts.json", publish.backup_files())


def refused():
    out = io.StringIO()
    with contextlib.redirect_stdout(out):
        try:
            Supabase().publish()
        except SystemExit:
            return out.getvalue()
    raise AssertionError("published")


class GiftsInThePublish(unittest.TestCase):
    def test_a_warning_or_fewer_gifts_isnt_published(self):
        with sandbox() as root, quiet():
            folder = make_season(root / "data" / "season1", [GIFT_ROUND])
            (folder / "gifts.json").write_text(json.dumps(GIFTS), encoding="utf-8")
            Supabase().publish()
            (folder / "gifts.json").unlink()
            self.assertIn("season1: 0 gifts, where the last build had 2", refused())
            (folder / "gifts.json").write_text(json.dumps({"rounds": {"r1": {"gifts": {uri("a"): "nobody"}}}}),
                                               encoding="utf-8")
            self.assertIn("giftee has to be one of this season's player ids", refused())

    def test_the_count_is_one_per_gift(self):
        with sandbox() as root, quiet():
            folder = make_season(root / "data" / "season1", [GIFT_ROUND])
            (folder / "gifts.json").write_text(json.dumps(GIFTS), encoding="utf-8")
            data, _ = build.build_season(folder, "season1", "Season 1")
        self.assertEqual(publish.season_facts(data)["gifts"], 2)


class GiftsOnTheResultsPage(unittest.TestCase):
    def setUp(self):
        self.rounds = (SITE / "rounds.js").read_text(encoding="utf-8")

    def test_a_gift_shows_from_and_to_in_place_of_submitted_by(self):
        track = js_body(self.rounds, "function trackHtml(s, tiedPlaces) {")
        self.assertIn('(s.giftTo ? giftHtml(s)\n          : "<span>Submitted by <b>"', track)
        gift = js_body(self.rounds, "function giftHtml(s) {")
        # both people linked to their profiles, names escaped by personLink
        self.assertIn('"<span>From <b>" + personLink(s.submitterId, s.submitterName) + "</b></span>"', gift)
        self.assertIn('"<span>To <b>" + personLink(s.giftTo.id, s.giftTo.name) + "</b></span>', gift)
        self.assertIn("avatar(s.giftTo.id, s.giftTo.name)", gift)
        self.assertIn(".rp-gift-to {", (SITE / "style.css").read_text(encoding="utf-8"))


class NotOnHome(unittest.TestCase):
    def test_home_no_longer_shows_who_had_whom(self):
        # the user's call (2026-12-19): it's on the round's results instead
        app = (SITE / "app.js").read_text(encoding="utf-8")
        santa = js_body(app, "function renderSanta() {")
        self.assertNotIn('santa("reveal"', app)
        self.assertNotIn("Secret Santa, revealed", app)
        self.assertIn("if (!open.length) return;", santa)
        self.assertNotIn("santa-loop", (SITE / "style.css").read_text(encoding="utf-8"))


if __name__ == "__main__":
    unittest.main()
