"""scripts/publish.py: the album-art lookup and cache, the playlist stats,
the checks before a publish, what's sent and in what order, and the backup.
scripts/supa.py: uploads that try again, and reading a file back. Offline:
Spotify's pages and Supabase are faked here. tests/test_live_spotify.py
checks the real Spotify pages."""
import contextlib
import io
import json
import time
import unittest
import urllib.error
from unittest import mock

from support import build, make_season, publish, quiet, sandbox, uri

supa = publish.supa

ROUND = {"id": "r1", "name": "Round One", "created": "2025-01-01T00:00:00Z",
         "subs": [("aaa", "p1"), ("bbb", "p2"), ("ccc", "p3")],
         "votes": [("p1", "bbb", 2), ("p2", "aaa", 1), ("p3", "aaa", 1)]}
ROUND_TWO = {"id": "r2", "name": "Round Two", "created": "2025-01-08T00:00:00Z",
             "subs": [("ddd", "p1"), ("eee", "p2")], "votes": [("p3", "ddd", 2), ("p4", "eee", 1)]}


class FakeResponse(io.BytesIO):
    def __enter__(self):
        return self

    def __exit__(self, *exc):
        return False


def http_error(code):
    return urllib.error.HTTPError("https://open.spotify.com/oembed", code, "err", {}, None)


class ArtFor(unittest.TestCase):
    def test_returns_the_thumbnail_url(self):
        body = json.dumps({"thumbnail_url": "https://image-cdn.example/x.jpg"}).encode()
        with mock.patch("urllib.request.urlopen", return_value=FakeResponse(body)) as urlopen:
            self.assertEqual(publish.art_for("abc"), "https://image-cdn.example/x.jpg")
        self.assertEqual(urlopen.call_args[0][0].full_url,
                         "https://open.spotify.com/oembed?url=https%3A//open.spotify.com/track/abc")

    def test_rate_limit_backs_off_then_gives_up(self):
        with mock.patch("urllib.request.urlopen", side_effect=http_error(429)), \
             mock.patch("time.sleep") as sleep:
            with self.assertRaises(publish.RateLimited):
                publish.art_for("abc")
        self.assertEqual([c.args[0] for c in sleep.call_args_list], [2, 4, 8, 16])

    def test_rate_limit_then_success_returns_art(self):
        body = json.dumps({"thumbnail_url": "https://image-cdn.example/y.jpg"}).encode()
        with mock.patch("urllib.request.urlopen", side_effect=[http_error(429), FakeResponse(body)]), \
             mock.patch("time.sleep"):
            self.assertEqual(publish.art_for("abc"), "https://image-cdn.example/y.jpg")

    def test_other_errors_mean_no_art_not_a_failed_publish(self):
        for err in (http_error(404), urllib.error.URLError("offline"), ValueError("bad json")):
            with mock.patch("urllib.request.urlopen", side_effect=err):
                self.assertIsNone(publish.art_for("abc"), err)


class RefreshArt(unittest.TestCase):
    def test_looks_up_only_tracks_not_already_cached(self):
        with sandbox() as root, quiet():
            make_season(root / "data" / "season1", [ROUND])
            publish.ART_CACHE.write_text(json.dumps({"aaa": "https://cached/a.jpg"}))
            with mock.patch.object(publish, "art_for", side_effect=lambda t: f"https://new/{t}.jpg") as art_for, \
                 mock.patch("time.sleep"):
                publish.refresh_art()
            cache = json.loads(publish.ART_CACHE.read_text())
        self.assertEqual(sorted(c.args[0] for c in art_for.call_args_list), ["bbb", "ccc"])
        self.assertEqual(cache, {"aaa": "https://cached/a.jpg", "bbb": "https://new/bbb.jpg",
                                 "ccc": "https://new/ccc.jpg"})

    def test_rate_limit_stops_early_and_keeps_what_it_found(self):
        def art_for(track):
            if track == "ccc":
                raise publish.RateLimited()
            return f"https://new/{track}.jpg"
        with sandbox() as root, quiet():
            make_season(root / "data" / "season1", [ROUND])
            with mock.patch.object(publish, "art_for", side_effect=art_for), mock.patch("time.sleep"):
                publish.refresh_art()
            cache = json.loads(publish.ART_CACHE.read_text())
        self.assertEqual(cache, {"aaa": "https://new/aaa.jpg", "bbb": "https://new/bbb.jpg"})


