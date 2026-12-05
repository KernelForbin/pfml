"""LIVE TEST: scripts/player_playlists.py against the real Spotify.
Read-only: it reads the account's playlists and each player's; it never
makes, adds, changes or removes anything.

Skipped unless PFML_LIVE=1, and without the Spotify keys in .env or
site/data/player_playlists.json and profiles.json (all local only). Run it
whenever player_playlists.py's use of Spotify changes:

    PFML_LIVE=1 python -m unittest discover -s tests -p test_live_player_playlists.py -v
"""
import json
import os
import unittest

import support  # noqa: F401  (puts scripts/ on the path)
import build  # noqa: E402
import league_playlists as lp  # noqa: E402
import player_playlists as pp  # noqa: E402
import round_playlists as rp  # noqa: E402

LIVE = os.environ.get("PFML_LIVE") == "1"
LINKS, PROFILES = build.OUT_DIR / pp.LINKS_FILE, build.OUT_DIR / "profiles.json"


def ready():
    # LIVE first: reading .env in an offline run would put the secret key
    # in this process, where a test that forgot a mock could use it
    if not LIVE:
        return False
    rp.supa._load_env_file()
    keys = all(os.environ.get(n) for n in ("SPOTIFY_CLIENT_ID", "SPOTIFY_CLIENT_SECRET", "SPOTIFY_REFRESH_TOKEN"))
    return keys and LINKS.exists() and PROFILES.exists()


@unittest.skipUnless(ready(), "live; needs PFML_LIVE=1, the Spotify keys in .env and site/data's "
                              "player_playlists.json and profiles.json")
class LivePlayerPlaylists(unittest.TestCase):
    def test_the_account_lists_each_players_playlist_by_its_name(self):
        # what finds a playlist again when player_playlists.json is lost
        links = pp.load_links(LINKS)
        owned = pp.my_playlists(rp.Spotify())
        for pid, link in links.items():
            self.assertEqual(owned.get(pp.playlist_name(link["name"])), lp.playlist_key(link["url"]), link["name"])

    def test_every_profile_track_is_on_its_players_playlist(self):
        links = pp.load_links(LINKS)
        players = json.loads(PROFILES.read_text(encoding="utf-8"))["players"]
        sp = rp.Spotify()
        for pid, prof in players.items():
            rows = pp.player_tracks(prof)
            if not rows:
                continue
            self.assertIn(pid, links, prof["name"])
            want, _ = pp.missing(rows, lp.playlist_items(sp, lp.playlist_key(links[pid]["url"])))
            self.assertEqual(want, [], prof["name"])
