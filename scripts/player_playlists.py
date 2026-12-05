#!/usr/bin/env python3
"""A Spotify playlist for each player: every track they've submitted.

    python scripts/player_playlists.py --dry-run     # say what's missing; change nothing
    python scripts/player_playlists.py               # make the missing playlists and fill them

Asked for 2026-12-05: each player gets "PFML - <name>'s Submitted Tracks",
linked from their profile and brought up to date with the data every
round. It reads what publish.py just built, site/data/profiles.json (the
profile page's Tracks list, so the playlist and the page agree), and puts
each player's tracks on in the order they were sent: oldest season and
round first, so a new round's track goes on the end.

The playlists are on the league's PFML Spotify account (round_playlists.py's
sign-in, .env). Whether they're public is up to the account, not what's
asked (measured 2026-12-05; README, Each player's playlist), and members
can only open a public one: a new one that came out private is named, for
the user to make public in the Spotify app. Which playlist is whose is kept in
site/data/player_playlists.json, by competitor id, so a renamed player
keeps theirs; publish.py uploads it for the profile page and backs it up.
A player not in it yet is matched to one of the account's playlists with
exactly their playlist's name before a new one is made, so losing the file
doesn't make a second copy.

Only adds, like league_playlists.py: a track already on (by id, or by
exact name and artists, since Spotify can keep another recording than the
one it was sent) isn't added again, nothing is removed or reordered, and
a rerun adds nothing. After adding it reads the playlist back and stops
if anything is missing.

Nothing secret is printed. Stdlib only.
"""
import argparse
import json
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import build  # noqa: E402
import league_playlists as lp  # noqa: E402
import round_playlists as rp  # noqa: E402

LINKS_FILE = "player_playlists.json"


def playlist_name(name):
    return f"PFML - {name}'s Submitted Tracks"


def description(name):
    return f"Every track {name} has submitted to PFML, oldest first. Added to after each round."


def season_number(key):
    m = re.search(r"[0-9]+", key or "")
    return int(m.group()) if m else 0


def player_tracks(prof):
    """A player's tracks in the order they sent them, as league_playlists'
    rows: (round label, spotify id or None, title, same_song)."""
    tracks = sorted(enumerate(prof.get("tracks") or []),
                    key=lambda it: (season_number(it[1].get("seasonKey")), it[1].get("roundNumber") or 0, it[0]))
    return [(f'{t.get("seasonLabel")} R{t.get("roundNumber")}', t.get("spotifyId"),
             f'{t.get("title")} - {t.get("artistText")}', lp.same_song(t.get("title"), t.get("artistText")))
            for _, t in tracks]


def missing(rows, have):
    """The rows not on the playlist yet, each once, in order; and the ones
    with no Spotify copy, which can't go on."""
    ids, songs = (set(x) for x in have)
    keep, skipped = [], []
    for row in rows:
        if not row[1]:
            skipped.append(row)
        elif not lp.on_playlist(row, (ids, songs)):
            ids.add(row[1])
            songs.add(row[3])
            keep.append(row)
    return keep, skipped


def my_playlists(spotify):
    """{name: id} for the playlists the signed-in account owns. The first
    one of a name wins."""
    me = spotify.call("GET", "/me")["id"]
    out, offset = {}, 0
    while True:
        page = spotify.call("GET", "/me/playlists", {"limit": 50, "offset": offset})
        for p in page.get("items") or []:
            if p and (p.get("owner") or {}).get("id") == me:
                out.setdefault(p.get("name"), p["id"])
        if not page.get("next"):
            return out
        offset += 50


def load_links(path):
    if not path.exists():
        return {}
    return (json.loads(path.read_text(encoding="utf-8")) or {}).get("players") or {}


def save_links(path, links):
    path.write_text(json.dumps({"players": links}, ensure_ascii=False, indent=1, sort_keys=True) + "\n",
                    encoding="utf-8")


def run(dry_run=False, spotify=None, log=print):
    profiles_path = build.OUT_DIR / "profiles.json"
    if not profiles_path.exists():
        raise SystemExit("No profiles.json in site/data. Run python scripts/publish.py first.")
    players = json.loads(profiles_path.read_text(encoding="utf-8"))["players"]
    links_path = build.OUT_DIR / LINKS_FILE
    links = load_links(links_path)

    spotify = spotify or rp.Spotify()
    owned = None   # the account's playlists by name, fetched once, only if a player has no link yet
    made = added = 0
    # alphabetical, so the report and any new playlists come in a steady order
    for pid, prof in sorted(players.items(), key=lambda kv: (kv[1].get("name") or "").casefold()):
        rows = player_tracks(prof)
        if not rows:
            continue
        name = playlist_name(prof["name"])
        playlist = lp.playlist_key((links.get(pid) or {}).get("url"))
        if not playlist:
            if owned is None:
                owned = my_playlists(spotify)
            playlist = owned.get(name)
        have = lp.playlist_items(spotify, playlist) if playlist else ([], [])
        want, skipped = missing(rows, have)
        status = "has" if playlist else ("would make it," if dry_run else "making it,")
        log(f"{name}: {status} {len(have[0])} on, {'would add' if dry_run else 'adding'} {len(want)}")
        for row in want:
            log(f"    {row[0]}: {row[2]}")
        for row in skipped:
            log(f"  ! {row[0]}: no Spotify copy, skipped: {row[2]}")
        if dry_run:
            continue
        if not playlist:
            playlist = spotify.create_playlist(name, description(prof["name"]))
            made += 1
            # the PFML account makes every new playlist private whatever is
            # asked, and members can't open a private one (measured
            # 2026-12-05): say so, for the user to switch it in the app
            if not spotify.call("GET", f"/playlists/{playlist}", {"fields": "public"}).get("public"):
                log(f"  ! {name} is private: make it public in Spotify (its ... menu, Make public) "
                    "before publishing, or members can't open it.")
        # saved before anything is added: a stop below still leaves the
        # link, so a rerun finds this playlist rather than making another
        if (links.get(pid) or {}).get("url") != f"https://open.spotify.com/playlist/{playlist}" \
                or links[pid].get("name") != prof["name"]:
            links[pid] = {"name": prof["name"], "url": f"https://open.spotify.com/playlist/{playlist}"}
            save_links(links_path, links)
        if want:
            lp.add_items(spotify, playlist, [r[1] for r in want])
            ids, songs = lp.playlist_items(spotify, playlist)
            gone = [r for r in want if not lp.on_playlist(r, (set(ids), set(songs)))]
            if gone:
                raise SystemExit(f"{name}: {len(gone)} track(s) didn't go on. Stopped here; the players "
                                 "above it were done, the ones below it weren't.")
            added += len(want)
    if dry_run:
        log("Dry run: nothing made or added.")
    else:
        log(f"Made {made} playlist(s) and added {added} track(s); every one checked back on its playlist.")
        log(f"Links are in site/data/{LINKS_FILE}: run python scripts/publish.py to put them on the profiles.")
    return links


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--dry-run", action="store_true", help="say what's missing; change nothing")
    args = ap.parse_args()
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")   # titles a cp1252 console can't print
    run(args.dry_run)


if __name__ == "__main__":
    main()
