#!/usr/bin/env python3
"""Build the site data and publish it to Supabase, where only members can
read it. This replaces "commit the JSON and let GitHub Pages serve it": the
season data no longer lives in the public repo or on the public site.

    python scripts/publish.py            build, check, then upload
    python scripts/publish.py --dry-run  build, check, and list what would upload
    python scripts/publish.py --force    upload even though the checks object

A dry run sends nothing to Supabase, but it does everything else: it
rewrites site/data and site/seasonN.html, fetches finished site rounds and
looks up album art.

What it does:
  0. fetches the rounds voted on pfml.fun whose voting has closed into
     data/<season>/site_rounds.json, which the build counts next to the
     exports (README, Site rounds in the stats); then looks up album art
     for any track it hasn't seen before (Spotify's public oEmbed endpoint,
     no key or account) and caches it in data/track_art.json, so the build
     itself stays offline
  1. runs scripts/build.py (site/data/*.json + site/seasonN.html), then
     writes site/data/playlist_stats.json: each home-page playlist's track
     count and running time, from Spotify's public pages (no key)
  2. stops, sending nothing, if the build warned about anything or has less
     of something than the last build here had (README, Publish checks)
  3. backs up data/season*/ (CSVs and the hand-kept JSON), the other
     hand-kept and costly local files, and the two hand-kept files in
     site/data, to the private `league-exports` bucket, so the only copy
     isn't on one laptop. A file that changed has its old copy kept under
     history/ first
  4. uploads the site's files from site/data to the private `league-data`
     bucket, index.json last
  5. upserts every competitor into the `players` table, so invites can
     name them

Needs SUPABASE_URL and SUPABASE_SECRET_KEY in .env (see scripts/supa.py).
Still stdlib-only.
"""
import argparse
import contextlib
import json
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import build  # noqa: E402
import supa   # noqa: E402

DATA_BUCKET = "league-data"
EXPORT_BUCKET = "league-exports"

# What the pages read, beside each season's own file. index.json is last on
# purpose (see data_files). The kept ones are never built: two are kept by
# hand, and player_playlists.json (which playlist is whose) is written by
# scripts/player_playlists.py. All three are backed up too.
HAND_KEPT_SITE_FILES = ("playlists.json", "round_material.json", "player_playlists.json")
SITE_FILES = ("career.json", "profiles.json", "lookup.json", "catalog.json", "vault.json", "playlist_stats.json",
              ) + HAND_KEPT_SITE_FILES + ("index.json",)


def all_players():
    """Every competitor across every season. Same join as the Career page:
    the first name seen for an id wins."""
    names = {}
    for folder in build.season_folders():
        for r in build.read_csv(folder / "competitors.csv"):
            names.setdefault(r["ID"], r["Name"])
    return [{"competitor_id": cid, "name": n} for cid, n in names.items()]


ART_CACHE = build.DATA_DIR / "track_art.json"


def backup_files():
    """What goes to the export bucket: every season folder's CSVs and JSON
    (the exports, and Season 3's hand-kept daily_doubles.json), plus the
    local-only files the build reads that would cost to rebuild: the
    album-art cache (hundreds of rate-limited Spotify lookups) and the
    hand-kept translations."""
    files = [p for f in build.season_folders() for p in sorted(f.iterdir()) if p.suffix in (".csv", ".json")]
    extras = (ART_CACHE, build.DATA_DIR / build.TRANSLATIONS_FILE,
              # hand-set matches for round_playlists.py, and the kept files
              # that live beside the built ones (found 2026-11-30: none had a
              # copy anywhere but this laptop and, for the kept ones, the
              # bucket the next publish overwrites)
              build.DATA_DIR / "playlist_overrides.json") + tuple(build.OUT_DIR / n for n in HAND_KEPT_SITE_FILES)
    files += [p for p in extras if p.exists()]
    return files


def backup_name(path):
    """Where a backed-up file goes in the export bucket: its path under
    data/, or site-data/<name> for one from site/data."""
    if path.parent == build.OUT_DIR:
        return f"site-data/{path.name}"
    return path.relative_to(build.DATA_DIR).as_posix()


def back_up(files, stamp):
    """Copies each file to the export bucket, keeping what it replaces. A
    file that differs from the bucket's copy first has that copy saved as
    history/<stamp>/<name>; one that's the same isn't sent again. Found
    2026-11-30: every publish used to overwrite the bucket's copy with
    whatever was local, so a hand-kept file damaged here took its only
    backup with it, in the same run that published the damage."""
    sent = kept = 0
    for path in files:
        name, new = backup_name(path), path.read_bytes()
        old = supa.download(EXPORT_BUCKET, name)
        if old == new:
            continue
        ctype = "text/csv" if path.suffix == ".csv" else "application/json"
        if old is not None:
            supa.upload(EXPORT_BUCKET, f"history/{stamp}/{name}", old, ctype)
            kept += 1
        supa.upload(EXPORT_BUCKET, name, new, ctype)
        sent += 1
    print(f"Backed up {len(files)} files to {EXPORT_BUCKET}: {sent} new or changed"
          + (f", {kept} old cop{'y' if kept == 1 else 'ies'} kept under history/{stamp}/." if kept else "."))