class AllPlayers(unittest.TestCase):
    def test_first_name_seen_for_an_id_wins(self):
        with sandbox() as root:
            make_season(root / "data" / "season1", [ROUND], players={"p1": "Ann"})
            make_season(root / "data" / "season2", [ROUND], players={"p1": "Annie", "p2": "Ben"})
            players = publish.all_players()
        self.assertEqual(players, [{"competitor_id": "p1", "name": "Ann"},
                                   {"competitor_id": "p2", "name": "Ben"}])


class Supabase:
    """A stand-in for the project: two buckets that remember what they're
    sent, in order. `holds` is what the buckets have to start with,
    {(bucket, name): bytes}; `fail_on` is a file name whose upload stops the
    publish, as a dropped connection would after its retries."""

    def __init__(self, holds=None, fail_on=None):
        self.objects, self.sent, self.requests, self.fail_on = dict(holds or {}), [], [], fail_on

    def upload(self, bucket, name, data, content_type):
        if name == self.fail_on:
            raise SystemExit(f"Couldn't reach Supabase to upload {bucket}/{name}")
        self.sent.append((bucket, name))
        self.objects[(bucket, name)] = data

    def download(self, bucket, name):
        return self.objects.get((bucket, name))

    def request(self, method, path, **kw):
        self.requests.append((method, path))

    def names(self, bucket):
        return [n for b, n in self.sent if b == bucket]

    def publish(self, *args, keys=True):
        with mock.patch.object(publish, "refresh_art"), mock.patch.object(publish, "fetch_site_rounds"), \
             mock.patch.object(supa, "config"), mock.patch.object(supa, "has_keys", return_value=keys), \
             mock.patch.object(supa, "request", side_effect=self.request), \
             mock.patch.object(supa, "upload", side_effect=self.upload), \
             mock.patch.object(supa, "download", side_effect=self.download), \
             mock.patch("sys.argv", ["publish.py", *args]):
            publish.main()
        return self


