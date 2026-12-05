# CLAUDE.md

Standing rules for Claude Code sessions on this repo: what must never
happen, what always has to, and where the rest is written down. It loads
into every session, so it holds rules only (cut down 2026-11-30).

| For | Read |
|---|---|
| How the site works, feature by feature | `README.md` |
| Step-by-step jobs, and how to check work | `RUNBOOKS.md` |
| What shipped, in order, and why | `CHANGELOG.md` |
| How each feature was set up, checked and fixed | `HISTORY.md` |

## Read first

- `README.md`, for the part of the site you're about to touch: list its
  headings and read the sections that apply, not all of it. The scoring
  model has quirks the CSVs don't show (a fixed point budget per voter per
  round, 16 in Seasons 1-2 and 19 in Season 3; a 0-point vote row is a
  comment, not a vote; self-voting is blocked).
- `RUNBOOKS.md`, **before starting any of these jobs.** Read the job's
  part in full first: each holds measured gotchas that cost a session to
  find.

  | When | Its part of RUNBOOKS.md |
  |---|---|
  | "Update the data", a new export, a newly finished round | Update the data |
  | The user gives a new round's prompt | New round prompts on Home |
  | A round on the Submit page has closed | A closed site round's playlists |
  | Checking a page in a browser, at phone width, or a layout claim | Checking pages in a browser |
  | Writing a test, proving one can fail, editing files from a script | Tests and break-checks |
  | A migration, a rehearsal, an Edge Function, a secret, a live test | Database and function changes |
  | After a push to `main` | After a deploy |
  | The daily security check failed, or a review by hand | The security check |

## The site is members-only: data never goes in this repo

pfml.fun is behind Google sign-in, and the league data (the CSVs in
`data/`, the JSON in `site/data/`) is served from a private Supabase bucket
that only linked members can read. The repo is public, so:

- `data/` and `site/data/` are git-ignored. Never force-add them, and
  never commit a CSV, a season/career JSON, `daily_doubles.json` or `.env`.
  The deploy fails if a JSON, CSV or `.env*` file shows up in `site/`, or a
  `data/` folder in the repo.
- No player's name, round title, league address or other league content
  goes in a tracked file, a commit message or a test. Names given in chat
  stay in chat.
- Publish data with `python scripts/publish.py` (builds, checks, then
  uploads). It refuses to send anything when the build warned or a season
  has less than the last build here had (README, Publish checks). A
  refusal is something to fix or to tell the user about: never pass
  `--force` without their go-ahead, the standing one for "update the
  data" included. Data changes need no commit; only a new
  `site/seasonN.html` does.
- The Supabase secret key lives only in the git-ignored `.env`. It bypasses
  every access rule. Don't print it, don't paste it anywhere, don't put it
  in `site/config.js` (that file holds the *publishable* key, which is
  public by design).
- Invite links (`python scripts/invites.py`) each link a Google account to
  a player permanently. Hand them to the user to send privately; don't
  send them anywhere yourself.
- Never read `site_submission_owners`, `site_votes`, `santa_pairs` or
  `santa_boxes` from a script. A finished site round reaches the stats only
  through `site_rounds_export()`, which `publish.py` calls: it is the one
  door, and it holds the "only after voting closes" rule.

README, Members only, has the setup and the access model.

## Before you push, check this

`git init` once ran in a parent folder, and a push carried two unrelated
personal projects into this public repo (2026-09-17; the repo was deleted
and recreated). Nothing stops it recurring, so every time:

- `git remote -v`: origin is `https://github.com/KernelForbin/pfml.git`.
- `git status`: the changed files are only inside this project.
- Run git from inside the `pfml` folder, never a level above it, and never
  run `git init` anywhere but a folder you mean to track.

## Nothing ships without the user's go-ahead

- **No merge, push to `main`, deploy or publish without it.** Work on a
  branch. Pushing `main` deploys the site. When waiting on a go-ahead, make
  it the bolded last line of the reply.
- **The standing exceptions** live inside "update the data" (2026-09-23,
  2026-11-02, 2026-12-05): its publish, and adding the new rounds' tracks
  to the league's playlists and to each player's own, need no separate
  ask. Nothing else is covered, and
  pushing the repo never is.