def fetch_site_rounds():
    """Rounds voted on pfml.fun whose voting has closed, from the database's
    site_rounds_export() (secret key only), into data/<season>/site_rounds.json
    for the build (README, Site rounds in the stats). The database hands over
    a round only once its voting has closed, so who sent which track can't
    leave it any earlier, whatever this script does. A season with no such
    round keeps any file it has, with a warning, rather than losing it."""
    data = supa.request("POST", "/rest/v1/rpc/site_rounds_export", body={}) or {}
    players = data.get("players") or {}
    # the names of seasons set up on the site (README, Seasons on the site)
    season_names = data.get("seasons") or {}
    by_season = {}
    for r in data.get("rounds") or []:
        if not re.fullmatch(r"season\d+", r.get("season_key") or ""):
            raise SystemExit(f"Site round {r.get('name')!r} has a season key the build can't use: {r.get('season_key')!r}")
        by_season.setdefault(r["season_key"], []).append(r)
    for key, rounds in sorted(by_season.items()):
        folder = build.DATA_DIR / key
        folder.mkdir(exist_ok=True)
        # a Spectator who didn't vote still has a line with their name
        # (README, Spectators' podium points)
        ids = ({s.get("submitter") for r in rounds for s in r["submissions"]} | {v["voter"] for r in rounds for v in r["votes"]}
               | {pid for r in rounds for pid in r.get("spectators") or []})
        out = {"rounds": rounds, "players": {pid: players[pid] for pid in sorted(ids) if pid in players}}
        if season_names.get(key):
            out["season_name"] = season_names[key]
        (folder / build.SITE_ROUNDS_FILE).write_text(json.dumps(out, ensure_ascii=False, indent=1, sort_keys=True),
                                                     encoding="utf-8")
        print(f"Site rounds: {key}: {len(rounds)} finished round(s) voted on pfml.fun.")
    for folder in build.season_folders():
        if folder.name not in by_season and (folder / build.SITE_ROUNDS_FILE).exists():
            print(f"  ! {folder.name}/{build.SITE_ROUNDS_FILE} is here but the database has no finished site round "
                  f"for {folder.name}; it's kept as it is.")
    if not by_season:
        print("Site rounds: none finished yet.")


class RateLimited(Exception):
    pass


def art_for(track_id):
    """Album art for one track from Spotify's oEmbed endpoint (public, no
    key). None when there's no art or the lookup fails; the page then
    shows a placeholder, and the next publish tries again. Spotify answers
    bursts with 429, so back off and retry, and give up for this run (raise
    RateLimited) if it keeps refusing."""
    url = "https://open.spotify.com/oembed?url=" + urllib.parse.quote(f"https://open.spotify.com/track/{track_id}")
    req = urllib.request.Request(url, headers={"User-Agent": "pfml-publish"})
    for wait in (2, 4, 8, 16, None):
        try:
            with urllib.request.urlopen(req, timeout=15) as r:
                return json.loads(r.read()).get("thumbnail_url")
        except urllib.error.HTTPError as e:
            if e.code != 429:
                return None
            if wait is None:
                raise RateLimited()
            time.sleep(wait)
        except Exception:  # noqa: BLE001 - art is decoration; never block a publish on it
            return None


def refresh_art():
    """Fill data/track_art.json for every track id in the exports that it
    doesn't have yet. Only new tracks are looked up, so after the first run
    this is a handful of requests per export."""
    cache = {}
    if ART_CACHE.exists():
        cache = json.loads(ART_CACHE.read_text(encoding="utf-8"))
    ids = set()
    for folder in build.season_folders():
        for r in build.read_csv(folder / "submissions.csv"):
            tid = build.track_id(r.get("Spotify URI"))
            if tid:
                ids.add(tid)
        # rounds voted on the site: their Spotify tracks and Spotify copies
        ids |= {e["spotifyId"] for e in build.site_season_rows(folder)[4].values() if e.get("spotifyId")}
    missing = sorted(i for i in ids if not cache.get(i))
    if not missing:
        print(f"Album art: all {len(ids)} tracks cached.")
        return
    print(f"Album art: looking up {len(missing)} new track(s), one at a time...")
    try:
        for n, tid in enumerate(missing, 1):
            art = art_for(tid)
            if art:
                cache[tid] = art
            if n % 50 == 0:
                print(f"  {n}/{len(missing)}")
                ART_CACHE.write_text(json.dumps(cache, indent=0, sort_keys=True), encoding="utf-8")
            time.sleep(0.35)
    except RateLimited:
        print("  Spotify is rate limiting; stopping here. The rest will be looked up next publish.")
    ART_CACHE.write_text(json.dumps(cache, indent=0, sort_keys=True), encoding="utf-8")
    found = sum(1 for i in missing if cache.get(i))
    print(f"Album art: found {found} of {len(missing)}; {len(missing) - found} left for next publish.")


