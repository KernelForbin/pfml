# RUNBOOKS.md

Step-by-step jobs for Claude Code sessions on this repo, and how to check
work. Moved out of CLAUDE.md on 2026-11-30 so that file holds rules only;
CLAUDE.md says when to read each part. Read a part in full before starting
its job: the steps were measured against the real thing, and the gotchas
each cost a session to find.

## Update the data

Fetching the Music League export yourself. The user may ask for this from
a phone (Remote Control), with nobody at the keyboard, so it has to run
without a click anywhere. Measured 2026-09-23 against the real league:

1. Claude in Chrome drives the user's own Chrome, which is signed in to
   Music League; the built-in browser pane is not, and Claude must never
   sign in for them. If no Chrome is connected, stop and say so.
   Two Chromes are usually connected here and only one is signed in, so a
   "Login with Spotify" page means the wrong one is selected, not that the
   session expired: `list_connected_browsers`, then `select_browser` on
   the other, before telling the user anything is wrong (it happened
   2026-09-23).
2. The league is `https://app.musicleague.com/l/<league id>/`. The
   address is league data, so it isn't written here (the repo is
   public): read it from `submitLink` in the local-only
   `site/data/round_material.json`. Clicking ⋯ → Export Data did
   nothing measurable; navigating the tab straight to `<league>/-/data`
   starts the download.
3. Chrome may hold the file as an unnamed `.tmp` in the user's Downloads,
   waiting for a Keep/Save click that lives in Chrome's own UI, not the
   page, so it can't be clicked from here. That doesn't matter: the file
   is already complete on disk. Take the newest file in Downloads written
   after the navigation, wait for its size to settle, and check it opens
   as a zip holding competitors.csv, rounds.csv, submissions.csv and
   votes.csv before using it.
   Delete that download at the end of every run, whether or not it held
   anything new: the user asked for it (2026-09-23), since these pile up
   as unnamed `.tmp` files they never see. Delete only the one file this
   run downloaded and checked, after the copy into `data/` (or after
   finding it identical), and never anything else in Downloads.
4. Compare with `data/seasonN/` before copying. A fresh export whose four
   CSVs are byte-identical means no new finished round (the export leaves
   out a round until it's over), so copy nothing and say so.
5. When it does differ: copy the four CSVs in, then for each new round do
   the Daily Double review, the translation check and the prompt writer
   (the next three parts), then run `python scripts/publish.py`, and
   report what changed. The user gave a standing go-ahead (2026-09-23) for
   the publish inside this flow, so it needs no separate ask; it uploads
   data only. Pushing the repo still does. If the publish refuses
   (README, Publish checks), fix what it names or tell the user: the
   standing go-ahead doesn't cover `--force`.
   Then `python scripts/league_playlists.py`, which adds the new rounds'
   tracks to the four playlists Home links (every track, and the top 3),
   on the league's PFML Spotify account. The user asked for it as part of this flow
   (2026-11-02), so it needs no separate ask; it only ever adds.
   Then `python scripts/player_playlists.py`, which adds each new track
   to its sender's own playlist, and makes one for anyone sending their
   first track. Also part of this flow by the user's ask (2026-12-05),
   so no separate ask; it only ever adds. README, Each player's playlist.
   A playlist it makes comes out private on PFML, and it says so: the
   user makes it public in the Spotify app (its ... menu, Make public).
   Check its page opens signed out before the publish that links it, or
   that player's profile links a playlist members can't open.
   When either added anything, run `publish.py` once more, so Home's
   track counts and any new profile link catch up. Report what each
   added. README, The league's playlists.
6. Close the tab afterwards and delete any scratch copy.

A finished round voted on the site needs no export: `publish.py` fetches
it through `site_rounds_export()` into `data/<season>/site_rounds.json`,
so this flow picks site rounds up too (README, Site rounds in the stats).

### Daily Double review (Season 3)

Season 3 has a Daily Double rule: once per season, a submitter can ask in
their own submission note to have that track's points doubled toward their
total. Whenever there's a new Season 3 export, before building:

1. Read the submitter notes (`submissions.csv` "Comment") for the new
   round(s). Judge intent: a request, not a mention of the prop or a joke.
   When a note is genuinely ambiguous, ask the user rather than guess.
2. Record the outcome in `data/season3/daily_doubles.json`: add the round
   to `reviewedRounds` even when nothing was found, and add any request to
   `requests` as `accepted`, or as `rejected` with a reason (a second
   request from the same person is rejected). This file is local-only
   (git-ignored); `publish.py` backs it up with the exports.
3. Run `python scripts/publish.py` to build and publish.
4. Tell the user what you found, including "no requests this round".

The build applies only what the file says. It warns about unreviewed rounds
and refuses to build on malformed entries. README, Daily Double.

### Translations

The user asked (2026-10-11) for every comment or note not in English to
show its English underneath. The build can't translate (offline, no API
key), so each new round gets a translation check, alongside the Daily
Double review:

1. Read the new round's vote comments (`votes.csv` "Comment") and
   submitter notes (`submissions.csv` "Comment"), all of them. Translate
   any written wholly or mainly in another language, mock languages
   included (label those honestly, e.g. "mock Norwegian"). Names, song
   titles and a stray foreign word in an English comment don't count.
   Theme rounds are where they turn up: Round 4 (Nordic) had 22 at once.
   A round voted on the site has its notes in
   `data/<season>/site_rounds.json` instead ("note" on each submission,
   "comment" on each vote). The build turns them into the same rows, so
   the keys are the same, with `build.site_uri(platform, track)` as the
   uri.
2. Add each to `data/translations.json` (local-only, git-ignored, backed
   up by `publish.py`): comments under `comments`, keyed by
   `build.comment_id(round id, spotify uri, voter id)`; notes under
   `notes`, keyed `"<round id>|<spotify uri>"`. Each entry is `from`
   (the language), `original` (the exact text, as `build.read_csv` gives
   it, stripped) and `text` (the English). Match by exact text in a
   script, never by retyping ids. The build skips an entry whose
   `original` no longer matches and names any id that matches nothing.
3. Tell the user what was translated, showing the original and the English.

README, Translations.

### Prompt writers

Every round carries `promptBy` (asked 2026-11-14), from the hand-kept,
local-only `data/seasonN/prompters.json`. For each new round, add an entry:
the "(from …)" in its name decoded with the file's `_nicknames`, checked
against the rotation (a round's winner writes the prompt two rounds on);
`commissioner: true` for the commissioner's own; a certainty. Every writer
has to be one of that season's players. Match the round by its exact name
in a script, never by retyping ids. When a name and the rotation disagree,
or nothing names anyone, ask the user rather than guess. Tell them who you
recorded. README, Prompt writers.

## New round prompts on Home

Home shows the round just finished (24 hours), the current round and the
next (README, Rounds on Home), and moves them along on its own when an
export brings a new round. The prompts come from the hand-kept,
local-only `site/data/round_material.json`: when the user gives a new
round's prompt, add it to `rounds` (exact title and text, as given), then
publish, which outside "update the data" needs their go-ahead. If they
name its writer too, keep that for `prompters.json` once the round is in
an export.

When a round goes to voting and the user gives its playlist link, the
current round's tile can show it (README, Rounds on Home, `voting`): the
link without its `?si=` part, and the tracks in the playlist's order with
who each is a gift for, read from the round's page on Music League in
Claude in Chrome (its visible notes, as every voter sees them). Write
`title`, `artist` and `giftFor` only, never who sent a track, and never
look at the Secret Santa tables for it. A note that doesn't plainly name
one giftee: ask the user rather than guess. Then publish, with their
go-ahead.

## A closed site round's playlists

When a round on the Submit page has closed: `python scripts/round_playlists.py
--dry-run` first, and show the user the report: every track, what matched
where, and any match it was unsure of (with its link). Ask before using
`--accept` or setting a match by hand in `data/playlist_overrides.json`
(local, git-ignored). Then run it for real, which builds both playlists
on the league's PFML Spotify account and the user's YouTube. That writes
to those accounts and to the database, so it needs their go-ahead each
time. The Spotify one comes out private on PFML (README, Each player's
playlist): the user makes it public in the Spotify app before members
can open it, and checking its page opens signed out is the proof. Never
read `site_submission_owners`; the script doesn't, and a test holds it.
README, Submissions on the site.

Listening to a closed round (its playlists, list and player) is on the
round's own page, `round?site=<id>`, not on the Submit page (README,
Listening on the round page). On an iPhone the page can't play track to
track and Spotify only previews (measured 2026-10-26), so a phone plays
the YouTube copies in one ready-made player.

