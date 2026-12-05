"""scripts/player_playlists.py: a Spotify playlist for each player of every
track they've submitted, linked from their profile (asked 2026-12-05).

Offline: Spotify is a fake here, and the seasons are made up and built in
a sandbox. The real API's shapes were measured 2026-11-02 (README, The
league's playlists) and 2026-12-05 (README, Each player's playlist); the
first real run, 2026-12-05, was the check."""
import contextlib
import json
import unittest

from support import make_season, quiet, sandbox

import build  # noqa: E402
import player_playlists as pp  # noqa: E402

# Season 1: Ann sends t1 then t3, Ben t2. Season 2: Ann t5, Ben t4, and Cat
# sends a track she sent before. Dan only votes.
SEASON1 = [
    {"id": "a1", "name": "First", "created": "2026-01-01T00:00:00Z",
     "subs": [("t1", "p1"), ("t2", "p2")], "votes": [("p2", "t1", 3), ("p1", "t2", 2), ("p4", "t1", 1)]},
    {"id": "a2", "name": "Second", "created": "2026-01-08T00:00:00Z",
     "subs": [("t3", "p1"), ("c1", "p3")], "votes": [("p3", "t3", 1), ("p1", "c1", 2)]},
]
SEASON2 = [
    {"id": "b1", "name": "Third", "created": "2026-03-01T00:00:00Z",
     "subs": [("t4", "p2"), ("t5", "p1"), ("c1", "p3")],
     "votes": [("p1", "t4", 2), ("p2", "t5", 5), ("p4", "c1", 1)]},
]
NEW_ROUND = {"id": "b2", "name": "Fourth", "created": "2026-03-08T00:00:00Z",
             "subs": [("t6", "p1"), ("t7", "p2")], "votes": [("p2", "t6", 1), ("p1", "t7", 1)]}


def track(t):
    return {"type": "track", "id": t, "name": f"Song {t}", "artists": [{"name": f"Artist {t}"}]}


class FakeSpotify:
    """The signed-in account's playlists, read a page at a time like the
    real ones (rows carry "item"), made with create_playlist and added to
    with POST at the end. `drop` stands in for a track that doesn't go on."""

    def __init__(self, playlists=None, drop=(), public=True):
        self.public = public   # what Spotify makes a new playlist, whatever was asked
        self.lists = {k: [track(t) for t in v] for k, v in (playlists or {}).items()}
        self.names = {k: k for k in self.lists}
        self.drop, self.calls, self.made = set(drop), [], []

    def create_playlist(self, name, description):
        key = f"made{len(self.made)}".ljust(22, "x")
        self.made.append((name, description))
        self.lists[key], self.names[key] = [], name
        return key

    def call(self, method, path, params=None, body=None):
        self.calls.append((method, path, params, body))
        if path == "/me":
            return {"id": "me"}
        if path == "/me/playlists":
            rows = [{"id": k, "name": n, "owner": {"id": "me"}} for k, n in self.names.items()]
            off, limit = params["offset"], params["limit"]
            return {"items": rows[off:off + limit], "next": "more" if off + limit < len(rows) else None}
        items = self.lists[path.split("/")[2]]
        if method == "GET" and (params or {}).get("fields") == "public":
            return {"public": self.public}
        if method == "GET":
            off, limit = params["offset"], params["limit"]
            nxt = "more" if off + limit < len(items) else None
            return {"items": [{"item": t} for t in items[off:off + limit]], "next": nxt}
        assert method == "POST" and "position" not in body, f"only reads and adds at the end: {method} {path}"
        items += [track(u.split(":")[-1]) for u in body["uris"] if u.split(":")[-1] not in self.drop]
        return {"snapshot_id": "s"}

    def by_name(self, name):
        return [t["id"] for k, n in self.names.items() if n == name for t in self.lists[k]]


@contextlib.contextmanager
def league(new_round=False):
    """Two made-up seasons, built as publish.py would."""
    with sandbox() as root, quiet():
        make_season(root / "data" / "season1", SEASON1)
        make_season(root / "data" / "season2", SEASON2 + ([NEW_ROUND] if new_round else []))
        build.main()
        yield root


def rebuild(root, new_round=True):
    with quiet():
        make_season(root / "data" / "season2", SEASON2 + ([NEW_ROUND] if new_round else []))
        build.main()


def run(spotify, **kw):
    log = []
    pp.run(spotify=spotify, log=log.append, **kw)
    return "\n".join(log)


def links():
    return json.loads((build.OUT_DIR / pp.LINKS_FILE).read_text(encoding="utf-8"))["players"]