- **Three things ship separately,** and a change isn't live until its own
  has gone: pages (push to `main`), data (`publish.py`), and the four Edge
  Functions (`search-tracks`, `send-reminders`, `grade-guesses`, `santa`),
  which the user redeploys from the Supabase dashboard. Say which a change
  needs.
- **The database is the user's to change.** Claude can't run SQL on the
  live database: a change to a table it already has needs a migration in
  `supabase/migrations/`, which the user runs in the SQL Editor, after it
  and its rehearsal have passed on the local Postgres.
- **`schema.sql` is the definition; a migration is history.** Each function
  is written once in `schema.sql`: change it where it stands, never add a
  second copy. A migration that has run is never edited, and no test reads
  one.
- **Order:** code that depends on a migration or an Edge Function is
  pushed only after the user confirms it has run or is deployed. The daily
  security check probes every function in `schema.sql` and every Edge
  Function as a stranger, and fails on a missing one.
- **Building a closed round's playlists** writes to the user's own Spotify
  and YouTube accounts and to the database: their go-ahead each time, and
  again before `--accept` or a match set by hand.

## Never modify without explicit instruction

- `data/` (the real exports) and `site/data/` (built output), and `.env`.
- `data/season3/daily_doubles.json`, except through the Daily Double
  review (RUNBOOKS.md).
- Generated files: change the source and run its script. `site/seasonN.html`
  (`season.template.html`, `scripts/build.py`); `site/emoji-data.js`
  (`scripts/update_emoji_data.py`); `site/icon-*.png` and every page's
  `<link rel="icon">` (`scripts/make_icons.py`, then `build.py`).
- `supabase/schema.sql`, which is applied to the live database by hand
  (above).
- The build numbers on the features page: every deploy writes them into
  its own copy. The repo's copy keeps its dashes.

## Facts that have been got wrong before

- **A Music League export holds finished rounds only.** A round in
  submission or voting isn't in it at all (measured 2026-09-21; README,
  The "live" season). Never infer a round's phase from the export, and
  expect a new round only once it's over.
- **Check claims about the data against the CSVs or the built JSON.**
  Season 3's "1 round posted" was 0 rounds in the export, and competitor
  ids were checked for stability across seasons before the All-Time page
  was built on them.
- **When behaviour depends on an outside system** (Spotify, Supabase,
  GitHub Pages, a phone's browser), check the real thing and write down
  what was measured and when.

## Keep the features page true

`site/features.html` (pfml.fun/features) is a plain-language tour of what
members can see and do. **Any change that adds, removes or visibly alters
a feature updates that page in the same change.** Every sentence on it has
to be true of the code as it ships.

- **Scope:** only features that are current, working and noticeable to an
  ordinary member. No fixes, refactors, performance work, data pipeline,
  backend, or anything not shipped. The test: would a regular member
  notice if it disappeared?
- **For commissioners** (`?mode=commish`) is the one exception to "no
  admin-only powers" (the user's call, 2026-11-25): what commissioners and
  the admin can do on the Commissioner page. A change to one of those
  updates that tab too. Scripts and the data pipeline stay off.
- **New in the last 30 days:** a major feature members will notice gets a
  line at the top, newest first, with `data-shipped` set to its CHANGELOG
  heading's date, and `FEATURES_UPDATED` in `account.js` moves to the
  newest line's date. A commissioner feature's line starts **For
  commissioners:**. Lines drop off on their own; don't prune them, and
  leave out fixes and small tweaks.
- **How it's built** is the other exception (the user's call, 2026-10-25):
  the model it's built with, and stats every deploy counts. Never type the
  numbers in. Prompts and SQL queries stay off (not countable; the user
  said no).
- **Standalone on purpose:** public, no sign-in, no `style.css`, no
  `app.js`, no data. Its colour tokens are copied from `style.css`, so a
  palette change updates both.

## Rules each feature carries

What each feature is and how it works is in the README under its own
name. These are the lines not to cross.

**Voting on the site** (README, Voting on the site)