class Backup(unittest.TestCase):
    def test_the_art_cache_and_translations_are_backed_up(self):
        with sandbox() as root, quiet():
            make_season(root / "data" / "season1", [ROUND])
            (root / "data" / "track_art.json").write_text("{}")
            (root / "data" / "translations.json").write_text('{"comments": {}, "notes": {}}')
            backed_up = Supabase().publish().names(publish.EXPORT_BUCKET)
        self.assertIn("track_art.json", backed_up)
        self.assertIn("translations.json", backed_up, "hand-made, so only the backup could replace it")
        self.assertIn("season1/votes.csv", backed_up)

    def test_missing_local_files_are_simply_skipped(self):
        with sandbox() as root, quiet():
            make_season(root / "data" / "season1", [ROUND])
            backed_up = Supabase().publish().names(publish.EXPORT_BUCKET)
        self.assertNotIn("track_art.json", backed_up)
        self.assertNotIn("translations.json", backed_up)
        self.assertIn("season1/votes.csv", backed_up)

    def test_the_hand_kept_files_with_no_other_copy_are_backed_up(self):
        # found 2026-11-30: the playlist matches set by hand had no copy but
        # the laptop's, and Home's two hand-kept files only the members'
        # bucket, which the next publish overwrites
        with sandbox() as root, quiet():
            make_season(root / "data" / "season1", [ROUND])
            (root / "data" / "playlist_overrides.json").write_text("{}")
            (root / "site" / "data" / "round_material.json").write_text('{"rounds": {}}')
            (root / "site" / "data" / "playlists.json").write_text("{}")
            # which Spotify playlist is whose (scripts/player_playlists.py)
            (root / "site" / "data" / "player_playlists.json").write_text('{"players": {}}')
            backed_up = Supabase().publish().names(publish.EXPORT_BUCKET)
        for name in ("playlist_overrides.json", "site-data/round_material.json", "site-data/playlists.json",
                     "site-data/player_playlists.json"):
            self.assertIn(name, backed_up)

    def test_a_file_that_changed_has_its_old_copy_kept_first(self):
        # found 2026-11-30: a publish overwrote the only other copy of every
        # file with whatever was local, damaged or not
        old = b"the copy from the last publish"
        with sandbox() as root, quiet():
            make_season(root / "data" / "season1", [ROUND])
            (root / "data" / "translations.json").write_text('{"comments": {}, "notes": {}}')
            project = Supabase({(publish.EXPORT_BUCKET, "translations.json"): old})
            with mock.patch("time.gmtime", return_value=time.struct_time((2030, 1, 2, 3, 4, 5, 0, 2, 0))):
                project.publish()
        sent = project.names(publish.EXPORT_BUCKET)
        kept = "history/2030-01-02T030405Z/translations.json"
        self.assertIn(kept, sent)
        self.assertLess(sent.index(kept), sent.index("translations.json"), "the old copy is safe before it's replaced")
        self.assertEqual(project.objects[(publish.EXPORT_BUCKET, kept)], old)
        self.assertEqual(project.objects[(publish.EXPORT_BUCKET, "translations.json")], b'{"comments": {}, "notes": {}}')
        self.assertEqual([n for n in sent if n.startswith("history/")], [kept], "a new file has nothing to keep")

    def test_a_file_the_bucket_already_has_isnt_sent_again(self):
        with sandbox() as root, quiet():
            folder = make_season(root / "data" / "season1", [ROUND])
            same = {(publish.EXPORT_BUCKET, "season1/votes.csv"): (folder / "votes.csv").read_bytes()}
            sent = Supabase(same).publish().names(publish.EXPORT_BUCKET)
        self.assertNotIn("season1/votes.csv", sent)
        self.assertIn("season1/rounds.csv", sent)
        self.assertFalse([n for n in sent if n.startswith("history/")])

    def test_the_backup_is_finished_before_members_data_starts(self):
        with sandbox() as root, quiet():
            make_season(root / "data" / "season1", [ROUND])
            buckets = [b for b, _ in Supabase().publish().sent]
        self.assertEqual(buckets, sorted(buckets, key=[publish.EXPORT_BUCKET, publish.DATA_BUCKET].index))


class WhatMembersAreSent(unittest.TestCase):
    def test_every_file_the_build_writes_and_index_last(self):
        with sandbox() as root, quiet():
            make_season(root / "data" / "season1", [ROUND])
            make_season(root / "data" / "season2", [ROUND])
            sent = Supabase().publish().names(publish.DATA_BUCKET)
            built = sorted(p.name for p in (root / "site" / "data").glob("*.json"))
        # a file build.py starts writing has to be added to publish.SITE_FILES
        self.assertEqual(sorted(sent), built)
        self.assertEqual(sent[-1], "index.json", "Home follows index.json to the rest, so it lands last")
        self.assertEqual(sent[:2], ["season1.json", "season2.json"])

    def test_the_kept_files_go_too(self):
        with sandbox() as root, quiet():
            make_season(root / "data" / "season1", [ROUND])
            (root / "site" / "data" / "round_material.json").write_text('{"rounds": {}}')
            (root / "site" / "data" / "playlists.json").write_text("{}")
            (root / "site" / "data" / "player_playlists.json").write_text('{"players": {}}')
            sent = Supabase().publish().names(publish.DATA_BUCKET)
        self.assertIn("round_material.json", sent)
        self.assertIn("playlists.json", sent)
        self.assertIn("player_playlists.json", sent, "the profile page's playlist links")

    def test_anything_else_in_the_folder_stays_there(self):
        # found 2026-11-30: every *.json in site/data went to the members' bucket
        out = io.StringIO()
        with sandbox() as root, contextlib.redirect_stdout(out):
            make_season(root / "data" / "season1", [ROUND])
            (root / "site" / "data" / "season1 - Copy.json").write_text("{}")
            (root / "site" / "data" / "scratch.json").write_text("{}")
            sent = Supabase().publish().names(publish.DATA_BUCKET)
        self.assertNotIn("scratch.json", sent)
        self.assertNotIn("season1 - Copy.json", sent)
        self.assertIn("Not part of the site, so not uploaded: scratch.json, season1 - Copy.json", out.getvalue())

    def test_a_dry_run_sends_nothing(self):
        with sandbox() as root, quiet():
            make_season(root / "data" / "season1", [ROUND])
            project = Supabase().publish("--dry-run", keys=False)
        self.assertEqual((project.sent, project.requests), ([], []))

    def test_an_upload_that_fails_leaves_the_old_index_in_place(self):
        # found 2026-11-30: files went up in alphabetical order, so index.json
        # was the third of a dozen, and a publish that stopped after it left
        # Home pointing at a round the season file didn't have yet
        with sandbox() as root, quiet():
            make_season(root / "data" / "season1", [ROUND])
            project = Supabase(fail_on="profiles.json")
            with self.assertRaises(SystemExit):
                project.publish()
        self.assertNotIn("index.json", project.names(publish.DATA_BUCKET))