## Checking pages in a browser

The suite doesn't run any of the browser JavaScript in `site/`: it reads
it as text, and nothing parses it (there's no Node here). So anything
members see is exercised in a real browser at phone (375px) and desktop
widths, in light and dark.

### Without signing in: a stubbed copy

The pages need a signed-in member to show anything, and they read data
from Supabase, not from local files. To check page code without signing
in, serve a scratch copy of `site/` with `auth.js` swapped for a stub that
defines `window.PFML` (`ready`, `loadJSON` reading local `data/`, and an
in-memory `api`). To test `auth.js` itself, load it with a fake
`window.supabase.createClient`. Keep stubs and copied data out of the
repo, and delete them after.

- A page stub must remove the `gated` class from `<body>`, or the page
  stays blank.
- The suite reads JavaScript as text, so it can't see a script that throws
  as it loads. After any change to a page script, load every page that
  uses it and read the console: a `var` used above its own declaration
  passed 1,195 tests on 2026-11-30 and would have broken four scripts.
- It must set `PFML.member` (`{ competitorId, name, role }`) before
  `ready` resolves, and the page must still load the real `account.js`
  after it: `app.js` and `rounds.js` use `PFML.member`, `PFML.avatar`,
  `PFML.reactionGlyph` and `PFML.when` without checking for them, because
  on the real site `auth.js` and `account.js` always load first (a test
  pins that order).
- For the header and profiles the stub's `api` also needs `people`,
  `inbox`, `inboxSeenAt`, `markInboxSeen` and `reactionsOn`, and the
  scratch copy needs `profiles.json` and `lookup.json`: generate them
  there with `build.build_profiles` / `build.build_lookup` from the season
  JSON, rather than running `build.py`, which would rewrite `site/data/`.
- Home and the Submit page also call `siteRounds`; the Submit page needs
  the rest of the site-round calls in `auth.js` too.
- A stub has to follow the database's rules, or it proves nothing: closed
  rounds refuse writes, nobody reads tracks before the close, one track
  per member; for the live room, turns, who may skip, and 90 seconds of
  silence, with real players.
- The browser caches `app.js` and friends between edits, so a fix can look
  like it did nothing: refetch with `fetch(url, {cache: "reload"})`, or
  check `performance` entries, before trusting a before/after comparison.
- Every link is a clean address (`/career`, `/round?s=...`), which
  Python's plain `http.server` doesn't resolve: serve with
  `python scripts/serve.py` (or its `CleanUrlHandler` for a scratch
  folder), or every link 404s.

### At phone width

Chrome's scroll anchoring quietly hides layout shifts that Safari (no
scroll anchoring) shows. Measure with
`document.documentElement.style.overflowAnchor = "none"` too. The page has
`scroll-behavior: smooth`, so a corrective `scrollBy`/`scrollTo` needs
`behavior: "instant"`, or it slides instead of holding still. On touch
screens `:hover` sticks to whatever a finger touched, so hover styling on
tappable lists belongs inside `@media (hover: hover)`. Resize the viewport
*after* the tab has a page loaded; resizing a blank tab silently fails.
If the app window is minimized, the page reports `innerWidth` 0 and
screenshots time out; load the page in an `<iframe>` of fixed width (375
or 1280px) and measure inside that instead.

### Measure what's on screen, not what the code set

Measure layout claims (for example `scrollWidth` against `innerWidth`)
rather than eyeballing a screenshot. Setting the `hidden` attribute does
nothing to an element whose CSS gives it a `display` value; the author
rule wins. The emoji search shipped like that, and the check counted
`el.hidden` rather than `getComputedStyle(el).display` or a non-zero
`getBoundingClientRect()`, so it passed. (`style.css` has had one rule
since 2026-11-30 that makes `hidden` win everywhere it's linked; the
features page and the Round 9 prompt page carry their own styles, and the
habit of measuring stands.) Likewise, time rendering with a
forced layout (`getBoundingClientRect()` after the change), not just the
script: 9ms of script was about a second of layout.

In dark mode, check with the browser's dark scheme (`resize_window` takes
`colorScheme`) and measure contrast rather than eyeballing it;
`tests/test_dark_mode.py` recomputes each token pair's contrast from the
CSS and refuses a hard-coded light background.

### What the browser pane can't do