- Only a round in a season set up on the site votes here. Never Round 7,
  Season 3 or any round already open: the database refuses, and must keep
  refusing.
- A draft (`site_ballot_drafts`) never reaches `site_votes` or anything
  that counts votes. Only Submit, with every point given, counts.
- The voters' lounge is anonymous for good: no lounge function ever gives
  out who wrote a message, the admin included, and it never opens below 3
  voters.
- A Spectator votes and comments but never sends a track. A round outside
  a site season has no roles. `PODIUM_POINTS` in `build.py` and
  `account.js` must match.
- Members read round names and prompts only through `site_rounds_list()`
  (a hidden prompt depends on it), so a new `site_rounds` column needs its
  select grant.
- `grade-guesses` scores guesses with Claude. Its `ANTHROPIC_API_KEY` is an
  Edge Function secret the user sets: never printed, never in the repo or
  a message.
- The demo (pfml.fun/round?demo=1, `site/round-demo.js`) is where to try
  changes. Never put track data in the file, and never let it send a real
  ballot or draft: its practice ballot goes to `site_demo_ballots` only.

**Reminders** (README, Reminders)

- Reminder email is built and off by the user's choice. One secret,
  `REMINDERS_FROM`, would start emailing every member at the next
  five-minute run: **never add it.** Switching it on needs the user's
  go-ahead, an on-switch for members and the privacy page, in one change.
- `REMINDERS_SECRET` and `VAPID_PRIVATE_JWK` go from OpenSSL straight to
  the clipboard for the user to paste into Supabase. Never printed, never
  in a file in the repo or a message. Only the VAPID public key goes in
  `config.js`.
- The privacy and features pages cover whatever notifications are on.

**Commissioners** (README, Commissioners, and the sections after it)

- The admin makes members commissioners on the Commissioner page. Never
  write a player's name into the repo to do it.
- Deleting a round: the admin only, and only a round nobody really played.
  Keep the "one player at most" rule. Anything else, the user deletes by
  hand in SQL after seeing what goes.
- A round setting is the round's own when it differs from its season's, and
  nothing else records that: any new season setting goes into the
  comparison in `update_site_season` and into `RULE_KEYS` in `seasons.js`.
- A repeat block checks this round only, not the league's history. There
  is no Daily Double on the site.
- Commissioner actions ask in the page (`PFMLAsk`), never
  `window.confirm`. Pause and sit-out only ever reach seasons set up on
  the site.
- The user's Spotify and YouTube tokens stay in `.env`, never in Supabase.

**The live room** (README, The live room)

- **Lames never skip.** Only the DJ playing, the admin or a commissioner
  can.
- The database is the room and keeps its clock. It must keep working
  without Realtime (asking every 4 seconds is the fallback).
- `room_peek()`, which Home uses, is read only: a Home visit never counts
  as being in the room or moves it along. `room_here()` is the room page's
  alone.
- Sound starts only from a tap, and a phone needs the player to exist
  before that tap.
- Don't use the name or look of turntable.fm in the site.

**Secret Santa** (README, Secret Santa)

- **Nobody sees who has whom,** the commissioners and the admin included.
  Never print a pair, and never add a function that hands a box or a
  giftee to a signed-in caller other than the giver's own.
- Never a name in an email or a push: Resend and the push services keep
  what they carry.
- `SANTA_KEY` goes from OpenSSL straight to the clipboard, never printed
  or saved. Its email uses `RESEND_API_KEY` and `EMAIL_FROM`, never
  `REMINDERS_FROM`.
- An inbox note carries its draw (`member_messages.draw_id`). Anything new
  that writes one sets it, and nothing finds a note by its label or
  wording.
- The function's core is plain JavaScript between marked lines so it runs
  in a browser: check it there after any change (no Deno here).