class ChecksBeforePublishing(unittest.TestCase):
    """Nothing is sent when the build warned, or has less than the last
    build here had (README, Publish checks)."""

    def refused(self, project, *args):
        out = io.StringIO()
        with self.assertRaises(SystemExit) as stop, contextlib.redirect_stdout(out):
            project.publish(*args)
        self.assertEqual((project.sent, project.requests), ([], []), "refused means nothing at all was sent")
        return out.getvalue() + str(stop.exception)

    def test_a_first_publish_has_nothing_to_be_held_to(self):
        with sandbox() as root, quiet():
            make_season(root / "data" / "season1", [ROUND])
            self.assertIn("index.json", Supabase().publish().names(publish.DATA_BUCKET))

    def test_a_build_that_warned_isnt_published(self):
        with sandbox() as root, quiet():
            folder = make_season(root / "data" / "season1", [ROUND])
            (folder / "votes.csv").unlink()
            said = self.refused(Supabase())
        self.assertIn("season1: votes.csv is missing", said)
        self.assertIn("Nothing was sent", said)

    def test_a_missing_daily_double_file_isnt_published(self):
        # the review's example: the file gone, every bonus gone with it, and
        # not a word from the build, which reads "no file" as "no such rule"
        doubles = {"reviewedRounds": [{"roundId": "r1"}],
                   "requests": [{"roundId": "r1", "spotifyUri": uri("aaa"), "submitterId": "p1", "decision": "accepted"}]}
        with sandbox() as root, quiet():
            folder = make_season(root / "data" / "season1", [ROUND], daily_doubles=doubles)
            Supabase().publish()
            (folder / "daily_doubles.json").unlink()
            said = self.refused(Supabase())
        self.assertIn("season1: 0 Daily Doubles, where the last build had 1", said)

    def test_fewer_rounds_prompt_writers_or_translations_arent_published(self):
        writers = {"rounds": {"r1": {"prompters": ["p1"], "commissioner": True, "certainty": "confirmed"}}}
        with sandbox() as root, quiet():
            folder = make_season(root / "data" / "season1", [ROUND, ROUND_TWO])
            (folder / "prompters.json").write_text(json.dumps(writers), encoding="utf-8")
            Supabase().publish()
            (folder / "prompters.json").unlink()
            said = self.refused(Supabase())
            self.assertIn("season1: 0 rounds with a prompt writer, where the last build had 1", said)
            (folder / "prompters.json").write_text(json.dumps(writers), encoding="utf-8")
            make_season(root / "data" / "season1", [ROUND])
            said = self.refused(Supabase())
        self.assertIn("season1: 1 rounds, where the last build had 2", said)
        self.assertIn("season1: 3 tracks, where the last build had 5", said)

    def test_a_refusal_puts_the_built_files_back_as_they_were(self):
        # or the next run would be held to the bad build, and pass
        with sandbox() as root, quiet():
            folder = make_season(root / "data" / "season1", [ROUND, ROUND_TWO])
            Supabase().publish()
            good = (root / "site" / "data" / "season1.json").read_bytes()
            make_season(folder, [ROUND])
            self.refused(Supabase())
            self.assertEqual((root / "site" / "data" / "season1.json").read_bytes(), good)
            self.refused(Supabase())   # and so it's refused again, not waved through

    def test_force_publishes_what_the_checks_objected_to(self):
        out = io.StringIO()
        with sandbox() as root, contextlib.redirect_stdout(out):
            folder = make_season(root / "data" / "season1", [ROUND, ROUND_TWO])
            Supabase().publish()
            make_season(folder, [ROUND])
            sent = Supabase().publish("--force").names(publish.DATA_BUCKET)
        self.assertIn("index.json", sent)
        self.assertIn("season1: 1 rounds, where the last build had 2", out.getvalue())
        self.assertIn("Going on anyway (--force).", out.getvalue())

    def test_a_dry_run_is_checked_too(self):
        with sandbox() as root, quiet():
            folder = make_season(root / "data" / "season1", [ROUND])
            (folder / "submissions.csv").unlink()
            self.assertIn("submissions.csv is missing", self.refused(Supabase(), "--dry-run"))

    def test_the_counts_come_from_what_the_pages_are_sent(self):
        with sandbox() as root, quiet():
            folder = make_season(root / "data" / "season1", [ROUND, ROUND_TWO])
            data, _ = build.build_season(folder, "season1", "Season 1")
        self.assertEqual(publish.season_facts(data), {"rounds": 2, "tracks": 5, "votes": 5, "Daily Doubles": 0,
                                                      "rounds with a prompt writer": 0, "translations": 0,
                                                      "gifts": 0})