# ---- playlist tiles: track count and running time ----
# No key needed, but neither source is a documented API, so every step
# degrades to "no stats" rather than failing a publish. Measured
# 2026-09-22: the playlist page's <meta name="music:song_count"> is the
# full count (319 for a 319-track playlist); the embed page's __NEXT_DATA__
# lists each track's duration, but only the first 100 tracks, and ignores
# ?offset=. So up to 100 tracks the running time is exact; past that it's
# the first 100's average times the count, and marked as an estimate.

PLAYLIST_STATS = "playlist_stats.json"


def fetch_page(url):
    req = urllib.request.Request(url, headers={"User-Agent": "pfml-publish"})
    try:
        with urllib.request.urlopen(req, timeout=15) as r:
            return r.read().decode("utf-8", "replace")
    except Exception:  # noqa: BLE001 - decoration; never block a publish on it
        return None


def parse_track_count(page_html):
    m = re.search(r'<meta name="music:song_count" content="(\d+)"', page_html or "")
    return int(m.group(1)) if m else None


def parse_embed_durations(embed_html):
    m = re.search(r'<script id="__NEXT_DATA__" type="application/json">(.*?)</script>', embed_html or "", re.S)
    try:
        tracks = json.loads(m.group(1))["props"]["pageProps"]["state"]["data"]["entity"]["trackList"]
        return [int(t["duration"]) for t in tracks]
    except (AttributeError, KeyError, TypeError, ValueError):
        return None


def playlist_stats(pid):
    """{"tracks", "durationMs", "exact"} for one public playlist, or None."""
    count = parse_track_count(fetch_page(f"https://open.spotify.com/playlist/{pid}"))
    durations = parse_embed_durations(fetch_page(f"https://open.spotify.com/embed/playlist/{pid}"))
    if count is None or not durations:
        return None
    if len(durations) >= count:
        return {"tracks": count, "durationMs": sum(durations[:count]), "exact": True}
    return {"tracks": count, "durationMs": round(sum(durations) / len(durations) * count), "exact": False}


def refresh_playlist_stats():
    """site/data/playlist_stats.json, keyed by playlist id, for every link in
    the hand-kept playlists.json. A lookup that fails keeps the last good
    numbers, so a bad day at Spotify doesn't blank the tiles."""
    src, out = build.OUT_DIR / "playlists.json", build.OUT_DIR / PLAYLIST_STATS
    if not src.exists():
        return
    pl = json.loads(src.read_text(encoding="utf-8"))
    items = list(pl.get("leagueWide", [])) + [i for g in pl.get("seasons", []) for i in g.get("items", [])]
    ids = [pid for pid in (build.playlist_id(i.get("url") or "") for i in items) if pid]
    old = json.loads(out.read_text(encoding="utf-8")) if out.exists() else {}
    stats = {}
    for pid in ids:
        stats[pid] = playlist_stats(pid) or old.get(pid)
        time.sleep(0.35)
    stats = {k: v for k, v in stats.items() if v}
    out.write_text(json.dumps(stats, indent=0, sort_keys=True), encoding="utf-8")
    print(f"Playlists: stats for {len(stats)} of {len(ids)}.")


# ---- checks before anything is sent (README, Publish checks) ----
# Found 2026-11-30: a build can be wrong without failing. A season folder
# missing its votes.csv or its daily_doubles.json, or a hand-kept file an
# editor broke, built happily (every track a winner; no bonuses; no prompt
# writers) and went straight to members. Two checks now stand between a
# build and an upload: nothing the build warned about, and nothing the last
# build here had that this one has less of.

class Listening:
    """Stands in for sys.stdout while the build runs: passes every print
    through, and keeps the warnings (lines starting "  !")."""

    def __init__(self, out):
        self.out, self.heard = out, []

    def write(self, text):
        self.heard.append(text)
        return self.out.write(text)

    def flush(self):
        self.out.flush()

    def warnings(self):
        return [line.strip() for line in "".join(self.heard).splitlines() if line.lstrip().startswith("!")]