It can't run service workers or show notifications. Check the
notifications panel there with the browser's push objects faked in the
page, and the real thing on a phone. Click with real clicks, not
`.click()` from a script: a real click lets promises settle between
listeners, which is how the bell's closing bug (README, Reminders) showed,
and a scripted `.click()` runs every listener first.

## Tests and break-checks

- Where a fake can't prove it, add a separate, labelled live test that
  skips unless asked for (see `test_live_spotify.py`).
- **Prove each new test can fail:** break the code it protects in a
  scratch clone, never the working tree, and confirm the test fails. When
  doing this in a loop, set `PYTHONDONTWRITEBYTECODE=1` and clear
  `__pycache__` between breaks. Gotcha, it happened: two breaks that left
  `build.py` the same size, written in the same second, made Python reuse
  the previous break's cached bytecode, and a test that works looked like
  it let a break through.
- **Break-checks need a passing baseline:** run the suite in the scratch
  copy before breaking anything. If a test already fails there, every
  break looks "caught". That happened once, when the CSS test helper
  tripped on a comment, and the results were only trusted after a rerun.
- **Editing files from a script:** backslashes and quotes get mangled when
  file content passes through a shell heredoc into a Python string. It
  happened four times in one session: CSS `\25BE` became a control
  character, a regex `\b` became a backspace, a `\(` warned, and escaped
  quotes split a call's arguments. Use the Edit tool, or a script file
  with raw strings, for anything containing backslashes or quotes. The
  suite's control-character test catches the CSS case.

## Database and function changes

**A migration.** `supabase/schema.sql` is applied to the live database by
hand. A change to a table the live project already has needs a migration
in `supabase/migrations/` as well, which the user runs in the SQL Editor:
Claude can't run SQL on the live database. (The secret key in `.env`
reaches it only through the scripts and the live tests, over the API.)

1. Make the change in `schema.sql`, where the thing stands: each function
   is written there once, with the body it has now. Write the migration
   that brings the live database to the same place, and the rehearsal in
   `supabase/checks/` (it plays the feature as real roles and always ends
   in an error, which rolls everything back). Never edit a migration that
   has run.
2. Run `scripts/sql_checks.py` on the local Postgres (a throwaway
   `pgserver` outside the repo; the helper beside it sets `PFML_PG` and
   `PSQL`). It loads the schema as a new project would, checks every
   function body and runs every rehearsal. Run the migration there too, on
   a database made from the schema as it was. Break the SQL on purpose and
   confirm the rehearsal catches each break.
3. Hand the migration to the user to run, then the rehearsal. Code that
   depends on it waits to ship until they confirm it's run.
4. Rerun the feature's live test afterwards.

- From 2026-10-30 Supabase gives a new table no API grants by default, so
  a migration that creates a table must `grant` what the site needs
  explicitly, and nothing for tables only reached through security definer
  functions (README, Members only).
- The original 6 reactions are stored by name, not as emoji, on purpose
  (README, Reactions). Note it before reading or writing the reaction
  column.
- Supabase's `auth.users.email` is `varchar(255)`: cast it where a
  function promises `text`.

**An Edge Function** (`supabase/functions/`: `search-tracks`,
`send-reminders`, `grade-guesses`, `santa`). The user redeploys it from
the Supabase dashboard (README, Searching), so a change to it ships only
then. Say so. Code that adds a function is pushed only after it's
deployed: the daily security check probes them all as a stranger.

**A secret** is generated with OpenSSL and put straight on the clipboard
for the user to paste into Supabase. Never printed, never written to a
file in the repo, never in a message.

**Live tests.** Each needs `PFML_LIVE=1`, as in
`PFML_LIVE=1 python -m unittest discover -s tests -p test_live_santa.py -v`.
All are read-only. Run every one whose functions you touched; this table
is a guide, and the rule is the rule.