class Answer(io.BytesIO):
    def __enter__(self):
        return self

    def __exit__(self, *exc):
        return False


def storage_error(code, body=b"{}"):
    return urllib.error.HTTPError("https://example.supabase.co/storage", code, "err", {}, io.BytesIO(body))


class SupaStorage(unittest.TestCase):
    """scripts/supa.py's two storage calls, against a faked urlopen."""

    def call(self, answers, fn, *args):
        answers = list(answers)

        def urlopen(req, timeout=None):
            self.asked.append((req.get_method(), req.full_url))
            a = answers.pop(0)
            if isinstance(a, Exception):
                raise a
            return Answer(a)

        self.asked = []
        with mock.patch.object(supa, "config", return_value=("https://example.supabase.co", "sb_secret_made_up")), \
             mock.patch("urllib.request.urlopen", side_effect=urlopen), mock.patch("time.sleep") as self.slept:
            return fn(*args)

    def test_an_upload_tries_again_after_a_dropped_connection_or_a_busy_server(self):
        for first in (urllib.error.URLError("reset"), TimeoutError("timed out"), storage_error(503), storage_error(429)):
            with self.subTest(type(first).__name__):
                self.call([first, b"{}"], supa.upload, "league-data", "index.json", b"{}", "application/json")
                self.assertEqual(len(self.asked), 2)
                self.assertEqual([c.args[0] for c in self.slept.call_args_list], [supa.RETRY_WAITS[0]])

    def test_an_upload_gives_up_after_three_tries_and_says_which_file(self):
        with self.assertRaises(SystemExit) as stop:
            self.call([urllib.error.URLError("reset")] * 3, supa.upload, "league-data", "index.json", b"{}", "application/json")
        self.assertEqual(len(self.asked), 3)
        self.assertIn("league-data/index.json", str(stop.exception))

    def test_a_refused_upload_isnt_tried_again(self):
        with self.assertRaises(SystemExit) as stop:
            self.call([storage_error(403, b'{"message":"no"}')], supa.upload, "league-data", "index.json", b"{}", "application/json")
        self.assertEqual(len(self.asked), 1)
        self.assertIn("HTTP 403", str(stop.exception))

    def test_a_name_with_spaces_is_sent_as_a_url(self):
        self.call([b"{}"], supa.upload, "league-exports", "season1/votes (1).csv", b"x", "text/csv")
        self.assertEqual(self.asked, [("POST", "https://example.supabase.co/storage/v1/object/league-exports/season1/votes%20%281%29.csv")])

    def test_a_download_gives_the_bytes(self):
        self.assertEqual(self.call([b"a,b\n1,2\n"], supa.download, "league-exports", "season1/votes.csv"), b"a,b\n1,2\n")
        self.assertEqual(self.asked[0][0], "GET")

    def test_a_file_the_bucket_doesnt_have_is_none_not_an_error(self):
        # measured 2026-11-30: HTTP 400, with the 404 inside the body
        missing = b'{"statusCode":"404","error":"not_found","message":"Object not found","code":"NoSuchKey"}'
        self.assertIsNone(self.call([storage_error(400, missing)], supa.download, "league-exports", "nope.json"))
        self.assertIsNone(self.call([storage_error(404)], supa.download, "league-exports", "nope.json"))

    def test_any_other_refusal_stops_a_download(self):
        # or a file the bucket has would read as "new", and its old copy never kept
        for error in (storage_error(400, b'{"statusCode":"403","error":"Unauthorized"}'), storage_error(400, b"not json"),
                      storage_error(500), urllib.error.URLError("down")):
            with self.subTest(str(error)), self.assertRaises(SystemExit):
                self.call([error], supa.download, "league-exports", "season1/votes.csv")