class EachPlayersPlaylist(unittest.TestCase):
    def test_every_track_they_sent_oldest_first_on_a_playlist_named_for_them(self):
        sp = FakeSpotify()
        with league():
            run(sp)
        self.assertEqual(sp.by_name("PFML - Ann's Submitted Tracks"), ["t1", "t3", "t5"])
        self.assertEqual(sp.by_name("PFML - Ben's Submitted Tracks"), ["t2", "t4"])

    def test_someone_who_never_sent_a_track_gets_none(self):
        sp = FakeSpotify()
        with league():
            run(sp)
        self.assertEqual(sorted(n for n, _ in sp.made), ["PFML - Ann's Submitted Tracks",
                                                          "PFML - Ben's Submitted Tracks",
                                                          "PFML - Cat's Submitted Tracks"])

    def test_a_track_they_sent_twice_goes_on_once(self):
        sp = FakeSpotify()
        with league():
            run(sp)
        self.assertEqual(sp.by_name("PFML - Cat's Submitted Tracks"), ["c1"])

    def test_the_links_are_kept_by_player_for_the_profile(self):
        sp = FakeSpotify()
        with league():
            run(sp)
            got = links()
        self.assertEqual(set(got), {"p1", "p2", "p3"})
        self.assertEqual(got["p1"]["name"], "Ann")
        key = next(k for k, n in sp.names.items() if n == "PFML - Ann's Submitted Tracks")
        self.assertEqual(got["p1"]["url"], f"https://open.spotify.com/playlist/{key}")


class NeverTwiceNeverRemoved(unittest.TestCase):
    def test_a_rerun_makes_and_adds_nothing(self):
        sp = FakeSpotify()
        with league():
            run(sp)
            before = {k: list(v) for k, v in sp.lists.items()}
            log = run(sp)
        self.assertEqual(len(sp.made), 3)
        self.assertEqual(sp.lists, before)
        self.assertIn("Made 0 playlist(s) and added 0 track(s)", log)

    def test_a_new_rounds_track_goes_on_the_end(self):
        sp = FakeSpotify()
        with league() as root:
            run(sp)
            rebuild(root)
            run(sp)
        self.assertEqual(sp.by_name("PFML - Ann's Submitted Tracks"), ["t1", "t3", "t5", "t6"])
        self.assertEqual(len(sp.made), 3)

    def test_without_the_links_file_their_playlist_is_found_by_name(self):
        # losing player_playlists.json mustn't make a second copy of each
        sp = FakeSpotify()
        with league():
            run(sp)
            (build.OUT_DIR / pp.LINKS_FILE).unlink()
            run(sp)
            self.assertEqual(set(links()), {"p1", "p2", "p3"})
        self.assertEqual(len(sp.made), 3)

    def test_a_renamed_player_keeps_their_playlist(self):
        sp = FakeSpotify()
        with league() as root:
            run(sp)
            old = links()["p1"]["url"]
            with quiet():
                for n, rounds in ((1, SEASON1), (2, SEASON2)):
                    make_season(root / "data" / f"season{n}", rounds,
                                players={"p1": "Annie", "p2": "Ben", "p3": "Cat", "p4": "Dan"})
                build.main()
            run(sp)
            self.assertEqual(links()["p1"], {"name": "Annie", "url": old})
        self.assertEqual(len(sp.made), 3)

    def test_only_reads_and_adds(self):
        sp = FakeSpotify({"stray".ljust(22, "x"): ["s1"]})
        with league():
            run(sp)
        self.assertEqual({c[0] for c in sp.calls}, {"GET", "POST"})
        self.assertEqual(sp.lists["stray".ljust(22, "x")], [track("s1")])

    def test_a_dry_run_changes_nothing(self):
        sp = FakeSpotify()
        with league():
            log = run(sp, dry_run=True)
            self.assertFalse((build.OUT_DIR / pp.LINKS_FILE).exists())
        self.assertEqual(sp.made, [])
        self.assertEqual({c[0] for c in sp.calls}, {"GET"})
        self.assertIn("PFML - Ann's Submitted Tracks: would make it, 0 on, would add 3", log)


class WhenSomethingsOff(unittest.TestCase):
    def test_a_track_that_doesnt_go_on_stops_the_run_and_keeps_the_link(self):
        sp = FakeSpotify(drop={"t3"})
        with league():
            with self.assertRaises(SystemExit) as stop:
                run(sp)
            self.assertIn("1 track(s) didn't go on", str(stop.exception))
            self.assertIn("p1", links(), "a rerun finds this playlist rather than making another")
        self.assertEqual(len(sp.made), 1, "nobody after Ann")

    def test_a_track_with_no_spotify_copy_is_skipped_and_named(self):
        # a site round's YouTube or SoundCloud pick that has no Spotify copy
        rows = [("S4 R1", None, "A YouTube pick", ("a", "b")), ("S4 R2", "x1", "Song", ("s", "a"))]
        want, skipped = pp.missing(rows, ([], []))
        self.assertEqual([r[1] for r in want], ["x1"])
        self.assertEqual([r[2] for r in skipped], ["A YouTube pick"])

    def test_a_new_playlist_that_came_out_private_is_named(self):
        # the PFML account makes every new one private, whatever is asked,
        # and members can't open a private one (measured 2026-12-05)
        with league():
            log = run(FakeSpotify(public=False))
        self.assertIn("! PFML - Ann's Submitted Tracks is private: make it public", log)
        with league():
            log = run(FakeSpotify())
        self.assertNotIn("is private", log)

    def test_needs_the_built_profiles(self):
        with sandbox(), self.assertRaises(SystemExit) as stop:
            pp.run(spotify=FakeSpotify(), log=lambda *_: None)
        self.assertIn("Run python scripts/publish.py first", str(stop.exception))


if __name__ == "__main__":
    unittest.main()