**The privacy page's security card** describes the checks, not what a
review found (the user's call, 2026-11-15). Every claim on it stays true,
so it changes only when the checks do.

**Dark mode** (README, Dark mode)

- Light by default whatever the device says. A new page needs the
  `<head>` line that restores the choice before painting.
- Colours go through tokens, never a literal light colour:
  `--magenta-text` for purple text (`--magenta` is a fill behind white
  text), `--card` not `#fff`, `--inverse` and `--on-inverse` for a surface
  that stays dark, `--on-metal` on gold, silver or bronze.
- Check a visual change in the dark scheme too, measuring contrast.

**Links** are clean addresses (`/career`, `/round?s=...`), never `.html`.
Serve local copies with `python scripts/serve.py`, or every link 404s.

## Working agreement

Anything reported as "done and verified" has to be both.

- **Tests:** `python -m unittest discover -s tests -v` (stdlib only,
  offline, about 15 seconds; the deploy runs it and a failure blocks it).
  `python -m unittest tests.test_x` doesn't work here; use `discover`.
- **Before changing anything:** run the full suite and note the result.
  Report a failure that was already there; don't work around it. Read the
  code and the docs that describe it, and follow their conventions.
- **Establish the cause with evidence.** Reproduce a bug, or capture the
  real response, before fixing it.
- **Every behaviour change ships with a test that fails without it,** and
  a bug fix gets a regression test. Test behaviour, not wording. Tests
  never touch real data (`tests/support.py` builds made-up seasons). Prove
  each new test can fail, in a scratch clone with a passing baseline,
  never in the working tree (RUNBOOKS.md, Tests and break-checks).
- **Live tests** skip unless asked for (`PFML_LIVE=1`). Run every
  `test_live_*` whose functions you touched, and its rehearsal on the
  local Postgres: one sat stale for a whole stage when this was skipped.
- **The suite reads the browser JavaScript, the SQL and the Edge Functions
  as text; it runs none of them.** The SQL runs in `scripts/sql_checks.py`
  (README, SQL checks): run it on the local Postgres after any change to
  `schema.sql` or a rehearsal. Check pages in a real browser at phone
  (375px) and desktop widths, light and dark, and measure what's on
  screen, not what the code set (RUNBOOKS.md, Checking pages in a
  browser).
- **Before calling it done:** rerun the full suite. After a deploy, compare
  the live files with the commit (RUNBOOKS.md, After a deploy).
- **Code:** match the surrounding code. Comments say why. Keep changes to
  what was asked and flag anything else. Remove code a change makes dead.
  Anything that writes, pushes or deletes gets the plainest control flow.
- **Safety:** secrets never appear in code, commits, logs or messages;
  look at the diff before committing. Treat external input as untrusted.
  Before anything hard to undo (a force-push, deleting branches or files,
  rewriting history), show what would be lost and the evidence it's safe,
  and keep a backup bundle outside the repo. Stop background servers and
  delete scratch copies, stubs and copied data when done.
- **Docs:** fix any doc a change makes wrong, in the same change. The
  README says how a thing works now; a measurement or gotcha that will
  matter again goes there or in RUNBOOKS.md; how a change was checked goes
  in its CHANGELOG entry. Keep this file to rules.
- **Commits:** messages say why, and how it was verified.
- **Reporting back:** decisions needed come first. Then what changed, how
  it was verified, and anything assumed, skipped or unverified. State
  failures plainly, and correct earlier mistakes plainly.

## Working style for this project

- Lead with the answer or the change, then explain. Skip preamble.
- If something in the data or a request doesn't add up, say so plainly
  before proceeding rather than quietly working around it.
- No filler, no "let me know if you have any other questions" closers.

## Deploy

GitHub Pages through Actions (`.github/workflows/deploy.yml`), page files
only. README, Deploy, has the measurements behind these:

- The suite runs first, and a failing test stops the deploy.
- Actions are pinned to commit SHAs with the release tag in a comment.
  Change both, after reading the release notes.
- Every page's own scripts and stylesheet get `?v=<commit>` at deploy, so
  a new one needs nothing extra as long as it's linked by a plain local
  name like `src="x.js"`.
- A job still queued after about 15 minutes is cancelled by GitHub
  whatever `timeout-minutes` says. Don't raise the numbers: re-run once
  Actions is healthy (`gh run rerun <id> --failed`).
- The custom domain is set in the repo's Settings, Pages, not by
  `site/CNAME`.