def playlist_page(count):
    # the one tag publish.py reads from open.spotify.com/playlist/<id>
    return f'<html><head><meta name="music:song_count" content="{count}"/></head></html>'


def embed_page(durations):
    # open.spotify.com/embed/playlist/<id>: __NEXT_DATA__, at most 100 tracks
    data = {"props": {"pageProps": {"state": {"data": {"entity": {
        "trackList": [{"uri": f"spotify:track:t{i}", "duration": d} for i, d in enumerate(durations)]}}}}}}
    return f'<script id="__NEXT_DATA__" type="application/json">{json.dumps(data)}</script>'


class PlaylistStats(unittest.TestCase):
    def stats(self, count, durations):
        pages = {"https://open.spotify.com/playlist/p1": playlist_page(count) if count is not None else "<html></html>",
                 "https://open.spotify.com/embed/playlist/p1": embed_page(durations) if durations is not None else "<html></html>"}
        with mock.patch.object(publish, "fetch_page", side_effect=pages.get):
            return publish.playlist_stats("p1")

    def test_up_to_100_tracks_the_running_time_is_exact(self):
        self.assertEqual(self.stats(3, [60000, 120000, 180000]), {"tracks": 3, "durationMs": 360000, "exact": True})

    def test_past_100_tracks_it_is_an_estimate_from_the_average(self):
        self.assertEqual(self.stats(300, [200000] * 100), {"tracks": 300, "durationMs": 60000000, "exact": False})

    def test_a_page_that_changed_shape_means_no_stats_not_a_crash(self):
        self.assertIsNone(self.stats(None, [60000]))
        self.assertIsNone(self.stats(3, None))
        self.assertIsNone(publish.parse_embed_durations('<script id="__NEXT_DATA__" type="application/json">{"props": {}}</script>'))

    def test_refresh_keeps_the_last_good_numbers_when_a_lookup_fails(self):
        with sandbox() as root, quiet():
            out = root / "site" / "data"
            (out / "playlists.json").write_text(json.dumps({
                "leagueWide": [{"label": "A", "url": "https://open.spotify.com/playlist/aaa?si=x"}],
                "seasons": [{"season": "Season 1", "items": [{"label": "B", "url": "https://open.spotify.com/playlist/bbb"},
                                                             {"label": "C", "url": None}]}]}))
            (out / "playlist_stats.json").write_text(json.dumps({"bbb": {"tracks": 9, "durationMs": 1, "exact": True}}))
            fresh = {"aaa": {"tracks": 2, "durationMs": 5, "exact": True}}
            with mock.patch.object(publish, "playlist_stats", side_effect=fresh.get), mock.patch("time.sleep"):
                publish.refresh_playlist_stats()
            stats = json.loads((out / "playlist_stats.json").read_text())
        self.assertEqual(stats, {"aaa": {"tracks": 2, "durationMs": 5, "exact": True},
                                 "bbb": {"tracks": 9, "durationMs": 1, "exact": True}})


if __name__ == "__main__":
    unittest.main()