def season_facts(data):
    """Counts from one season's built JSON that only grow as a season is
    played and looked after. Any of them dropping means an input went
    missing or broke, not that the league changed."""
    def keys_in(node, names):
        if isinstance(node, dict):
            return sum((k in names and bool(v)) + keys_in(v, names) for k, v in node.items())
        if isinstance(node, list):
            return sum(keys_in(v, names) for v in node)
        return 0

    rounds = data.get("rounds") or []
    songs = [s for r in rounds for s in r.get("songs") or []]
    return {
        "rounds": len(rounds),
        "tracks": len(songs),
        "votes": sum(len(s.get("votes") or []) for s in songs),
        "Daily Doubles": len((data.get("dailyDouble") or {}).get("used") or []),
        "rounds with a prompt writer": sum(1 for r in rounds if r.get("promptBy")),
        "translations": keys_in(rounds, {"translation", "noteTranslation"}),
        "gifts": keys_in(rounds, {"giftTo"}),
    }


def lost_ground(before):
    """What this build has less of than the one it replaced: a line for each
    season file that's gone, and each count that dropped. `before` is the
    built files as they were, {name: bytes}."""
    lost = []
    for name in sorted(n for n in before if re.fullmatch(r"season\d+\.json", n)):
        path = build.OUT_DIR / name
        if not path.exists():
            lost.append(f"{name} was built last time and isn't now")
            continue
        try:
            old = season_facts(json.loads(before[name]))
        except ValueError:
            continue   # the old copy was unreadable: nothing to hold the new one to
        new = season_facts(json.loads(path.read_text(encoding="utf-8")))
        lost += [f"{name[:-5]}: {new[what]} {what}, where the last build had {old[what]}"
                 for what in old if new[what] < old[what]]
    return lost


def data_files():
    """(the files for the members' bucket, in sending order; what else is in
    site/data). By name, never "every .json": a scratch copy left there used
    to go to members too. index.json goes last: Home reads it first and
    follows it to the rest, and the Commissioner page reads its upload time
    as "last published", so sent last it marks a publish that finished."""
    seasons = [f"season{int(re.search(r'[0-9]+', f.name).group())}.json" for f in build.season_folders()]
    wanted = [build.OUT_DIR / n for n in seasons + list(SITE_FILES)]
    files = [p for p in wanted if p.exists()]
    return files, sorted(p.name for p in build.OUT_DIR.glob("*.json") if p not in files)


def main():
    ap = argparse.ArgumentParser(description="Build and publish PFML data to Supabase.")
    ap.add_argument("--dry-run", action="store_true", help="build, check and list uploads; send nothing to Supabase")
    ap.add_argument("--force", action="store_true",
                    help="publish even though the checks object (a round really was removed, say)")
    args = ap.parse_args()

    # the built files as they are now, to compare with and to put back
    before = {p.name: p.read_bytes() for p in sorted(build.OUT_DIR.glob("*.json"))} if build.OUT_DIR.exists() else {}

    heard = Listening(sys.stdout)
    with contextlib.redirect_stdout(heard):
        # read-only, so a dry run fetches them too (but needs the keys for it)
        if args.dry_run and not supa.has_keys():
            print("Site rounds: not fetched (no keys in .env); the build uses any saved site_rounds.json.")
        else:
            fetch_site_rounds()
        refresh_art()
        print("Building...")
        build.main()
    refresh_playlist_stats()

    problems = heard.warnings() + lost_ground(before)
    if problems:
        print(f"\nThe checks found {len(problems)} thing(s) a publish would put in front of members:")
        for line in problems:
            print(f"  - {line.lstrip('! ')}")
        if not args.force:
            for name, data in before.items():
                (build.OUT_DIR / name).write_bytes(data)
            raise SystemExit("Nothing was sent, and site/data is back as it was. Fix what's above and run it again; "
                             "--force publishes as it is, if that really is right.")
        print("Going on anyway (--force).")

    json_files, strays = data_files()
    if strays:
        print(f"Not part of the site, so not uploaded: {', '.join(strays)} (in site/data).")
    exports = backup_files()
    players = all_players()

    if args.dry_run:
        print(f"\nWould upload to {DATA_BUCKET}: {', '.join(p.name for p in json_files)}")
        print(f"Would back up to {EXPORT_BUCKET}: {len(exports)} files")
        print(f"Would upsert {len(players)} players")
        return

    supa.config()  # fail fast on missing keys, before any upload
    # the backup first: if anything below fails, the inputs are already safe
    back_up(exports, time.strftime("%Y-%m-%dT%H%M%SZ", time.gmtime()))

    for p in json_files:
        supa.upload(DATA_BUCKET, p.name, p.read_bytes(), "application/json")
    print(f"Uploaded {len(json_files)} data files to {DATA_BUCKET}, index.json last.")

    supa.request("POST", "/rest/v1/players", body=players,
                 headers={"Prefer": "resolution=merge-duplicates,return=minimal"})
    print(f"Upserted {len(players)} players.")

    print("\nDone. If build.py created or changed site/seasonN.html (a new season), "
          "commit and push those pages; the data itself is never committed.")


if __name__ == "__main__":
    main()