| Live test | Run it when this changes | Its full flow, in `supabase/checks/` |
|---|---|---|
| `test_live_spotify.py` | the album-art or playlist-stats lookup in `publish.py` (the playlist one reads undocumented Spotify pages, so also when tiles lose their numbers) | |
| `test_live_emoji_data.py` | `scripts/update_emoji_data.py` or its pinned version (it also checks the committed `site/emoji-data.js` is what that version builds) | |
| `test_live_playlists.py` | `scripts/round_playlists.py`'s lookups or matching (Spotify and YouTube parts need their keys in `.env` and skip without them) | |
| `test_live_league_playlists.py` | how `scripts/league_playlists.py` reads Spotify | |
| `test_live_cdn.py` | the supabase-js version or its integrity hash (a wrong hash blanks every page) | |
| `test_live_security_check.py` | `scripts/security_check.py` (needs `GH_TOKEN=$(gh auth token)` too, for GitHub's rate limit) | |
| `test_live_round_repeats.py` | `fp_kind()` or the round-check functions | |
| `test_live_reminders.py` | the reminder functions or `send-reminders` | `2026-10-25_reminders_rehearsal.sql` |
| `test_live_voting.py` | the voting functions | `2026-10-25_site_voting_rehearsal.sql` |
| `test_live_ballot_drafts.py` | the draft functions | `2026-10-27_ballot_drafts_rehearsal.sql` |
| `test_live_demo_ballots.py` | the demo's practice-ballot functions | `2026-10-27_demo_ballots_rehearsal.sql` |
| `test_live_voters_lounge.py` | the lounge functions | `2026-10-28_voters_lounge_rehearsal.sql` |
| `test_live_add_person.py` | `add_player` (writes nothing) | `2026-10-29_add_person_rehearsal.sql` |
| `test_live_hidden_prompts.py` | the hidden-prompt functions or `grade-guesses` (never calls Claude) | `2026-10-29_hidden_prompts_rehearsal.sql` |
| `test_live_season_roles.py` | the DJ and Spectator functions | `2026-10-29_season_roles_rehearsal.sql` |
| `test_live_commissioner_tools.py` | the commissioner tools' functions | `2026-11-25_commissioner_tools_rehearsal.sql` |
| `test_live_room.py` | the live room's functions | `2026-11-25_live_room_rehearsal.sql` |
| `test_live_santa.py` | the Secret Santa functions or the `santa` Edge Function | `2026-11-28_secret_santa_rehearsal.sql` |
| `test_live_commissioner.py`, `test_live_seasons.py`, `test_live_extras.py`, `test_live_note_toggle.py`, `test_live_delete_round.py` | the functions each is named for | the rehearsal of the same name |

Found 2026-11-30: six rehearsals can't pass on today's schema; they are
listed with why in `STALE` in `scripts/sql_checks.py`. Among them,
`2026-10-25_site_voting_rehearsal.sql` (and with it `test_live_voting.py`)
still expects the rules from before downvotes and Spectators, so repair
it before trusting either.

## After a deploy

- `gh run list` can return the previous run for a moment after a push, so
  match the run to the commit's sha before watching it.
- Fetch the live files and compare them with the commit. The live pages
  have `?v=<first 12 of the sha>` on their own scripts and stylesheet, so
  strip that before comparing an `.html`, and check the stamp is this
  commit's. The privacy page's "Daily check" line is written by the
  deploy too.
- Browsers keep every file for 10 minutes, which is why the pages are
  stamped. README, Deploy, has this and the 15-minute limit on a queued
  job.

## The security check

`.github/workflows/security-check.yml` runs `scripts/security_check.py`
every morning; a clean run redeploys, and the privacy page shows when it
last passed (README, Security check). When it fails, read the run's
summary. A new Supabase advisory needs a judgment on whether it touches
PFML, then a line in `scripts/security_reviewed.txt` (id, date, why).
Supabase publishes some advisories only on its own repos, not in GitHub's
global database, and a 30-day review once missed a critical Storage one
that way (2026-10-24), so read those repos too when rechecking by hand. A
full review by hand also updates the card's "Full review" date. The card's
wording describes the checks, not what a review found (the user's call,
2026-11-15), so it changes only when the checks do; findings go in the
README. Every claim on it has to stay true.

Two parts of a full review that the daily check can't do (both 2026-12-22):

- **As a signed-in non-member.** Any Google account can sign in, so most
  functions rest on the `is_member()` inside them. On the local Postgres,
  load `schema.sql`, put a row in every table (an empty answer from an empty
  table proves nothing), then call every function and read every table as an
  account with no player, comparing the tables before and after. Run it as a
  member too: if that gets nothing, the test is broken.
- **With a script in every piece of text.** Serve a scratch copy with the
  real `auth.js` and a fake `createClient` that adds
  `<img src=x onerror=...>` to the text it returns, load every page in
  frames, open what opens, and count what ran. Then break `esc()` in the
  copy and check that it's caught.
