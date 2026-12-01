# PFML

Season tracker for our Music League games, built from Music League's own
CSV exports. Members only, at https://pfml.fun: you sign in with Google, and
your Google account is linked to your Music League player.

## How it works

Raw CSV exports go in `data/seasonN/` on your machine. `scripts/build.py`
turns them into JSON plus a static HTML page per season, and
`scripts/publish.py` uploads the JSON to a private Supabase storage bucket.
The pages themselves are static files on GitHub Pages, but they hold no
league data: after sign-in they download it from that bucket, which only
linked members can read. The stats pages never call Spotify's API: every
Spotify link on them is a plain `open.spotify.com` URL built from IDs
already present in the export. (Track search, and the scripts that build
playlists on the user's own account, do call it: Searching, and The
league's playlists, below.)

**None of the league data is in this repo.** `data/` and `site/data/` are
git-ignored, and the deploy refuses to run if a JSON, CSV or `.env*` file
turns up in `site/`, or a `data/` folder in the repo. The repo's history
was rewritten on 2026-09-21 to take out the CSVs and JSON older commits
carried, though GitHub still serves the old commits by id until the repo is
recreated; see Members only below.

```
data/season1/            raw Music League export (4 CSVs)       LOCAL ONLY
data/season2/                                                    (git-ignored)
data/season3/            ...plus daily_doubles.json
data/seasonN/prompters.json    who wrote each round's prompt; hand-kept
data/seasonN/site_rounds.json  rounds voted on the site, fetched by publish.py
data/playlist_overrides.json   matches set by hand for round_playlists.py
data/track_art.json      album art URLs, cached by publish.py, read by build.py
data/comment_sentiment.json   optional, written by enrich_comments.py, read
                              by build.py if present. Not required to build.
data/translations.json   English for comments and notes in another language;
                         hand-kept, read by build.py if present
scripts/build.py         CSV -> JSON + season1.html, season2.html, ...
scripts/publish.py       build, check, then upload the JSON to Supabase
                         (private); README, Publish checks
scripts/invites.py       one-time invite links that link a Google account
                         to a player
scripts/supa.py          shared helper; reads the secret key from .env
scripts/serve.py         local preview that resolves /career to career.html,
                         like GitHub Pages
scripts/update_emoji_data.py  regenerates site/emoji-data.js from Unicode's
                              emoji list; run by hand, rarely
scripts/enrich_comments.py    run by hand, calls the Claude API. Never run
                              by build.py or by the Action.
scripts/security_check.py     the daily security check (security-check.yml);
                              scripts/security_reviewed.txt lists the Supabase
                              advisories already judged
scripts/stamp_check_time.py   at deploy, puts the last clean check's time on
                              the privacy page
scripts/stamp_build_stats.py  at deploy, puts the build stats at the bottom
                              of the features page
scripts/stamp_assets.py       at deploy, adds ?v=<commit> to each page's own
                              scripts and stylesheet
scripts/round_playlists.py    builds a closed site round's Spotify and YouTube
                              playlists; by hand, with the user's go-ahead
scripts/league_playlists.py   adds finished rounds' tracks to the league's
                              four Spotify playlists
scripts/connect_accounts.py   signs those two scripts in to the user's Spotify
                              and YouTube accounts; the tokens go in .env
scripts/make_icons.py         draws the site's icons
supabase/schema.sql      tables, access rules and buckets; run once
supabase/migrations/     one-off changes to the live project, run by hand in
                         the SQL Editor (schema.sql already includes them)
supabase/checks/         scripts the user runs in the SQL Editor to rehearse
                         a change for real; they roll themselves back
supabase/setup/          one-off setup the user runs in the SQL Editor (the
                         reminders timer); secrets are filled in at the time,
                         never stored here
supabase/functions/      Edge Functions, deployed by hand from the dashboard:
                         grade-guesses, santa, search-tracks,
                         send-reminders
tests/                   offline test suite (stdlib unittest, made-up data)
site/                    everything GitHub Pages serves
  index.html             home page: round prompt, current season, vault, past seasons, playlists
  career.html            cross-season standings, static, not templated
  season.template.html   template build.py fills in per season
  round.html             one round, full width: every track, vote and comment
  profile.html           one player's profile (?p=<competitor id>; yours without it)
  submit.html            submit a track to a round on the site (submit.js)
  repeats.html           the repeat checker (repeats.js, sentiment.js)
  commissioner.html      the Commissioner page (commissioner.js, seasons.js,
                         now.js, santa-admin.js)
  tt.html                the live room (tt.js)
  round-9-prompt.html    Round 9's prompt, set as book pages
  features.html          "What this site can do", public and standalone;
                         kept current with every visible change (CLAUDE.md).
                         Opens with "New in the last 30 days": each item dated
                         by its CHANGELOG entry, and an inline script hides
                         items older than 30 days, then the box itself.
                         What's new at the top of the initials menu links
                         here and says New, with a dot on the initials,
                         until this browser has opened the page since the
                         newest line (FEATURES_UPDATED in account.js; the page
                         stores pfml.featuresSeen in localStorage). Ends
                         with "How it's built", numbers counted at every
                         deploy (Build stats, below)
  privacy.html           public Privacy and Security page
  rounds.js              the round cards on season pages and the round page,
                         with member votes, reactions and replies
  voting.js              voting on the site: the ballot inside the round
                         page's track list, and the results under it
                         (README, Voting on the site)
  lounge.js              the voters' lounge on the round page: anonymous
                         chat for those who have voted (README, Voters'
                         lounge)
  guess.js               a Spectator's guess at a hidden prompt, on the
                         round page
  player.js, listen.js   listening to a closed round on its own page
  round-demo.js          the practice round at round?demo=1
  manifest.webmanifest   the installed app's name and icons (icon-*.png,
                         drawn by scripts/make_icons.py)
  sw.js                  the service worker: shows notifications, nothing
                         else (no caching); README, Reminders
  emoji-data.js          generated by scripts/update_emoji_data.py, committed;
                         the reaction picker's searchable emoji (round.html only)
  auth.js                the members-only gate, loaded by every page
  account.js             the header's inbox, bell and initials menu,
                         loaded by every members-only page; also
                         the one copy of the avatar, reaction-glyph and
                         "3h ago" helpers the other pages share
  config.js              Supabase URL + publishable key (public by design)
  season1.html           generated, one page per season, own URL
  season2.html
  season3.html
  style.css
  app.js                 the home, career, profile, round and season pages;
                         every other members' page loads it for the top bar
  data/                  LOCAL ONLY (git-ignored), published to Supabase
    index.json           generated: season list + each leader
    career.json           generated: cross-season standings and highlights
    profiles.json         generated: per-player seasons, every track, fans
    lookup.json           generated: round id -> season, number, name, track
                          titles, for the inbox
    catalog.json          generated: every track and artist played, for the
                          repeat checker
    vault.json            generated: past winners, for From the vault on Home
    season1.json          generated
    season2.json
    season3.json
    playlists.json       hand-maintained, see below, NOT touched by build.py
    round_material.json  hand-maintained: each round's prompt, for Home
                         (Rounds on Home); NOT touched by build.py
    playlist_stats.json  written by publish.py: each playlist's size
  CNAME
```

`index.html` is the site's home page (`pfml.fun`): a card per season linking
to that season's own page, plus the playlists section. Each `seasonN.html`
is a full standings/rounds/stats dashboard for just that season, with its
own URL and its own `<title>` ("PFML - Season 1", etc.), generated fresh on
every build from `season.template.html`, so a new season gets a page with no
template edits needed. `career.html` is a fixed page (not per-season, so
not templated) that reads `career.json` for all-time standings.

## Tests

```bash
python -m unittest discover -s tests -v
```

Offline and stdlib-only, like the scripts. Every test builds its own tiny
made-up season in a temp directory (`tests/support.py`), so the suite never
reads the real exports or writes the real output. It covers the scoring
rules in `build.py` (zero-point rows are comments, shared places on ties,
the point budget, the Daily Double and its failure modes, the blowout rule,
album art, CRLF handling, season folders in numeric order, identical builds
across hash seeds), and that every field the build writes is read by a page
(members download these files, so dead weight is caught). In `publish.py`:
the album-art lookup (backoff on 429, stopping early and keeping progress),
the playlist-size parsing, the checks that stop a publish, what's sent to
members and in what order, and the backup with its history. In
`supa.py`: uploads that try again, and reading a file back. Then the site's static
contracts (the features page loads nothing but its fonts, every page links
to it, the scripts load in the order they depend on, generated season pages
match the template, no `.html` links, the local preview server, no data or
secret keys are tracked), the deploy workflow,
the profile and inbox data,
the database schema and migrations, the committed emoji data, and the parts
of `enrich_comments.py` that decide what gets stored. The deploy runs it
before publishing.

The live tests skip unless `PFML_LIVE=1` is set:
`tests/test_live_spotify.py` calls Spotify's real oEmbed endpoint and
playlist pages, `tests/test_live_emoji_data.py` checks the committed
`site/emoji-data.js` is what its pinned version builds,
`tests/test_live_playlists.py` checks the round-playlist lookups, and
`tests/test_live_cdn.py` checks jsDelivr still serves the supabase-js file
the pages' integrity hash describes, and `tests/test_live_round_repeats.py`
runs the round-repeat rules on the real database. The browser
JavaScript isn't covered by the suite (there's no Node here); it's checked
in a real browser, see RUNBOOKS.md, Checking pages in a browser.

## Deploy

GitHub Pages via Actions (`.github/workflows/deploy.yml`), not
branch-deploy. The workflow deploys only the page files; it no longer
builds data (there is none in the repo), and it refuses to deploy if any
JSON, CSV or `.env*` file is in `site/`, or a `data/` folder in the repo.
It runs the test suite first (on a pinned Python), and a failing test
stops the deploy. Only the deploy job has Pages and token permissions;
the job that runs the tests is read-only. Actions are pinned to commit
SHAs with the release tag in a comment: to update one, look up the new
tag's commit (`gh api repos/<owner>/<action>/commits/<tag> --jq .sha`),
read its release notes, and change both. `upload-pages-artifact` leaves
out dotfiles, so `site/.nojekyll` isn't uploaded; that's fine, since an
Actions deploy never runs Jekyll. A new push waits for a deploy in
progress rather than cancelling it. `tests/test_site.py` (DeployWorkflow)
pins all of this.

**Browsers keep every file for 10 minutes** (Pages sends
`Cache-Control: max-age=600`, measured 2026-10-19), so right after a
deploy a new page can run with an old cached `app.js` or `auth.js`. It
did: the Submit page sat at "Loading the round." with an empty top bar.
The build job now runs `scripts/stamp_assets.py` after the tests, giving
every page's own scripts and stylesheet `?v=<commit>` in its checkout (the
repo's files stay unstamped; Pages ignores the query, measured). A page
then always asks for the files it was built with. A new script or
stylesheet needs nothing extra, as long as it's linked by a plain local
name like `src="x.js"`.

Timeouts are lopsided: 30 minutes on each job, 5 on the test step and 10
on the Pages call. The job numbers are slack, not protection, and the real
hang protection is per-step, where the clock starts when the step runs
rather than when it is queued. These jobs finish in about 12 seconds when
a runner is free, so don't tighten the job numbers to "match" the runtime.

**A queued job is cancelled after about 15 minutes no matter what
`timeout-minutes` says, and nothing in this repo can change that.**
Measured 2026-10-05, during a GitHub Actions outage: the build job was
cancelled at 15m02s with zero steps executed on `timeout-minutes: 10`,
and the deploy job was cancelled at 15m02s with zero steps executed on
`timeout-minutes: 30`. Identical to the second. So that cancellation is
GitHub's own limit on waiting for a runner, not the job clock. The first
of those two runs was misdiagnosed as a `timeout-minutes` problem and the
numbers were raised to fix it; the second run disproved that. Raising them
again will not help. During a runner shortage the only option is to re-run
once Actions is healthy (`gh run rerun <id> --failed` re-runs just the
failed job and reuses the build's artifact).

The custom domain (`pfml.fun`) is set in the repo's
Settings → Pages, not by the `site/CNAME` file, that file only matters if
this ever switches to branch-deploy. DNS is already configured at
Namecheap; nothing to redo there.

What to check after a push is in RUNBOOKS.md, After a deploy.

## Members only

Every page is behind a Google sign-in, and a Google account only gets in
once it's linked to a Music League player. The gate isn't cosmetic: the
league data isn't on the public site at all, only in a private Supabase
bucket that the database lets linked members read and nobody else.

**Accounts and invites.** `members` pairs one Google account with one
player, one to one. The pairing is made by a one-time invite link:
`python scripts/invites.py` prints a `https://pfml.fun/?invite=...` link
for every player who isn't linked yet. Whoever opens a link and signs in
with Google becomes that player for good, and the link stops working, so
send each one privately to the right person. `--list` shows who has
joined; `--player "Name"` makes one link; `--admin "Name"` lets a linked
player delete anyone's replies. Google blocks sign-in inside some apps'
built-in browsers (Instagram, Facebook Messenger and similar): if someone's
link seems to do nothing, have them open it in Safari or Chrome.

**What's public and what isn't.** Public: the page shells (HTML, CSS, JS),
`site/config.js` (the Supabase URL and *publishable* key, which only allow
what the access rules allow), and `supabase/schema.sql`. Private: every
CSV, every season/career JSON, comments, votes, reactions and replies. The
Supabase *secret* key lives only in the git-ignored `.env` used by the
local scripts; it bypasses every access rule, so it never goes in the site
or in a commit.

**The one outside script is pinned by hash.** supabase-js comes from
jsDelivr and runs on every signed-in page with the member's session, so a
tampered copy on the CDN could act as them. Each page's tag pins version
2.116.0 and carries an `integrity` hash (with `crossorigin="anonymous"`,
which the hash needs), and a browser refuses any file that doesn't match.
The hash was measured on 2026-10-22, and jsDelivr's file, the npm tarball's
copy and jsDelivr's own API hash all agreed. To change the version, compute
the new file's `sha384` and update every page's tag and the
`SUPABASE_JS_*` constants in `tests/test_site.py` together. Then run the
live test `test_live_cdn.py`, which fetches the real file and checks the
hash and the CORS header. A wrong hash leaves every page stuck before
sign-in.

**New tables need explicit grants.** From 2026-10-30, Supabase stops
granting `anon`/`authenticated`/`service_role` access to new tables in
`public` by default. A table created after that date returns "permission
denied" through the API until a `grant` says otherwise, even with row level
security policies in place. Tables that already exist keep their grants.
Any migration that creates a table therefore needs to state its grants
alongside its policies. Grant only what the site reads or writes, and grant
nothing to tables kept behind security definer functions, such as
`site_submission_owners` and `search_cache`.

**History.** Until 2026-09-21, commits from before the site went
members-only still carried the CSVs and built JSON. The history was
rewritten that day (`git filter-branch` removing `data/` and `site/data/`
from every commit, then a force-push), so no branch holds league data.
GitHub still serves the old commits by their ids (checked 2026-09-22: a
raw URL for a pre-rewrite commit's CSV still loaded) until the repo is
deleted and recreated, which is pending. Commit ids from before that date
no longer match. Anyone with an older clone should re-clone rather than
pull. A full pre-rewrite backup is kept outside the repo, locally, as a git
bundle.

**One-time setup** (done once, recorded here for a rebuild from scratch):

1. Supabase: run `supabase/schema.sql` in the SQL Editor.
2. Google Cloud Console: create an OAuth client (type: Web application)
   with the authorized redirect URI
   `https://<project-ref>.supabase.co/auth/v1/callback`. Publish the
   OAuth consent screen (basic scopes need no Google review), otherwise
   only listed test users can sign in.
3. Supabase, Authentication > Sign In / Providers > Google: enable it and
   paste in the client ID and secret from step 2.
4. Supabase, Authentication > URL Configuration: Site URL
   `https://pfml.fun`; redirect URLs `https://pfml.fun/**` and
   `http://localhost:8000/**`.
5. `site/config.js`: the project URL and the publishable key.
6. `.env` (copy `.env.example`): the project URL and the secret key.
7. `python scripts/publish.py`, then `python scripts/invites.py`.

**Moving between pages.** Every page load checks the session and looks up
the membership before any data loads. When the browser already holds a
saved sign-in (supabase-js's `sb-<project ref>-auth-token` in
localStorage), the page shows its own layout straight away, with a thin
loading bar along the top, while that check runs. The "Signing you in"
card only appears for a first visit or an invite link. If the check fails
(expired session, account not linked), the usual card replaces the page.
The page's data still loads only after the check lets the member in.

If signing in lands on `http://localhost:3000` (a dead page, with `?code=...`
in the address), step 4 didn't take: Supabase only returns people to an
address on its redirect list, and otherwise falls back to the Site URL,
whose default is `localhost:3000`. Fix the Site URL and the
`https://pfml.fun/**` entry and sign in again. Invite links aren't used up
by a failed return, so the same link works once it's fixed.

**Google always asks which account.** Sign-in passes `prompt=select_account`
(`signIn` in `auth.js`), so Google shows its account picker every time.
Without it, Google quietly reused the account the browser last signed in
with, so someone who picked the wrong account had no way back: signing out of
the site and in again landed on the same account and the same "not linked"
card. The not-linked card and the failed-invite card now lead with **Use a
different Google account**, which signs out of the site and goes straight to
the picker. A pending invite is kept apart from the session, so it's claimed
by the account picked next. Measured 2026-10-24: supabase-js 2.116.0 puts
the parameter on the `/auth/v1/authorize` address, and Supabase's redirect
carries it to accounts.google.com.

**Links survive sign-in.** Google returns people to the bare page address
(the one on Supabase's redirect list), so `auth.js` keeps the rest of the
link (`?s=...&r=...`) in this tab's sessionStorage and puts it back once
the session exists, before any page code runs.

**Clean addresses.** No address on the site ends in `.html`: links go to
`/career`, `/season1`, `/round?s=...&r=...`, `/profile?p=...`, and home is
`/`. GitHub Pages serves each of those from the matching `.html` file,
query strings included (measured on pfml.fun, 2026-09-22), so the files
keep their names. An old `.html` address, from a bookmark, still loads, and
the page tidies its own address bar (`history.replaceState`, keeping
`?query` and `#hash`; `/index.html` becomes `/`). That runs first thing in
`auth.js`, before sign-in reads or stores the address, and inline in the
two standalone pages, `features.html` and `privacy.html`. A test fails if
any page builds a link ending in `.html`. Python's plain `http.server`
doesn't resolve clean paths; `scripts/serve.py` does, for local previews.

The privacy page ("Privacy and Security") is linked from every page's
footer and from the sign-in card itself (`showGate` in `auth.js`), since a
signed-out visitor sees only that card; the footers are hidden until
sign-in. Its own footer links back to the site. The features page is
linked from What's new on the site, at the top of the initials menu
(Home's button moved there on 2026-11-26), and from the sign-in card, since a signed-out visitor has no menu;
it left the footers on 2026-10-25.

### Security check

Near the privacy page's top, a **Security check** card gives members a
plain-language summary, with two times: the last full review (by hand)
and when the daily check last passed (stamped at deploy). Keep each claim
on it true.

Its wording describes the checks, area by area (Supabase, the sign-in
library, publishing on GitHub, access from outside, the site's own code,
what a failure does), in a formal register, so it stays true whenever
it's read (rewritten 2026-11-15, at the user's request). It names no
dated finding: what a review found goes here in the README, and a test
refuses a date or "last N days" in the card's text. A full review moves
only its date; the wording changes only when the checks themselves do.

**The 2026-10-24 full review** covered security advisories from the
previous 30 days for Supabase, GitHub Actions, supabase-js and browsers; a
read-only probe of the live project with only the public key (every table
returned 0 rows, writes and members-only functions were refused, storage
listed nothing, and the search function said "members only"); and a review
of every place the pages put text into HTML (all escaped). That review
found the reaction-name problem under Reactions, which was fixed.

The first pass missed one advisory, which a recheck the same evening
caught. Supabase Storage GHSA-8rrf-w776-x75g (critical, published
2026-10-14) let a stranger upload or overwrite files, in private buckets
too, through signed resumable-upload routes, up to Storage 1.80.1. It's
published only on Supabase's own repo: it isn't in GitHub's global advisory
database, and NVD's "supabase" keyword mostly finds other apps (22 of 24
CVEs in four months, measured 2026-10-24). Live Storage reported 1.80.2,
the fixed version (`/storage/v1/version`). Every object in both buckets was
read back with the secret key and matched the local copies byte for byte,
all written by the publish at 00:56 UTC on 2026-10-25, with no files
`publish.py` doesn't send. Whether anything was swapped before Supabase
patched the project can't be known, and that publish would have overwritten
it. Since the bucket's data reaches the page, playlist links from it now
become links only when they're `https`.

**The daily check** (`.github/workflows/security-check.yml`, 11:17 UTC)
runs `scripts/security_check.py`, which fails when:

- an advisory in GitHub's database affects the exact version of
  supabase-js, a package it bundles, or a pinned action (reviewed or malware)
- live Storage or Auth (they report their versions) sits inside the range
  of one of Supabase's own advisories for it
- any Supabase repo, or PostgREST, published an advisory since the last
  clean run that isn't listed in `scripts/security_reviewed.txt`
- the outside test reaches anything: a row of any table in `schema.sql`, a
  write to a table with an insert policy (each attempt breaks a check
  constraint, so it can't land even if a policy let it through), a function
  other than `is_member`/`is_admin` (which answer a stranger `false`), a
  bucket's files, or an Edge Function

A clean run triggers the deploy (`workflow_run`), and every deploy looks
up the latest clean run and writes its time into the deploy's copy of the
privacy page (`scripts/stamp_check_time.py`), so no commit is needed. The
page shows it in the reader's own time. A failed run deploys nothing, so
the page keeps its last clean time, and GitHub emails the failure to the
account that last changed the schedule.

**A false alarm, 2026-10-26 to 2026-10-29.** Every run failed on "a
stranger could call set_submission_note: HTTP 404". The check probes each
function `schema.sql` creates, and `schema.sql` still creates the old
three-argument `set_submission_note` before dropping it for the
four-argument one (Commissioner extras, the note's switch). Probing a
function that no longer exists gets 404, which the check read as "not
refused". Nothing was exposed: the four-argument one refused a stranger
every time. The check now skips a function a later `drop function`
removes, unless it's made again with the same arguments, and probes each
one once. The privacy page's "last passed" sat at 2026-10-25 meanwhile,
since a failed run deploys nothing. Measured 2026-10-30 with the fix:
`tests/test_live_security_check.py` ran the whole check against the live
project and it passed. After the push (a388df0), a run started by hand
on GitHub passed too ("Passed.", Storage 1.80.2, Auth v2.197.0), its
redeploy succeeded, and the live privacy page read "Daily check passed
October 30, 2026, 16:54 UTC". A first fetch right after still showed
2026-10-25: a copy from before the redeploy, so check the page more than
once before calling a stamp stale.

**A stale reason, 2026-10-24 to 2026-11-30.** Two Realtime advisories were
listed in `security_reviewed.txt` with "The site never uses Realtime."
That was true until 2026-11-25, when the live room began listening to
`room_state` through it, and nothing asked for them to be judged again: a
listed advisory is never looked at twice. Both were judged again on
2026-11-30. One needs a tenant id someone chose and exposes only private
channels, which PFML doesn't have. The other does reach the room, as a
nuisance: anyone holding the publishable key could forge a change event or
a close on its channel. The page never reads an event's contents, only
asks the database again, so nothing false can be shown; the worst is extra
reads, or a page that falls back to its 20-second timer. That holds only
while the room ignores the payload, so keep it that way. A test now
refuses "never uses Realtime" as a reason while any page opens a channel.
Not covered: Realtime reports no version the check can read, so the live
version isn't compared with any advisory's range, as Storage's and Auth's
are.

### Build stats

The features page ends with "How it's built" (asked 2026-10-25): built with
Claude Opus 5.5 in Claude Code, and eight numbers. Every deploy counts them
and writes them into its own copy of the page
(`scripts/stamp_build_stats.py`, after the tests), so they're never stale
and the repo's page keeps dashes:

- **Commits:** `git rev-list --count HEAD`, which is why the build job
  checks out the whole history (`fetch-depth: 0`).
- **Deploys:** successful runs of `deploy.yml` from the Actions API, plus
  the one under way.
- **Daily security checks run:** finished runs of `security-check.yml`,
  passed or failed.
- **Lines of code:** tracked `.py .js .ts .html .css .sql .yml` files,
  tests and workflows included, less the generated `site/emoji-data.js` and
  `site/seasonN.html`, and less the docs, which have their own numbers.
- **Tests run on every deploy:** the suite less the tests marked to skip,
  which at deploy are the live ones (they need `PFML_LIVE=1`). On
  2026-10-25 that was 679 of 705, the same number the suite's own "Ran,
  skipped" gives.
- **Lines in README.md, CLAUDE.md and CHANGELOG.md.**

Left out, the user's call: prompts and Claude's steps (only the current
session's transcript is still on disk; the older ones are gone), and SQL
queries run (nothing records them). A failed count fails the deploy, like
a failed lookup of the security check's time: the script refuses a count
that isn't a plain number, and a page missing any placeholder, rather than
ship a blank or a wrong figure. If the Actions API is down, rerun the
deploy once it's back.

When it fails: read the run's summary. For a new Supabase advisory, judge
whether it touches PFML and add a line to `scripts/security_reviewed.txt`
(id, date, why), then push. Listing an advisory never quiets the version
check: a live service inside its range keeps failing until Supabase patches
it. GitHub turns off scheduled workflows in a public repo after 60 days with
no commits, and the card's time would then show its age; re-enable it under
Actions.

## Results by round, and the comments on them

**Recap** (top of each round page, `recapLines` in `rounds.js`). It's worked
out from the round's own data, with nothing extra built:
- **Winner:** the winning track, who sent it, its points and the margin to
  second, or the tie.
- **Most talked about:** the track with the most comments, when at least two.
- **Broadest support:** the track with points from the most voters, "16 of
  18".
- **Biggest bet:** the largest single vote.

A tie goes to the higher-placed track. A round without results shows none.
It first shipped with a Copy recap button, which put a plain-text version
on the clipboard; the user had it removed on 2026-10-24.

On every season page, directly under Standings, **Results by round**,
collapsed by default. Standings folds the same way (see Season page
features). It's the most-used section, so even collapsed it's a
full-width card: the round count, the latest round and its winner, the
newest three winners' album art, and a Show all button. Open it for a card per round, newest first, with the
winning track's album art, the winner (or everyone tied for it) and the
counts. Every round in the export is listed, including one that so far only
has its prompt, which says so instead of showing results. The list follows
the Standings player selection: only rounds the selected players submitted
to are listed.

Each card opens that round on its own full-width page,
`round?s=season3&r=<round id>`, laid out like Music League's own round
view: the prompt, the winner and the round playlist up top, previous/next
round links, then a card per track in finishing order with its album art,
place (shared places marked as ties), points and voter count, who submitted
it and their note, and every vote cast on it (voter and points, biggest
first) with the comment that came with it in full. Rows that gave no points
are the comment-only votes, listed last.

**Album art** comes from Spotify's public oEmbed endpoint (no key or
account). `publish.py` looks up art only for tracks it hasn't seen before
and caches the image URLs in `data/track_art.json` (git-ignored), so
`build.py` stays offline and just copies each URL into the song's `art`.
Spotify rate limits bursts; when it does, the lookup stops early and the
next publish picks up the rest. A track with no art gets a placeholder. The
images themselves load from Spotify's image servers in the reader's
browser.

Members can vote each comment up or down, add reactions, and reply. Each
comment is identified by the id the build uses everywhere,
`<round id>|<spotify uri>|<voter id>`, so votes and replies stay attached
across new exports. The vote rows come from the season JSON (`votes` on
each song: `[voter id, points]`, scoring votes only); the member votes,
reactions and replies live in Supabase tables and are fetched per round,
the first time that round is opened. Votes show as a net score with the
up/down split on hover. Everything members add is visible to every member,
including who voted which way, at the data level. Replies are flat (no
nested threads) and can be deleted by their author or an admin, not edited.

A vote, reaction or picker on a comment redraws that comment, reply box
included. A reply being typed survives it: the text is kept per comment
in `state.drafts` in `rounds.js` and written back, with focus and the
cursor restored, and it's dropped only once the reply saves (a failed
send keeps it). Drafts live in the page only; leaving the page loses them.

A dropdown at the top of every round page jumps to any other round in that
season, alongside the previous/next links.

**The song stays in view.** Once a track's own header has scrolled up
under the top bar, a slim bar with its art, title, artist and points stays
pinned there while its votes and comments scroll past, until the card ends
and the next track's bar takes over (`pinHtml` / `updatePins` in
`rounds.js`, `.rp-pin` in `style.css`). Not the whole header: that's about
160px, a third of a phone screen under a 107px top bar. The bar's wrapper
is sticky and 0px tall, and the bar is shown by a class, so showing and
hiding it never moves the page (measured: 0px with scroll anchoring off).
It sits at `--topbar-h`, the top bar's real height, which `app.js` keeps
current alongside the scroll padding. Two things it depends on: the card
uses `overflow: clip`, since `overflow: hidden` makes the card a scroll
container and nothing inside it can stick (Safari before 16 lacks clip, so
there the bar just never appears); and the bar takes no taps and is hidden
from screen readers, because it only repeats the header. The clip lifts
(`.rp-track:has(.cm-picker)`) while a reaction picker is open in the card:
on the last comment the picker hangs past the card's bottom, 42px for the
quick row and 355px for More on a desktop, and the clip cut it off, so a
tap there hit the next track (reported 2026-11-02, measured on Round 7).
Nothing in the card paints its rounded corners, so they look the same
either way. While it's lifted, the pinned bar can hang past the card's end.

Each voter's name and points row sits on a faint magenta gradient running
the card's full width, so voters read as separate blocks.

**Reactions.** The "add a reaction" button (a drawn outline icon, not a
smiley character, which phones render as a full-colour yellow face) opens
just the original 6 as a one-tap row, plus **More**. More opens a panel
over the rest of Unicode's emoji (1,908): a search box, 9 category tabs
(Unicode's groups) and a grid. The grid only ever holds one category or
the search matches (`fillEmojiGrid` in `rounds.js`), never all 1,908:
laying those out took about a second the first time. Search is by name,
ranked whole name, whole words, word starts, then anywhere, shortest name
first within a rank, capped at 150. Typing redraws only the grid, so the
box keeps focus. The 6 are also in More, under their Unicode names plus
their stored name ("laugh" finds 😂). On a phone More is a bottom sheet with
its own close button, kept above the iOS keyboard via `visualViewport`;
tapping outside or pressing Escape also closes it. Don't filter it by
setting `hidden` on buttons: any CSS `display` rule on them beats the
attribute, which is exactly how the first search silently did nothing.

Storage: the original 6 are stored by name (`fire`, `laugh`, `hundred`,
`eyes`, `grimace`, `heart`), which is what every reaction added before the
picker used, so old and new reactions of those 6 count together. Anything
else is stored as the emoji character itself. The data comes from
`site/emoji-data.js` (a plain script, deferred, loaded by `round.html`
only), generated from the `unicode-emoji-json` package, pinned at 0.9.0,
by `scripts/update_emoji_data.py`. It leaves the 6 out, so none of them can
end up stored two ways. The database had allowed only those 6 names; the
column is now length-bounded instead (`supabase/migrations/2026-09-22_widen_comment_reactions.sql`
for the live project, already folded into `schema.sql` for a new one).
Until that migration has been run, any reaction outside the 6 fails to
save.

Because the column takes any 1-32 characters, a member can store a
reaction named `constructor` or `__proto__` from the browser console. The
page counts reactions by name, so those counters are made with
`Object.create(null)` (`reactionsFor` in `rounds.js`, the profile tally in
`app.js`), and `reactionGlyph` looks up only its own keys. Before that, such
a reaction found `Object`'s own property, threw, and blanked votes,
reactions and replies on the round for everyone. Found in the 2026-10-24
security check and reproduced in Chrome first.

### Filtering a round's results

Asked 2026-11-02. Above a round's tracks, two filters, pill buttons that
each open a checklist of names (`filtersFor` and `applyFilters` in
`rounds.js`):

- **Track submitted by:** everyone who sent a track to this round, with
  how many they sent. It keeps only the tracks of the people ticked.
- **Comments by:** everyone who commented in this round, with how many
  comments. It keeps only the comments of the people ticked; points-only
  votes and other people's comments go, and so does any track left with
  none of their comments.
- **They combine:** both on at once means those people's tracks, showing
  only those people's comments.
- **Every name starts ticked**, and every name ticked means no filter, so
  a round opens whole. Each list has Select all and Clear all; with no
  name ticked, nothing shows, and the page says so.
- **What's showing:** a line under the buttons says how much shows, for
  example "Showing 2 of 19 tracks, 2 comments", with a Show everything
  button. It's empty when nothing is filtered.
- **Not remembered:** filters last only while the page is open; another
  round starts whole.
- **One list open at a time:** a click outside a list or Escape closes it,
  and Escape returns focus to its button.
- **Hidden by a class,** `.is-filtered`, never the `hidden` attribute,
  which `.rp-track`'s own display would beat.
- **Reapplied after every redraw:** the member layer's arrival, a vote or
  a reaction on a comment.
- **Scope:** Music League rounds and finished site rounds, once they're
  in the stats. A site round's results before then (`voting.js`) have no
  filters.

Checked 2026-11-02 in a browser, with a sign-in stub over a scratch copy
of the site and Round 7's real data, using real clicks:

- each filter alone, the two combined, and Select all, Clear all and Show
  everything;
- the counts in the lists add up to the round's tracks and comments;
- at 375px the buttons stack full width and an open list fits the screen
  with no sideways scroll;
- in light and dark, every new text pair is at least 5.3:1.

## Season page features

- The page is the title, then straight into Standings: no summary line or
  stat cards (the line under the title only appears while loading, on an
  error, or for a season with no rounds yet). Podium places are gold,
  silver and bronze everywhere a 1st/2nd/3rd shows (the Standings bar, the
  Standings list, a round's place badges); ties share the colour. Text on
  them measures 9.4:1, 11.3:1 and 6.5:1 contrast.
- **Standings** and **Results by round** open the page, in that order,
  both collapsed by default into a full-width bar with a summary and a Show
  all button. Standings' bar shows the player count and everyone placed
  3rd or better with their points (ties share a place, so that can be more
  than three people; past four it shows three and "+N more"). Open it for
  the full clickable list. While players are picked, the bar also shows a
  "Filtered to" row, open or closed: tap a name to drop it, or Clear all.
  Standings is a bar plus a real toggle button rather than a `<details>`,
  because its bar holds buttons, and a button inside a `<summary>` would
  also fold the section (and reads badly in screen readers).

- **Jump nav**: a second row in the sticky top bar links to each section on
  the page (Standings, Results, Numbers, Trend, Tracks, Taste, Voting,
  Comments, Artists). A section that's currently hidden (Numbers while a
  player filter is active, Comments on a season with no rounds yet, Trend
  until a season has at least two rounds) drops out of the jump nav too,
  so it never links to something that isn't there.
- **Player focus and comparison**: click a name in Standings to filter the
  rest of the page to them, click a second to compare instead, see below.
- **Comments**: a section after Voting style with per-player comment counts
  and style rates, the words each player reaches for more than anyone else,
  who never says anything to whom, and the season's longest comment in full.
  It follows the Standings player selection the same way Top Tracks and
  Voting style do; with a selection active the season-wide superlatives drop
  out (they are season-wide, so they stop meaning anything next to a single
  player) and the longest comment becomes that player's. A season with no
  rounds has no comments, so the section hides itself and leaves the jump
  nav, exactly like the trend chart. Definitions are under Comment metrics
  below.
- **Performance over time**: three metrics, left to right. **Standing over
  time** is the default: leaderboard position, #1 to last, after each
  round's points are counted (a tie shares a place; competition ranking,
  so the next distinct total skips accordingly, e.g. 1, 1, 3). Its axis
  draws inverted, #1 at the top since that's the best place to be, and
  it's scaled to the whole field regardless of which players are toggled
  on, so a filtered view of the middle of the pack doesn't get stretched
  to look like the top. **Performance vs field** is next: cumulative
  points captured so far, as a percentage of the cumulative *winning*
  score to that point, i.e. what a player would have if they'd won every
  round. 100% means never off the pace; a line that rises then falls is
  someone who started strong and lost ground, a shape raw cumulative
  totals can't produce (they only ever go up, so on a graph everyone's
  line looks like a similar upward slope regardless of how they're
  actually doing). **Cumulative points** is last, the plain raw numbers.
  **Group toggles** sit above the player chips (asked 2026-10-25): You,
  Front of the pack and Back of the pack (the top and bottom 3 places now),
  Biggest rises and Biggest falls (places gained or lost since round 1),
  Most volatile and Steadiest (most and fewest places moved a round, on
  average, from round 3), and Been #1 (everyone who led after any round).
  Each names 3, plus anyone tied with the third. More than one on shows
  everyone in any of them, and a line under the buttons lists who's in
  each with their figure; turning the last one off shows everyone again,
  and picking a player by hand, Select all or Clear turns them all off.
  `build.trend_groups()` works them out from the same places the standing
  view draws (`standing_after_each_round`, which mirrors the chart's own
  arithmetic, Daily Double included) into the season file's `trendGroups`,
  so they're unit-tested (`tests/test_trend_groups.py`) and read the same
  whichever view is showing. A group with nobody in it, or with the whole
  field, is left out. You comes from the page (the signed-in member, when
  they played that season). On the real seasons (2026-10-25) ties at the
  cut-off made the capped groups 3 to 5 players, and Been #1 had 2 or 3.
  Whichever mode is active, hovering a line names the player and the
  value at that point, a hit point at every round so it's the specific
  round under the cursor, not just a fixed value for the whole line. A
  line is also clickable, same effect as its legend chip: toggles that
  player out of the plotted set. The chart defaults to everyone (Select
  all) and follows the Standings player selection when one is active,
  clear the scoreboard selection and it goes back to everyone. You can
  still toggle individual players on the chart's own legend, or by
  clicking their line, independent of the scoreboard until the scoreboard
  selection changes again. Colors are assigned by season rank so a given
  player's color stays consistent across toggles.

## Adding a new export

1. Export the season from Music League.
2. Drop the four CSVs into `data/seasonN/`, overwriting the old ones. For a
   brand new season, make a new `data/seasonN/` folder; the build discovers
   season folders by name and orders them numerically, generates its JSON
   and its `seasonN.html` page, and adds it to the home page automatically.
3. **Season 3 only:** review the new round's submitter notes for Daily
   Double requests and record the decision in
   `data/season3/daily_doubles.json` (see Daily Double below). The build
   prints a warning for any round that hasn't been reviewed.
4. Translate any new comment or note that isn't in English into
   `data/translations.json` (see Translations below).
5. `python scripts/publish.py`. That builds, checks the build (Publish
   checks, below) and uploads, and the new data is live for members
   straight away; there's nothing to commit for data.
6. Only if the build created or changed a `site/seasonN.html` page (a new
   season), commit and push that page so GitHub Pages serves it.

A season with a `competitors.csv` and nothing else builds fine and renders
empty states throughout, which is how Season 3 looked before its first
round was exported.

A season with exactly one round renders too, minus whatever needs more
history: the trend chart stays hidden until there are two rounds (with one,
every line is a single dot and the chart is a column of dots over an empty
plot). A pair of players gets one chance per round they both play, so the
taste matrix (and Biggest fan, Coldest shoulder) stays empty until four
rounds, and Silent treatment and Most talked at until five; someone who
missed a round is a round later.

### Publish checks

A review on 2026-11-30 found a publish could send wrong numbers without
anything failing, and could destroy its own backup doing it. What it does
now, in order:

1. **Builds, listening.** `build.py` warns (a line starting `  !`) about
   an export that would count wrong: one of the four CSVs missing (a
   missing file used to read as an empty one, so a season without
   `votes.csv` built every track at 0 points and every submitter a round
   winner), rounds with tracks and no vote at all, a row that's there
   twice, and a row pointing at a round, track or player the export
   doesn't have (`check_export`). Counts only, never names. The build
   itself carries on, as after any warning.
2. **Checks.** Nothing is sent if the build warned about anything at all
   (an unreviewed Daily Double round and a translation that matches
   nothing included), or if a season has less of something than the last
   build on this machine had: rounds, tracks, votes, Daily Doubles, rounds
   with a prompt writer, translations (`season_facts`, `lost_ground`).
   Those only grow as a season is played, so a drop means an input went
   missing or broke. That is what catches a `daily_doubles.json` that has
   gone: to the build, no file means the season has no such rule, so it
   can't warn. A refusal lists what it found, puts `site/data` back as it
   was (or the next run would be held to the bad build, and pass), and
   exits. `--force` publishes anyway, for the rare time a drop is real,
   such as a round the admin deleted. Under "update the data", a refusal
   is reported to the user, never forced.
3. **Backs up, keeping what it replaces.** Each file is read back from
   `league-exports` first. One that's the same isn't sent again; one that
   differs has the bucket's copy saved as `history/<UTC time>/<name>`
   before it's replaced. Before this, every publish overwrote the only
   other copy with whatever was local, so a hand-kept file damaged here
   took its backup with it. Three hand-kept files that had no backup are
   in it now: `data/playlist_overrides.json`, and `round_material.json` and
   `playlists.json` from `site/data` (as `site-data/<name>`). Nothing
   prunes `history/`; the files are a few kilobytes each.
4. **Sends the members' files by name**, each season's and those in
   `publish.SITE_FILES`, never "every `.json` in `site/data`": a scratch
   copy left there used to go to members. `index.json` goes last. Home
   reads it first and follows it to the rest, and the Commissioner page
   shows its upload time as "last published", so sent last it marks a
   publish that finished; sent third of twelve, as it was, a publish that
   stopped after it left Home pointing at a round the season file didn't
   have. An upload tries three times (after 1 and 3 seconds) on a dropped
   connection, a timeout, a 5xx or a 429.

The three hand-kept files the build reads (prompt writers, translations,
Daily Doubles) are read as `utf-8-sig`: a byte-order mark, which Windows
editors and PowerShell 5.1 add, used to make them unreadable.

**Measured 2026-11-30:** Storage answers a missing object with HTTP 400 and
`"statusCode":"404"` in the body, not HTTP 404 (`supa.download` reads both
as "not there", and any other refusal as an error, so a file the bucket
has can't be mistaken for a new one). The three real seasons built with no
warning. A rehearsal of the whole publish on the real data, building into
a temp copy and sending nothing, went through: 12 files for members with
`index.json` last, 21 backup files compared with the bucket, 18 of them
identical and not re-sent, the 3 new ones to add, none to keep a copy of.

**Checked:** `tests/test_export_checks.py` and `tests/test_publish.py`
(made-up seasons, a stand-in for the two buckets, a faked `urlopen`);
23 breaks of the new code in a scratch clone, each caught. The first real
publish through it (2026-11-30, the data unchanged) went through with no
warning: 12 files to members with `index.json` last, the 3 new backup
files added, and afterwards every file in both buckets read back
byte-for-byte the same as the local one. **Not done:**
the uploads still aren't one transaction, so members can
see new season files beside an old `index.json` for the seconds a publish
takes. The hand-kept files still live in `site/data` beside built ones.
A new file `build.py` writes has to be added to `publish.SITE_FILES` (a
test fails until it is). `--dry-run` still rewrites `site/data` and
`site/seasonN.html` and looks up album art; it only sends nothing.

## Dark mode

Dark mode is a choice, and light is the default whatever the device is set
to (the user's call, 2026-10-24; it first shipped following the device
setting). The **Dark mode** switch in the account menu (`setDark` in
`account.js`) sets `<html data-theme="dark">` and stores `pfml.theme` in
the browser. A line at the top of every page's `<head>`, before any
stylesheet, puts it back before the page paints, so a dark page never
flashes light, and the features and privacy pages follow the same choice.
It's per browser, like the What's new badge. Dark mode redefines the colour
tokens under `:root[data-theme="dark"]` at the end of `style.css`; nothing
else in the stylesheet changes. A few new
tokens name what used to be hard-coded:
- **`--magenta-text`** is purple as text. In light mode it equals `--magenta`;
  in dark it's a lighter purple, because the brand purple reads at only 2.9:1
  on the dark page. `--magenta` stays the fill behind white text, which is
  6.5:1 in both modes.
- **`--inverse` and `--on-inverse`** are surfaces that stay dark on purpose:
  the Home banner, table header rows and the Daily Double badge.
- **`--on-metal`** is the text on gold, silver and bronze place badges, which
  is dark in both modes.
- **`--topbar`, `--glass` and `--edge`** replace the see-through light fills
  and dashed borders.

In light mode every token equals what the rules used before, and a test
holds that, so light mode looks exactly as it did.

Contrast was measured on 2026-10-24 in a browser, for every visible piece of
text on Home, a season, All-Time, a round, a profile, Submit (with a pick,
the round warning and the gauge), the repeat checker,
features and privacy, in both modes. Body text is 15.8:1, muted 7.4, links
9.4, purple text 5.8. The only items under 4.5:1 are the avatar initials
(white on each player's own colour, about 3:1). They're the same in light
mode, and were left as they are. The first pass had found the place badges
(light text on gold, 1.4 to 2.4) and the Daily Double badge on the
features page (1.02), which led to `--on-metal`.

Video frames are black. The gauge's
verdict colours and the red and green round-check boxes have dark versions.
`features.html` carries the same dark tokens, and a test compares them.

## Add to Home Screen

`site/manifest.webmanifest` lets a phone put PFML on its home screen and
open it full screen, like an app (`display: standalone`), with the
site's icon. Every members-only page links it, plus an
`apple-touch-icon`. features and privacy stay standalone and don't. The
file isn't named `.json`, so the deploy's guard against league data doesn't
catch it.

### Splash screen

Opening the installed app shows a short splash: design B, chosen
2026-10-25 from four. The record turns on the dark (`#16111A`), with PFML
in lavender underneath.

- **When:** only when PFML runs from the home screen, checked by
  `display-mode: standalone` (Android) or `navigator.standalone` (iPhone),
  and once per opening (`pfml.splashSeen` in sessionStorage, which an iPhone
  or Android clears when the app is closed). A browser tab never shows it.
  It's on Home only, the page the app opens on (`start_url`).
- **How:** a line in `index.html`'s `<head>` sets `html.app-splash` before
  anything paints and turns the status bar (`theme-color`) the same dark. The
  `#splash` block is the first thing in the body; the gate rule lets it show
  while everything else waits for sign-in, since it holds only the logo.
- **Lifting it:** `account.js` lifts it once sign-in is done, but not before
  0.6s from the page's start so it never just flickers, and by 2s whatever
  happens, since a signed-out visitor's sign-in card is under it. It fades
  for 0.3s and gives the status bar its purple back.
  Measured in a browser against a stand-in, with the "installed" check
  forced in a scratch copy:

  | Sign-in took | Splash faded at |
  | --- | --- |
  | 1.2s | when sign-in finished (1.85s into the page) |
  | instantly | 0.61s, the minimum |
  | never | 2.0s, the cap |
  | a second visit | never shown |
- **Android** draws its own splash from the manifest before the page loads
  (the icon on `background_color`), so `background_color` is the same dark
  and the two run together. An Android phone that installed PFML earlier
  picks up the new colour when Chrome next refreshes the app, which can
  take a day. iPhone has no splash of its own here.
- **Reduced motion:** the same screen, without the animation.

**The icon** is a dark record on the purple tile: three of its grooves
catch lavender light, and the label is purple with a white P. It was chosen
on 2026-10-24 from three rounds of options ("g3"), replacing a plain white P.
`scripts/make_icons.py` is its one source. It holds the shapes, writes the
browser-tab icon (an inline SVG in each page's `<link rel="icon">`), and
draws the PNGs from the same shapes, stdlib only, because iOS takes no SVG
icon. There's a 180 pixel PNG for iOS, 192 and 512 pixel ones for Android,
and a 512 "maskable" one that the launcher crops to its own shape. Change
the script, run it, then run `scripts/build.py` so the season pages pick up
the tab icon from the template. Tests check that every page carries exactly
the script's SVG and that the committed PNG is what it draws. A phone that
added PFML to its home screen before a change keeps the old icon until it's
removed and added again.

**Getting people to add it.** On phones, a **Get the app** button sits in
the top bar (`account.js`) until it's been tapped once, and **Add to home
screen** stays in the initials menu. Neither shows once the site is running
from the home screen (`display-mode: standalone`, or `navigator.standalone`
on iOS). What the tap does depends on the device:
- **Android Chrome** offers its own install prompt (`beforeinstallprompt`,
  caught as soon as `account.js` loads, since it fires once and early), so
  one tap installs.
- **iOS** has no such prompt, so a small dialog shows the steps: Share, then
  Add to Home Screen.
- **Apps' built-in browsers** (Instagram, Messenger) can't add a site to the
  home screen at all, so the dialog says to open pfml.fun in Safari or
  Chrome. Their user agents also say iPhone or Android, so they're checked
  first.
- **Desktop** gets the menu item only, with browser-install steps.

Measured 2026-10-24 in a browser: the button fits on the top row beside
the inbox and initials at 375px and 320px. `.acct-item` needed an explicit
`[hidden] { display: none }`, or the menu item would have shown inside the
installed app too (the emoji search lesson, in RUNBOOKS.md).

**Unverified on an iPhone:** a home-screen web app on iOS keeps its own
storage, separate from Safari, so members sign in once inside it. Google
sign-in in that mode has been unreliable on some iOS versions. If it fails,
change `display` to `browser`: the icon then opens normal Safari, already
signed in, without the full-screen look.

## Previewing locally

```bash
python scripts/build.py
python scripts/serve.py
```

then open `http://localhost:8000` and sign in as usual (localhost is on the
sign-in allowlist, see Members only). The local pages still read the data
from Supabase, not from your local `site/data/`, so a data change shows
up locally only after `publish.py`. Opening `index.html` from the
filesystem will not work. To check page code without signing in, see
RUNBOOKS.md, Checking pages in a browser.

## The "live" season on the home page

The home page marks whichever season is last by number as the current one,
and gives it its own card under the round's prompt (`nowCard` in `app.js`;
asked 2026-11-15), apart from the Past Seasons cards below, which hold
every other season and All-Time. It's built like the prompt and vault
cards around it: the card surface, a purple kicker, a bold title, light in
light mode and dark in dark. (It started as a dark tile in both modes; the
user didn't like it and it didn't follow the light theme, so it changed on
2026-11-16.) If the season has at least one round, the kicker reads "Round
N+1 underway", the title carries a LIVE badge, and under it are the latest
round marked complete, its top three places as rows like the standings
table, leader on the wash (`top` in `index.json`: everyone with a place of
3 or better, so a shared place lists them all, as T2), and its size and
start date. Checked 2026-11-16 on a stubbed copy of the site with the real
data at 375px and 1280px, light and dark: no sideways scroll, no name cut
off, every text pair on the card at least 4.96:1 (points on the wash, in
dark), and hovering keeps it readable (the site-wide `a:hover` would turn
it purple).

**Music League's export only contains finished rounds.** A round in song
submission or voting isn't in it at all: no round row, no submissions, no
votes. Measured on 2026-09-21 against `export (3).zip`, which was taken
while Season 2's last round was being played. That round was missing
entirely, and all 19 rounds the export did hold had exactly the votes of
the final export. So:

- **Started** is the `Created` timestamp of that season's first round
  (the first one played; see Round order below).
- **Round N, complete** is the latest round in the export. It's always
  finished.
- **Round N+1 underway** is inferred: the season is the current one, so the
  next round is assumed to be in play. Whether it's in song submission or
  voting isn't in the export, so the card doesn't say. And the export
  doesn't say how many rounds a season has, so after a season's final
  round the card would still say the next one is underway, until a newer
  season is added.
- This used to show a "Voting phase" guessed from whether a round had votes.
  Every round in an export has votes, so it always said Voting, even for
  finished seasons.

A season with zero rounds in its CSVs (a freshly created `data/seasonN/`
with only `competitors.csv`) shows "Not started yet" instead, no LIVE badge,
and no places.

## Round order

A season's rounds are numbered in the order they were played: by each
round's first submission, or by its `Created` time if it has none
(`play_order()` in `build.py`). That one order gives every round number on
the site: the season page, Results by round, the round page's "Round N of
M", profiles, the vault, `lookup.json` (the inbox), the repeat checker's
catalog, the Home card's latest round, and the Daily Double "not yet
reviewed" warning. It also sets the trend chart's history, so the
volatile, steady and rounds-at-#1 groups follow the season as it happened.

**Not by `Created`.** That's when the commissioner made the round in Music
League, not when it ran. Seasons 1 and 2 made every round up front (all on
2025-02-21, all on 2025-12-12) and moved some later, so ordering by
`Created`, as the build did until 2026-11-14, put rounds out of place.
Measured 2026-11-14 against the real exports: 12 of Season 1's 20 rounds
and 16 of Season 2's 20 were numbered wrongly. The worst was Season 2's
"Spotify Age", which had submissions on 2025-12-18..21 (a vote comment
says the commish moved it) and so was played second, but sorted last as
Round 20. Season 3 made its rounds in order and is unaffected.

**Why the first submission.** It's the earliest thing the export records
of a round being played. Across all 48 exported rounds it gives exactly
the order the rows of `rounds.csv` are in, and each round's submissions
start after the previous round's votes end. The row order would also have
worked, but nothing documents it, and it can't place a site round among
the export's. A site round's rows carry its opening time (`opens_at`,
exported as `created_at`) as `Created`, on the round and on each track
(`site_season_rows()`), so it sorts by when it opened. The timestamps are
UTC ISO 8601 text from both sources and compare as text.

**What doesn't move.** Links name a round by its id (`round?s=...&r=...`),
never its number, so links already shared still lead to the same round.
Per-round results, standings and career numbers don't depend on order.
The league playlists (README, The league's playlists) only ever add, so
Seasons 1 and 2's tracks keep the order they were first added in, which
was the old one. A site season's own numbering (`site_round_public_name()`,
`public_label()` in `round_playlists.py`) already goes by `opens_at`, and
`PFML.roundOrder` orders the tracks inside a round, not the rounds.

**The date on a round** (asked 2026-11-14): a round's tile in Results by
round and the top of its page show `startedAt`, its first submission (or
Created, with none), from `round_starts()` in `build.py`, the same time the
play order sorts by. They used to show Created, and Season 3 set every
round up on its first day, so all nine tiles said Sep 13. Measured
2026-11-14 on the real data: every round in all three seasons gets its own
date, in play order. `created` stays in the season JSON because the
season's own `startedAt` (the season card) is still read from it. Dates
show in the viewer's time zone, so an evening-UTC first submission can read
a day earlier in the US.

## Rounds on Home

Asked 2026-11-06 for Round 9's story, 2026-11-14 for the Submit button and
2026-11-17 for the rest. The top of Home follows the league round by round,
in three tiles (`renderHomeRounds`, `roundTile` and `renderResultsTile` in
`app.js`):

- **Just finished:** the latest finished round, for 24 hours after its
  results reach the site: its name, its top three tracks (a shared place
  marked like T1) with artist and who sent each, and a link to its results
  page. After that it's on the season's page, through the Current season
  card.
- **Current round:** the one after the last finished, with its prompt in
  full, a link to its reading when it has one, and Submit on Music League.
- **Next round:** the one after that, with its prompt when it's known, or
  "Waiting for its prompt", and no button.

**One export moves everything along.** Which round is current comes only
from the stats: the export holds finished rounds only (README, The "live"
season), so the round after the season's `roundCount` is the one in play.
When Round 10's results arrive, Round 10 becomes Just finished, Round 11
moves up to Current round with the button, and Round 12 appears as Next
round, waiting for its prompt. Nothing needs taking down by hand.

**The 24 hours start when the results reached the site,** which the export
can't say (its times are when votes were cast). `build.py`
(`latest_round`) keeps it: a season's `liveRound` in `index.json` carries
`seenAt`, stamped the first time a build finds that round newer than the
last `index.json` it wrote, carried over on every rebuild while it stays the
latest, and left out when there's no earlier `index.json` to compare with
(a fresh checkout), so a rebuild never shows an old round as new. A new
season's first round counts as new. The same `liveRound` carries the
round's `id` and `podium` for the tile. Home hides the tile by the reader's
clock.

**The prompts are data, not page:** they're the league's own words, and a
round name can name a player, so they live in the hand-kept
`site/data/round_material.json` (git-ignored, like `playlists.json`), which
`publish.py` uploads with the rest. A test checks no prompt text is in the
repo's pages. The file:

- `season`: the season these rounds belong to. Only the current season's
  are shown.
- `rounds`: each known prompt, as many ahead as are known: `round`,
  `title` (the round's name), `text` (paragraphs split by a blank line), and
  optionally `link` with `linkText`. `link` must be one of the site's own
  clean addresses (`round-9-prompt`); anything else, a full URL included,
  drops the button.
- `submitLink`: the league's page on Music League,
  `https://app.musicleague.com/l/<32 hex>/` exactly, for the current round's
  Submit on Music League button (new tab, `rel="noopener"`); anything else
  drops it.
- `lastRound` (optional): the season's last round, so no tile names a round
  past it.

When the league announces a new round's prompt, add it to `rounds` and
publish. Without the file, there are no Current or Next round tiles; the
results tile needs only `index.json`.

**Home's order:** Just finished, Current round, Next round, then Current
season (README, The "live" season on the home page), From the vault, Past
Seasons (with All-Time), and Playlists last.

Checked 2026-11-17 on a stubbed copy with the real data at 375px and
1280px, light and dark: Round 9 just in (all three tiles: Round 9's top
three, Round 10 with the button, Round 11 with its prompt); Round 10 just in
(Round 10's results, Round 11 current with the button, Round 12 waiting);
25 hours on, no results tile. No sideways scroll, no title or name cut off
(they wrap; at 375px they had been cut, so the ellipsis went), every text
pair at least 4.86:1 (the muted artist line on the leader's wash, light).

## From the vault

A Home section between the current season's card and Past Seasons. It shows one
past round winner at random on each visit: its round (linked), track,
artist and points, who sent it (linked to their profile), their note, and the
comment from whoever gave it the most points (the longest, on a tie), with
its English if it was translated. It also has a Play on Spotify link. The
data is `vault.json` (`build_vault`), every round's winner, with a tie for
first listing each, about 40 KB. Without the file the section stays hidden.

## Playlists on the home page

`site/data/playlists.json` is the one file in `site/data/` that `build.py`
never touches, it's yours to edit directly. It holds the league-wide
(`leagueWide`) and per-season playlist links shown on the home page. Each entry looks like:

```json
{ "label": "PFML - S1 - All Submissions", "url": null }
```

Each entry is a tile on the home page (league-wide first, then seasons
newest first), its name with the repeated "PFML - S1 - " prefix dropped.
Its group is a bold tag at the top of the tile: lilac with the season's
name, or solid purple saying All-Time for the league-wide ones, the name
everything spanning every season goes by (asked 2026-11-15; it said
League-wide before).
`url: null` renders as a dashed "Coming soon" tile with no link. Fill in a real
`https://open.spotify.com/playlist/...` URL and it becomes a live link the
next time you run `scripts/publish.py`. The file is git-ignored like the
rest of `site/data/`, and publish uploads it with the other data. Adding a
Season 4 group here is manual, since these are curated meta-playlists you
build yourself, not something derivable from the CSV export the way round
playlists are.

**Track count and running time.** Each tile shows its playlist's size
("319 tracks · about 21 hr"; stacked on a phone). `publish.py` looks them
up after the build (`refresh_playlist_stats()`) and writes
`site/data/playlist_stats.json`, keyed by playlist id; the page shows
"Open in Spotify" instead for any playlist missing from it. There's no
key, and no documented API: measured 2026-09-22, the public playlist page
carries the full count in `<meta name="music:song_count">`, and the embed
page (`/embed/playlist/<id>`) lists each track's duration in its
`__NEXT_DATA__` JSON, but only the first 100 tracks, whatever `?offset=`
says. So a playlist of up to 100 tracks gets its exact time; a longer one
gets the first 100's average times the count, rounded to the hour and
shown as "about". Exact times for those would need Spotify's Web API and a
developer key. A failed lookup keeps the last good numbers, and
`tests/test_live_spotify.py` checks both pages still carry what's parsed.
A playlist's numbers change only when you next publish.

## The league's playlists

Asked 2026-11-02: once a round's data comes in, its tracks go on the
playlists Home links, all four on the user's own Spotify account:

- **every track** on "All Tracks Submitted" and the season's "All
  Submissions";
- **the top 3** on "All Podium Tracks" and the season's "Podium Tracks".
  That's every track placed 1st to 3rd, so a tie at 3rd adds every tied
  track (the user's call, 2026-11-02; Season 3's Round 7 added 4).

`python scripts/league_playlists.py --dry-run` says what's missing, and
without `--dry-run` it adds it. It does the newest season (`--season N`
for another, whose podium then goes on the end of All Podium Tracks) and reads what `publish.py` built, `site/data/seasonN.json`,
so it runs after a publish. The playlists are found by their names in
`playlists.json`, the endings above, under a season group whose `season` is
the season's label; one with no link yet is skipped and said. It signs in
with `round_playlists.py`'s Spotify token (`.env`).

- **Only adds.** It never removes or reorders, and a track already on a
  playlist isn't added again, so a rerun adds nothing. One Season 3 track
  was already on All Tracks Submitted from an earlier season, so it went on
  that one once.
- **Where they go,** as the user had been adding them by hand (measured
  2026-11-02): at the end, round by round, each round in the export's order,
  except All Podium Tracks, where the newest round goes on top, each round
  by place.
- **Checked back:** after adding to a playlist it reads it again, and stops
  if anything is missing.
- **Another recording:** Spotify can keep a different recording from the
  id it was sent, and nothing in the API links the two (measured
  2026-11-02: a Season 3 track sent as its original single went on as a
  compilation's copy, another ISRC). So a track also counts as there
  when one with exactly its name and artists is, or every rerun would add
  it again. A different version, such as a live cut, has a different name,
  so it isn't mistaken for one.
- **The API** (measured 2026-11-02): items are read with `GET
  /playlists/{id}/items`, whose rows carry the track as `item` (it used to be
  `track`), and added with `POST /playlists/{id}/items`, up to 100 at a time,
  with `position` for the top.
- **A site round's** YouTube or SoundCloud pick goes on as its Spotify
  copy; one with no copy is skipped and named.

Catching up on 2026-11-02 added Season 3's Rounds 2-7: 118 tracks to All
Tracks Submitted, 119 to S3 All Submissions, and 19 each to the two podium
playlists. Then, asked the same day, Seasons 1 and 2 were filled with
`--season`: Season 1's Podium Tracks had exactly 3 a round, one of each
pair tied for 3rd left out (5 added), and Season 2's had 37 of its 66
(29 added). An older season's podium goes on the end of All Podium Tracks,
oldest round first, not on top, where it would sit above newer seasons'.
All Podium Tracks now holds 152: one track reached the podium in two
seasons.
`tests/test_league_playlists.py` covers it offline, and
`tests/test_live_league_playlists.py` reads the real playlists.

## Player focus and comparison

Open Standings on any season page and click a name to filter everything below
(top tracks, rounds, taste matrix, voters, artists) to just that person, and
a Player Focus panel appears with stats scoped to them: best and weakest
submission, most divisive submission, biggest fan, hardest to win over,
favorite to vote for, voting style.

Click a second name to compare instead of filter: the panel switches to a
side-by-side standings comparison, a head-to-head tally (whoever placed
best in each round both submitted to), and, for exactly two people, the
points a round each gives the other's songs. Select a third, fourth, etc. and the
comparison table and head-to-head tally extend to the whole group; the
two-way mutual taste tiles only make sense for a pair, so they drop out
once a third person joins.

Everything here is computed client-side in `app.js` from data already in
`seasonN.json`, no extra build step and no new fields needed beyond what
`build.py` already produces. The "season in numbers" block hides itself
while a filter is active (it's a season-wide summary, not a per-player one,
so it stops making sense to show it between player-specific panels), and
its jump-nav link disappears along with it.

## All-Time page (career.html)

Titled All-Time League Stats, and shown as All-Time in the top bar. Both of its tables (standings and
comments), and a season page's Voting and Comments tables, keep every
column on a phone and scroll sideways inside their box (`.table-wide`), with the Player column pinned (`position: sticky`,
opaque) and a "swipe sideways" line shown on phones only. The one phone rule
still trimming columns is for the Taste section's short lists, and is
scoped away from these tables: one written for the
season Voting table used to hide every `.vrow`'s 4th cell, which here was
Season 3 (and "Won" on a profile's seasons).

`career.json`, built once per `build.py` run from all seasons' standings,
joins players across seasons by competitor id. This relies on Music
League reusing the same id for the same person across separate CSV
exports, which was checked against the real data (13 people who played
all 3 seasons, zero id/name mismatches) rather than assumed. A season
with zero rounds contributes nothing, since nobody has a standings entry
in it yet. If a name ever looks wrong on the All-Time page for someone who
changed their Music League display name between seasons, that's the
join taking the first name it saw for that id; `build_career()` in
`build.py` is where to change that if it comes up.

**Comment awards** (`quoteAwards` in `career.json`, `quote_awards()` in
`build.py`): single all-time comments picked from the text alone, shown as
quote cards with the longest comment: shortest review (fewest words, then
the biggest vote, then fewest letters), loudest (most ALL-CAPS words),
most excited (most `!`), most questions (most `?`), most emoji (a skin
tone isn't counted as a second emoji) and most words for zero points. Ties
go to the shorter comment, then the comment id, so a re-build picks the
same one. A count award needs at least 3 to appear. Long quotes start
clipped with a Read all toggle; the page clips before it measures, since
an unclipped quote never looks too tall (the first version had it the other
way round and clipped nothing).

`career.html` also carries an all-time Comments section: the same
per-player table aggregated across every season played (sortable by any
column, like the standings: `renderCareerCommentTable`), plus career
superlatives (most talkative, most terse, wordiest, quietest, biggest
silent treatment, most SHOUTING, widest vocabulary, most notes on their
own picks: eight, so they fill even rows of two or four; most all-talk
was dropped here, though season pages keep it) and the longest comment anyone has ever written, with the
season it came from.

Two of those numbers cannot be recombined from the per-season summaries
and are recomputed from the raw comments instead: a career median
words-per-comment is the median over all of someone's comments, not the
mean of their per-season medians, and career vocabulary richness needs the
union of the words they used, not a sum of per-season unique counts. So
`build_season()` hands `build_career()` the raw corpus in memory
(`build_career_comments()`), deliberately not through `seasonN.json` —
shipping every raw comment length per player per season would bloat a file
the site downloads, for data no page reads.

The all-time standings table is sortable by clicking any column header;
click again to flip the direction. Players under 10 rounds have no score
or score parts (`careerFieldValue` returns null), so they sort to the
bottom of those columns in either direction, rather than sorting as a
zero.

### Career Score

Default sort. Chosen by the league on 2026-09-22 after comparing options
against the real data:

```
Score = Avg season + Round Podium Pts + Season Podium Pts
  Avg season      = 20 x points per round played
  Round Podium Pts  = 3 per 1st, 2 per 2nd, 1 per 3rd place in a round
  Season Podium Pts  = 6 / 4 / 2 for finishing a finished season 1st / 2nd / 3rd
Scored only after 10 rounds played.
```

Why each piece:

- **An average, not a total.** The old score (total points + 10 per round
  won + 5 per podium) punished anyone who missed a season. "Rounds" is
  tracks submitted, one per round played; points include any Daily Double
  bonus, as the season totals do. The x20 makes it read as a typical
  20-round season's worth.
- **Per round, not per season.** Dividing by seasons played counted Season
  3, one round in, as a whole season, so sitting it out *raised* your score
  (measured: a Season-1-only player jumped from 15th to 1st).
- **10-round minimum.** One round of 23 points would otherwise average 460
  and top the table. Unscored players are listed last with "needs 10", and
  have no score parts to sort by, so they can't top "Avg season" either.
- **A season's podium counts once a newer season exists.** The export never
  says a season is over (CLAUDE.md), and the newest season may be a round
  in. Seasons 1 and 2 count now; Season 3 will when Season 4 starts.
- **Ties share places**, in rounds and in seasons, and both get the bonus.
- **The bonuses are deliberately small** at these weights: round finishes
  add 3-27 and season podiums 0-6 on the real data, under 10% of anyone's
  score, so they mostly break near-ties. Considered and not taken: a higher
  minimum (30 rounds kept a one-season player out of the top 3) and
  shrinking averages toward the league mean (didn't move the one-season
  player, and lifted short weak careers).

The table's columns are the pieces, so each row adds up: Score, Avg
season, Round Podium Pts (with the 1st/2nd/3rd counts), Season Podium Pts
(with which seasons), Rounds. `PER_ROUND_SCALE`, `ROUND_BONUS`,
`SEASON_BONUS` and `MIN_SCORED_ROUNDS` in `build.py` are the knobs; the
note above the table and the profile read them from `careerScoreFormula`
in `career.json`, so they follow any change. A profile's Career Score
ranks among scored players only, and the profile shows the same sum under
its tiles (Score = Avg season + Round Podium Pts + Season Podium Pts, with each
part's working).

## The top bar, profiles and the inbox

**Top bar.** Home, one season button, then All-Time (the Career page,
`career.html`, titled All-Time League Stats). The season button names the
season being viewed, or the one in progress on any other page, and opens
a list of every season, newest first (`seasonPicker` in `app.js`). All-Time
also has a card on the Home page, under Past Seasons.

**Account menu.** `account.js` adds two buttons to the right of the top bar
on every members-only page once `auth.js` lets a member in: the inbox, and
the member's initials in a coloured circle. The initials open a menu that
began as My profile and Sign out and has grown since (What's new, the
repeat checker, the live room, Dark mode and more). At phone widths the corner stays on the wordmark's
row and the season tabs take the row below.

`account.js` is also the one home of three helpers the other pages share,
so a person, a reaction and a time look the same everywhere: `PFML.avatar`
(the initials circle, its colour fixed per player id), `PFML.reactionGlyph`
(the 6 stored names to their emoji; see Reactions) and `PFML.when` ("3h ago", "2d
ago", then a date after a week). Since then it has also taken
`PFML.translationHtml` (the English under a comment in another language)
and `PFML.closes` (a deadline as "Sun, Oct 25, 7:00 PM" and "in 2 days",
for the Home banner and the Submit page). They used to be copied into `rounds.js`,
where the time had drifted to a date after one day. Every members-only page
loads `auth.js`, then `account.js`, then its page scripts, and a test
checks that order, since the page scripts use these without checking.

**Inbox.** Reactions and replies other members left on the signed-in
member's own vote comments, newest first, 40 at most. A comment id ends
`|<voter id>`, so one suffix match per table (`api.inbox` in `auth.js`)
finds every comment they wrote, in every round; their own reactions are
left out. Round and track names come from `lookup.json` (about 45KB,
fetched the first time the inbox opens) rather than the ~1MB season files.
Each item links to `round?s=...&r=...&c=<comment id>` (plus
`&thread=1` for a reply), which scrolls to that comment, marks it briefly
and opens its replies.

"New" means created after `members.inbox_seen_at`, stored in Supabase so
it's the same on a phone and a laptop. Opening the inbox calls
`mark_inbox_seen()`, a security-definer function that sets it on the
caller's own row only: `members` deliberately has no UPDATE policy, since
a member who could update their own row could make themselves admin. The
column comes from `supabase/migrations/2026-09-23_inbox_seen.sql`. It's read
by its own query, never by the sign-in lookup, so a database without it
loses only the count; signing in and the list still work. The count
refreshes on page load, and when the tab comes back after a minute away.

**Profiles.** `profile?p=<competitor id>`, the signed-in member's own
without `?p`. Six Career tiles (Career Score, ranked with ties; total
points; rounds won; top-3 rate, the share of their tracks that finished in
a round's top three; tracks submitted; points given) sit two rows of three,
or three rows of two at phone widths (`.pf-tiles`). Totals and comment
stats come from `career.json`; each season's finish, every track they've
submitted (`tracks`, best first, newest first on equal points), the three biggest fans (most points given to this
player) and favorites (most points this player gave), all summed over
every season, come from `profiles.json` (`build_profiles` in `build.py`).
A third list, **Votes most like them** (`tasteTwins`, `taste_twins` in
`build.py`), names the three players whose voting is closest. In each round
both voted in, take each one's points over the songs neither of them sent,
less their own average for that round, which shows the songs they backed
more than usual. The match is the correlation of those, pooled over every
shared round, discounted for few rounds (× rounds / (rounds + 10)), with at
least 5 rounds and only a positive match counting. Measured on the real
league 2026-10-24: the plain cosine of points made one player who spreads
small points widely everyone's twin, and centring each round removed that.
It also paired the two players who share a surname, over 46 rounds, so the
measure tracks something real. The correlations are modest (the best is
about 0.3), so the page shows the order and the rounds shared, not a
percentage.

**Tracks** (asked 2026-11-20) lists every track the player has submitted,
best first, the first five until Show all (which opens pages, below). A
menu sorts them by points,
finish (place, then points), season and round, song, artist, album or
voters (how many gave it points, `backers`), each in its natural direction
first (most points, best finish, newest, A to Z, most voters); the button
beside it names the order and flips it. Ties go newest first, then by
title. Text sorts ignore case and punctuation and read numbers as numbers
(`Intl.Collator`). Each card shows its points, its finish out of the
round's size (`field`) and its voters. `TRACK_SORTS` in `app.js` is the
list; `build_profiles` carries every field it reads (a test holds both).
Every track made `profiles.json` about 370KB, from 76KB (measured on the
real data 2026-11-20, 810 tracks). Gzipped, the tracks come to about 68KB,
and moving the round details into a lookup saved only about 2KB of that,
so they stay inline on each track.

**Votes** (asked 2026-11-30), right under Tracks, lists every track the
player gave points to, most points first, and its button flips it to
fewest first; ties go newest first either way. Each card says how many
they gave, who sent it, and where it finished with how many points. A
0-point row is a comment, and a downvote (Season 1 had 35) isn't points
given, so neither is there. `build_profiles` gives each
player `given`, [track, points they gave] most first, and `profiles.json`
a `givenTracks` list, each track once as [submitter, place in the
submitter's own `tracks`], so a track ten people backed is written once:
copying the track for each voter took the file from 390KB to 846KB on the
real data (measured 2026-11-30), the references to 496KB. A
`profiles.json` from before has no `givenTracks`, and the page hides Votes
rather than say nobody's voted. Checked against the raw exports: one
player's 685 votes with points, and the most they ever gave one track
(3), matched `votes.csv`.

**Tracks and Votes work alike** (asked 2026-11-30, `pagedList` in
`app.js`): the top 5, and Show all opens pages of 25 to click through,
never one long list, with page buttons (the first, the last, the current
one and its neighbours, and arrows: 36px wide, 4px apart, so the widest,
`‹ 1 … 13 14 15 … 28 ›`, fits one line at 375px, where 6px apart wrapped
it), "1–25 of 685", a Per page menu (25, 50, 100 or All, only once it's
open; a new size keeps the first track showing on screen) and Show the top
5. A new page starts at the top of the section, and a new sort while open
starts at the first page. All 685 at once lays out in about 80ms.
`.pf-people` has `min-width: 0`, or a long name in the third
list pushed the page 46px wider than a phone.
The count of reactions their comments have had is live from Supabase,
leaving out any they left on their own. A dropdown switches player. Names link to profiles almost everywhere they
appear, styled exactly like the text they replace (`.plink`):
`personLink` in `rounds.js` on round pages, `who()` in `app.js` on season,
All-Time and profile pages. Most season and career data carries names
only, so `who()` resolves them through ids gathered from the page's own
data (`knowPeople`); names were checked to be unique across all seasons
(23 names, none shared), and an unknown name stays plain text. Not linked
on purpose: Standings rows and the collapsed Standings bar (both are tap
targets already; the focus panel's title links instead), buttons (filter
and focus chips, trend legend) and cards that are links themselves. If `profiles.json` hasn't
been published yet, the page shows what `career.json` has and hides the
rest.

## Round prompt pages (/round-9-prompt)

A round whose prompt is longer than Music League's description box gets a
page of its own, linked from the round in Music League. Round 9's is a
short story, Jean Rhys's "Mixing Cocktails" (1927), at
pfml.fun/round-9-prompt.

- **Members only**, like every page with league content: the usual sign-in
  shell (`auth.js`, `account.js`, `app.js`, which only fills the header,
  `data-page="prompt"`). It reads no data.
- **The story as its pages in the book** (asked 2026-11-07): pages 87 to
  92 of the 1927 edition, set line for line from scans of them the user
  sent. Every printed line is its own justified block (`.bk-l`, with
  `.bk-p` for a paragraph's indented first line and `.bk-e` for its last,
  left unstretched), so nothing reflows. A page breaks where the book's
  does, mid-sentence included, and so do the words broken across lines:
  `.bk-sh` marks those hyphens, which aren't part of the word. The book's
  spelling and punctuation are kept ("verandah"), as is the blank line
  before "The afternoon dream" on page 90. Page 87 opens the chapter: its
  number, the title, a two-line open-face T.
- **Spacing like the print** (the user's correction, 2026-11-07, after
  "Oh, is that Venus" came out gappy):
  - The book's dots sit an en space apart (". . . ."), which
    justification never stretches. With the third-of-an-em spaces first
    used, a line full of dots came up short, and justifying it pushed all
    the slack into the word gaps.
  - A thin space before `: ; ! ?` ("stranger !"), as the book sets them.
  - Each line's word gaps were measured in a browser and evened out
    towards the print's: a letter-spacing of at most 0.03em on a loose
    line, or a word-spacing of no less than -0.11em on a tight one,
    written into that line's `style`. A typical gap is now about 0.43em,
    the Venus line's 0.46em. Lines that are loose in the print stay
    loose ("shabbiest of the lot").
  - The type is 5% larger than at first (3.465cqi), with every page
    measurement scaled down to match, so the pages keep their shape.
  - The script that set the pages, with the measured spacing, isn't in
    the repo. The test checks the limits, so a re-set page that breaks
    them fails.
- **Type and paper:** Libre Caslon Text, the closest web font to the
  book's Caslon-style type. EB Garamond was tried and left the lines
  gappy, filling about 82% of the measure against Caslon's 98% (measured
  2026-11-07). Paper and ink are tokens (`--leaf`, `--leaf-ink`,
  `--leaf-edge`) that stay the same in dark mode, the way a page you're
  holding does. Each page has a drop shadow, the pages under it at the
  fore-edge, and a shaded gutter: left on an odd page, right on an even
  one.
- **Sizes:** everything is in em off a font size in `cqi`, a share of the
  book's width, so a page keeps its shape at any width. At 375px the
  book's own margins left 10.5px type (measured), so below 561px the
  pages run nearly to the screen edges with narrower margins: about 14px
  type (13.7px measured in a 360px-wide frame), the same line breaks.
- **Screen readers** skip the pages (`aria-hidden`) and get the same words
  as plain paragraphs (`.cm-sr`). A test joins the pages' lines back into
  paragraphs and checks they match. The pages were made by a script from
  a line-for-line transcription, not edited by hand.
- **Copyright:** published in 1927, so public domain in the US since 2023.
  Rhys died in 1979, so it is still in copyright in the UK and the EU
  until the end of 2049. The repo is public, so the text is too, whatever
  the sign-in.
- **Not on the features page**, on purpose: it's one round's prompt, not a
  feature.

## Repeat checker (/repeats)

### Repeat checker sign (removed)

From 2026-11-22 to 2026-11-25 Home opened with a Vegas marquee, "Check for
repeats here", in chasing bulbs, linking here. It was a brief joke, and the
user had it taken down on 2026-11-25 (with its Bungee font). The Repeat
checker is in the menu under the initials and on the Submit page.

Has an artist, song or album been submitted before? Members type into one
box and the page answers as they type: "Yes: 3 past submissions match", in
groups for Artist, Song and Album, newest first. Each match shows the
round (a link to its round page), who submitted it, and its place. A
Spotify track link checks for that exact recording, other versions of
the song, and more by the same artist. A YouTube link (youtube.com,
music.youtube.com, youtu.be, shorts) is looked up through YouTube's oEmbed
instead of searched as words: the page names the video and shows its
gauge. An "Artist - Topic" channel counts as the artist (measured
2026-10-19: oEmbed gives "Lucinda Williams - Topic"). The search sits in the address
(`/repeats?q=steely%20dan`), so it can be shared. It's reached from the
initials menu and the Submit page.

**Estimated League Sentiment on Repeats.** A gauge, green to red, for how
much the league will mind a repeat. It judges the repeat only, never
whether the league will like the song, and says so under its heading
and in every verdict (the user's call, 2026-11-19: "sentiment" alone read
as how the league would feel about the track in general). It's shown for
a picked track: on the repeat checker, from a list of Spotify matches
under the box ("How will the league feel about it as a repeat?"), and on
the Submit page, for a search result
or any pasted link. A pasted link is looked up in the catalog (a Spotify
track submitted before) or, failing that, in its service's own oEmbed:
YouTube and SoundCloud give the title and channel, Spotify the title only.
All three answer browsers on pfml.fun (measured 2026-10-19). It shows a
verdict ("Fresh: not a repeat of anything", "Barely counts as a
repeat" through "The league will mind this repeat", and "Exact repeat"
with an extra warning) and the reasons, each with the earlier
submission. It never shows a number.

The kinds of repeat it weighs, each by this season or an earlier one:
- the exact recording;
- the same song by the same artist in another version;
- from YouTube or SoundCloud, the same song by the same artist on another
  service. It can't be confirmed to be the identical recording, so it
  warns as high as another version;
- a cover;
- a multi-word title matching, with the artist unclear;
- a different artist's song with the same one-word title (maybe not the
  same song);
- the same artist and album;
- an artist already submitted twice this season, or in the last round;
- the same artist;
- an artist who was a featured guest.

**YouTube titles can't be split reliably** (measured 2026-10-19). Anna
Ash's own upload of a Season 1 track is titled "Righteously - Anna Ash",
song first. Splitting it at the dash made "Righteously" the artist, and
the gauge said Fresh. So a YouTube or SoundCloud pick, or a pasted
link's oEmbed, goes in as free text: a past track counts when its title
and one of its artists both appear in it, in any order. A one-word
title on its own is too common to count. On a tie the gauge says
"another service", not "another version". Checked against the real
uploads: the official one, a fan upload, the karaoke version and
pasted links all warn high; Lucinda Williams' different "Righteously"
only notes the shared one-word title.

The verdict follows the strongest. **The weights are the user's (decided
2026-10-19) and are kept off the site and out of these docs on purpose.**
They live only in `site/sentiment.js`, which is public in this repo like
all page code. Comparisons use `catalog.json` plus `index.json`'s current
season. Names are matched as runs of neighbouring pieces, because the
export (and the search's "A, B" artist line) can split a name at a comma.
The album rule needs the search function's `album` field, added
2026-10-19, which ships only when the function is redeployed. Every rule
was checked in a browser against the real catalog.

**Data:** `catalog.json`, written by `build.py` (`build_catalog`) with the
rest and uploaded by `publish.py`. It holds every track from every round,
with title, artists, album, round, submitter, place, Spotify id and art:
733 tracks from 45 rounds, about 200 KB (58 KB compressed) on 2026-10-19.
It's searched on the device, so the ~1MB season files are never fetched.
It only covers **finished rounds**, since Music League's export leaves a
round out until it's over; the page's footer says so.

**Matching:** every word typed has to start a word of the artist, song or
album, so "pick" finds Dick's Picks and "feelin happy" finds Feelin' Happy.
Accents and "&" don't matter ("lubke" finds Lübke). A song is compared
without its version labels (" - 2011 Remaster", "(Live)"), so any version
counts as the song. No fuzzy spelling: "birelli" doesn't find Biréli.

**Gotcha, measured 2026-10-19:** the export separates a track's artists
with commas, so "Earth, Wind & Fire" arrives as two artists, "Earth" and
"Wind & Fire", and its name found nothing. The checker now also searches
the whole artist line. The same split affects anything else that counts
artists, such as Repeat artists on season pages, and isn't fixed there.

## Submissions on the site (/submit)

From Season 3 Round 7 the league can submit its real tracks on pfml.fun:
Spotify, YouTube or SoundCloud. Voting stays in Music League, as usual;
nobody is asked to link a site submission to their Music League entry
(decided 2026-10-19). That holds for Season 3; a season set up on the site
votes here too (Voting on the site, below, on since 2026-10-25). Stage 1 collects the tracks; stage 2 builds a Spotify
and a YouTube playlist in one shuffled order; stage 3 adds a player on the
page that plays the round through, across services (both below). The plan and its reasons are in the 2026-10-18
CHANGELOG entry.

**How a round runs.** The admin or a commissioner opens a round on the
Commissioner page (season, name, prompt, closing time) and can edit it or
close it early there (Commissioners, below; until 2026-10-25 this form was
on the Submit page, for the admin alone). A
banner on the Home page leads to it (the initials menu linked to it too
until 2026-11-02, when the user had it hidden). A member pastes a link, checks it in the service's own player,
and submits. Each submission gets a **tag** (a letter and a digit, like
Q7) that labels it on the list and in the playlists' gap notes. Members
were first meant to copy it into a Music League note so voters could
match the two, but that was dropped (2026-10-19), so the page no longer
mentions it. One track per member per round (a season set up on the site
can allow up to five: More songs and downvotes), and the
same track can't go in twice. At the deadline (or when the admin closes
it) the page shows every track, playable in place, in the round's one
shuffle; once the playlists are built, with titles and two Play buttons,
in the same order.

**The order** (the user's calls, 2026-10-25). From the moment a round
closes, everyone sees the same shuffle, and the playlists keep it:

- **How it's made:** each track's place is an FNV-1a hash of
  `<round id>|<platform>|<track>`, worked out the same way by the page
  (`PFML.roundOrder` in `account.js`) and the playlist script
  (`round_order` in `round_playlists.py`).
- **What it isn't:** nothing about who sent a track, or when, goes in, so
  the order can't hint at either. Before this, the page listed tracks by
  tag until the playlists were built, and the script then shuffled afresh,
  so the order changed under people.
- **Kept:** the order is saved as `position` when the playlists are built,
  and it's the same order.
- **Checked twice:** a test pins the hash's values in Python and the page's
  code, and the same values were checked in a browser.

**Shuffle** reorders the list for the reader alone, never saved, and the
player follows it top to bottom, numbered in play order. A track that's
playing moves to the top and keeps playing, so everything below is still
to come. **Original order** puts back the round's shuffle. The Spotify and
YouTube playlists always keep the round's order.

**Anonymous, even to the admin.** `site_submissions` holds the round, tag,
platform and track, with no user and no time. Who sent which is in
`site_submission_owners`, which has row level security on and no policies,
so nothing signed in can read it. Every write goes through four security
definer functions (`submit_track`, `my_submission`, `withdraw_submission`,
`site_submission_count`). Those that touch owners match on `auth.uid()`,
so a member only ever learns which track is their own. The one exception
is `site_round_submitters`, which says *who* has a track in, never which
(Who's in, below). Nobody reads submissions before the round closes, the
admin included; after, members read them all. An open round also tells
members what kind of repeat a pick would be (Repeats in this round,
below). The secret key in `.env` bypasses all of this, so a
deliberate lookup in Supabase could still join the two tables: agreed as
anonymous enough (2026-10-18).

**Links.** `submit.js` reads a pasted link into what the database stores:
a Spotify track id, a YouTube video id, or `user/track` on SoundCloud.
It takes open.spotify.com (with or without `intl-xx`), `spotify:track:`,
youtube.com (`watch`, `shorts`, `live`, `embed`), music.youtube.com,
youtu.be and soundcloud.com, with any tracking query on the end. It turns
away albums, playlists, channels, private SoundCloud links and the short
share links (`spotify.link`, `on.soundcloud.com`), which can't be read
without following them, with a message saying what to paste instead.
`submit_track` checks the same shapes again, and so does the table.
YouTube previews use `youtube-nocookie.com`.

**SoundCloud** is accepted; a SoundCloud track only makes the playlists if
it also has a copy on Spotify or YouTube, and the page says so. SoundCloud's
oEmbed gives a title and artist but no length, so a SoundCloud match is
never "sure" on its own: it always comes up for `--accept`.

**Measured:** song.link's public API, the obvious way to match a track
across services, answers `401 PUBLIC_API_ACCESS_DEPRECATED` (2026-10-18),
so stage 2 matches tracks itself.

**Database:** `supabase/migrations/2026-10-18_site_submissions.sql`, the
same blocks as `schema.sql`. Nothing here was run against Postgres before
it shipped (there was none on this machine then; since 2026-11-25 changes
are tried on a local Postgres first, as in The live room); `tests/test_submissions.py`
pins the rules as text, and the page was checked in a browser against a
stand-in that follows them.

### The Home banner

While a round is open, the Home banner shows its name, "x/20 submitted"
(Who's in, below), when it closes ("Closes Sun, Oct 25, 7:00 PM · in 2
days", in the reader's own time zone), and whether the reader has a track
in: "✓ You're in", with the button reading "Change your track", or "You
haven't submitted yet". That last part asks only about the reader's own
submission (`my_submission`). The deadline wording is `PFML.closes` in
`account.js`, shared with the Submit page.

### Admin status

On the Commissioner page, the admin (not a commissioner) sees a League
status panel. It shows when
the data was last published (the upload time of `index.json` in the bucket,
which members can list) and the latest finished round in it. It also lists
the players taking part who haven't joined the site, each with "link made
Oct 23, not used yet" or "no link yet". The invites table has no policies, so that comes from
`admin_invite_status()`, admin only, which returns who has an unused link
and when it was made, never the link itself; `scripts/invites.py --player
"Name"` prints it. Migration:
`supabase/migrations/2026-10-24_admin_invite_status.sql`. Since 2026-11-25
each of those players has a Make a link (or Show the link) button too, so
the admin can make and share one from a phone (Commissioner tools, below).

### Who's in

The Submit page shows "**7/20** submitted", and a Who's in section lists
who has submitted and who's pending, as avatar chips linking to profiles.
The Home banner shows the same count. Asked for 2026-10-23, along with the
user's calls:
- **Names are shown, knowing the trade-off.** A member could watch someone
  appear as submitted, then use the repeat warning to test artists and
  guess roughly what they sent. `site_round_submitters()` returns player ids
  only, in id order, so it doesn't even reveal the order people sent them.
- **The 20 are the players taking part:** `activePlayers` in `index.json`,
  everyone with a track in the current season's latest finished round
  (`build.active_players`). That was exactly the 20 the user named
  (Round 6's players; one sat it out). Anyone who submits from
  outside the list still shows, as "(and 1 more)". A new export updates the
  list; `index.json` needs a publish for a change to reach the site.
- **Players who haven't joined the site are marked "not joined yet"**,
  since they can't submit there. On 2026-10-23 that was four of the 20.
- **Everyone submits on the site from now on**, as well as in Music League,
  so pending really means pending. Round 7's prompt only asked YouTube
  picks to come here; the user is telling the league.

The list has its own section below the picker; inside the round card,
twenty names pushed the form off a phone screen. The page falls back to the
plain track count when `index.json` has no `activePlayers` or the database
doesn't have the function yet. Migration:
`supabase/migrations/2026-10-23_round_submitters.sql`.

### Repeats in this round

The Submit page warns, before you send, when a pick repeats one already in
the open round (asked for 2026-10-23). The warning names the kind of
repeat: the exact track (which `submit_track` refuses anyway), the same
song by the same artist, the same song title by another artist, a song with
the same title where the artist isn't clear or the title is one word, or
the same artist with another song. It never says which track or whose.
The box sits above the Estimated League Sentiment gauge, and the gauge
counts what it found too (the user's call, 2026-10-23), so it can't read
"Fresh" under an "Already in this round" warning. Each kind counts as the
matching repeat this season, at the weights already set: the exact track
as exact, same song and artist as version, same title by another artist as
cover, a title alone as title-only, the same artist as artist. The reason
line says "(already in this round)", with no link, since the check never
says which track.

**How, without reading the round.** Tracks stay unread until the close, so
the page can't compare them. Each submission keeps a **fingerprint**
instead (`fp_song`, `fp_names`, `fp_text` on `site_submissions`): the song
title and the artist names, folded to plain lowercase words the way the
gauge folds them (`sentiment.js`), plus, for a YouTube or SoundCloud pick,
its title and channel as free text. `round_repeats()` compares a pick's
fingerprint with every other submission in the round, using `fp_kind()`,
and returns the kinds only. It leaves out the caller's own track. The page
saves the fingerprint with `describe_submission()` right after a submit.
A track sent before this existed, or from an out-of-date page, gets its
fingerprint on its owner's next visit (`my_submission_described()`).
`fp_for` records which track a fingerprint was made for, so one left over
after a swap is ignored rather than misread.

**Naming a video.** A video's title doesn't say which part is the artist
("Righteously - Anna Ash" is song first), and the channel often isn't the
artist at all (KEXP, BBC, Austin City Limits). So the page asks Spotify:
it searches the title, minus brackets and words like "live", "official"
and years, and keeps the first result whose title and one of whose artists
both appear in the video's title and channel. Measured 2026-10-23 on 22
real live-video titles: 20 named, nearly all on the first search; the two
misses ("Lake Street Dive Plays … On a Boston Sidewalk") fall back to the
free text. A channel never stands in for the artist, since two KEXP
sessions would otherwise count as the same artist. A Spotify link the
catalog doesn't know is found by searching its title for the very track,
because Spotify's oEmbed gives no artist.

**Limits.** Only tracks sent on this site are checked; picks sent only in
Music League aren't visible here (the export leaves out a round until it's
over). Asking about a pick tells a member whether that song or artist is
already in the round, so someone determined could probe for what's been
submitted, though never who sent it. That's what the feature is for.
`fp_ok()` takes plain lowercase words only, within the column limits.

**Postgres takes no regex count above 255.** The first version of the
migration wrote the limits as `{0,300}` and `{0,600}`. It ran clean on the
live project, because a check on an empty column is never evaluated, but
every `fp_ok()` call failed with "invalid repetition count(s)". The live
test found this on 2026-10-23, before any page used it. Lengths now go in
`char_length()`, and the regex only checks the characters.
`2026-10-23_round_repeats_fix.sql` repairs the live project, and a test
fails if any SQL file uses a count over 255.

**Database:** `supabase/migrations/2026-10-23_round_repeats.sql` (since
corrected) and then `2026-10-23_round_repeats_fix.sql`, the same lines as
`schema.sql`; no new table, so the 2026-10-30 grant change doesn't apply. `fp_kind()` is pure, so `tests/test_live_round_repeats.py` runs its
rules against the real database with the secret key once the migration is
in. It also checks that `round_repeats` and `describe_submission` refuse
anyone who isn't a member.

### Searching

The Submit page's box takes words as well as links. Three buttons pick the
service; Enter or Search looks the words up there and lists up to 10
results (artwork, title, artist, length); tapping one previews it like a
pasted link. A link pasted in the same box still works on any service.
Enter only ever searches; it never sends a track.

- **Spotify** search uses the Spotify app's own login (client credentials,
  no user): measured 2026-10-19, it answers, returns 10 results with
  64px artwork, and refuses 11.
- **YouTube** search uses an API key from a **second Google project**
  ("PFML search"), so its own 100-searches-a-day allowance can never eat
  the playlist builder's. Answers are kept for a week in `search_cache`,
  so a repeated search is free. When the day's allowance is used up, the
  page says so and links to YouTube's own search instead.
- **SoundCloud** has no search here yet: its button opens SoundCloud's
  search in a new tab, to copy a link back. In-page search needs a
  registered SoundCloud app, and whether SoundCloud still accepts new ones
  is unconfirmed (2026-10-19; the user is checking soundcloud.com/you/apps).

**`supabase/functions/search-tracks/index.ts`** does the searching (the
keys can't be in page code). It answers only signed-in members: it asks
the database `is_member()` with the caller's own sign-in, which also proves
the sign-in is genuine. It answers only pfml.fun (and the local preview).
It never stores who searched, because "searched Feelin' Happy" next to a
name could give a submitter away: `search_cache` holds the service, the
text and the day, and has no policies. It's plain `fetch`, with no
libraries.

**Deploying it is by hand** (Claude has no access to the Supabase
account). Changing the function means redeploying it:
1. Supabase dashboard, Edge Functions, Deploy a new function, Via Editor.
   Name it exactly `search-tracks`, paste `index.ts`, and Deploy.
2. In the function's settings, turn **Verify JWT off**. The function
   checks membership itself, and the gateway's own check can reject
   sign-ins made with the newer signing keys.
3. Edge Functions, Secrets: `SPOTIFY_CLIENT_ID` and
   `SPOTIFY_CLIENT_SECRET` (the same values as in `.env`), and
   `YOUTUBE_SEARCH_KEY`.
4. `YOUTUBE_SEARCH_KEY`: console.cloud.google.com, New project "PFML
   search", enable YouTube Data API v3, then Credentials, Create
   credentials, API key. Restrict the key to the YouTube Data API v3. No
   sign-in screen is needed.
5. Run `supabase/migrations/2026-10-19_search_cache.sql` in the SQL
   Editor. Without it, search still works, just with no cache.

### Stage 2: the round playlists

Once a round closes, `python scripts/round_playlists.py` builds it as a
Spotify playlist and an unlisted YouTube playlist, in one shuffled order,
so everyone can play the whole round in one tap in the app they use, with
the phone locked. It's local, like `publish.py` (the keys are in `.env`),
and it never reads who submitted what.

    python scripts/round_playlists.py --dry-run       # look everything up, write nothing
    python scripts/round_playlists.py                 # build the newest closed round
    python scripts/round_playlists.py --accept B4     # take a match it was unsure of
    python scripts/round_playlists.py --round <id>    # rebuild a round (same order, same playlists)

What it does: saves the round's one shuffle, the order its page has shown
since the close (later runs keep it; The order, above); looks
each track up on its own service; searches the other service for the same
recording and compares title, artist and length; fills both playlists in
order, skipping a track with no copy; and saves the order, titles, matches,
each track's length, album and year, and the playlist ids, which the round
page then shows.

**YouTube is waited out on two answers** (measured 2026-10-26): a playlist
it has just made is "not found" for a moment when its items are asked for,
and adding an item is sometimes "409 The operation was aborted". A build
that stopped there would leave playlists the database doesn't know about,
and a rerun would make them again. So those two are retried, up to 5 times
with a growing pause (`YouTube.TRIES`), and any other error still stops the
build at once.

**A hand-picked copy is pinned, not accepted.** `--accept` takes the
candidate that run's search offers, and YouTube's search can come back
different on the next run. Round 7's "unsure" Jacksons copy, accepted after
the dry run, wasn't offered at all on the build's dry run. So a match chosen
after a dry run goes into `data/playlist_overrides.json` by its link, which
holds whatever the search says.

**Round 7 (2026-10-26)** was the first round built this way. It had 19
tracks:
- **YouTube playlist:** all 19.
- **Spotify playlist:** 16. The YouTube-submitted live recordings had no
  Spotify copy, so their copies were found by hand and approved by the
  user. One is the same recording, one probably the same concert, and four
  are the nearest version (the studio take, or another show). Three have
  nothing on Spotify.
- **Reordered the same night to Music League's order,** at the user's
  request. Music League made its own Spotify playlist of the round. Its
  order was written into the tracks' `position`s, then
  `round_playlists.py --round <id>` refilled the same two playlists in it
  (a rebuild keeps saved positions). The listening page sorts by
  position. One slot was matched by elimination: Music League's #9,
  Onision's "I'm a Banana", matches no site track, so it took the one
  site track left over, the Motown 25 performance. The Spotify copies
  stayed the site's own; Music League used different picks for five,
  and the user wasn't asked to switch.

**Matching never guesses.** A candidate is "sure" when the cleaned titles
agree, the artist matches, and the lengths are within 3 seconds; "unsure"
when the title is close and the length within 20 (a music video with an
intro, say). Sure matches go in; unsure ones are left out and printed with a
link, for `--accept TAG` or a hand-set match. Version words have to agree
on both sides (live, cover, remix, acoustic, demo, instrumental, session
and a few more), so a live take never stands in for the studio one.
Remaster, single, mono and edit labels don't count as a different version.
By hand: `data/playlist_overrides.json` (local, git-ignored, like
translations), `{"<round id>": {"Q7": {"spotify": "<link or id>", "youtube":
null}}}`, where null means "no copy, leave the gap".

**Measured or read, 2026-10-19:**
- **Spotify** changed its API in February 2026. Playlists are now created
  with `POST /me/playlists` and filled with `PUT /playlists/{id}/items`;
  the old `/users/{id}/playlists` and `/tracks` paths are gone. Search
  returns at most 10 results, and the batch track lookup is gone (one
  call per track). A new Development Mode app works only while its owner
  has Premium, and allows 5 users; the script is the only user. Read from
  Spotify's changelog and migration guide.
- **YouTube** search has its own allowance of 100 calls a day. Adding or
  removing a playlist item costs 50 of the 10,000 daily units, so a
  20-track round costs about 2,000. From Google's quota table.
- **Google sign-ins** from an app left in "Testing" expire after 7 days, so
  the app gets published (below).
- **SoundCloud's** oEmbed answers without any account; measured.
- **Matching on real tracks** (measured 2026-10-19, after the accounts
  were connected): 8 of 9 matched correctly, mostly to "Artist - Topic"
  uploads within a second. A live Grateful Dead take matched its live
  upload. PSY's music video (34s longer than the song) was rightly left
  out. A duo credit on Spotify has to match a channel named for either
  artist, which the first trial got wrong.
- **Not yet measured:** whether members who don't own it can open a
  Spotify playlist that isn't public by its link. Check on the first real
  round. If they can't, make it public in `Spotify.create_playlist`.

**Setting up the accounts (once).** These are your own accounts (decided
2026-10-19). Put the ids and secrets in `.env` yourself: never in chat,
never in a commit.

*Spotify:*
1. developer.spotify.com/dashboard, Create app. Name it "PFML playlists".
   Under Redirect URIs, add exactly `http://127.0.0.1:8888/callback`.
   Under APIs used, tick Web API. Save.
2. In the app's Settings, copy the Client ID and Client secret into
   `.env` as `SPOTIFY_CLIENT_ID` and `SPOTIFY_CLIENT_SECRET`.
3. Run `python scripts/connect_accounts.py spotify`, sign in, and Agree.
   It saves `SPOTIFY_REFRESH_TOKEN` in `.env`.

*YouTube (Google):*
1. console.cloud.google.com, New project, "PFML playlists".
2. APIs & Services, Library, "YouTube Data API v3", Enable.
3. Google Auth Platform (OAuth consent screen): External; app name "PFML
   playlists"; your email. Under Data access, add the scope
   `.../auth/youtube`. Under Audience, **Publish app** (In production), so
   the sign-in doesn't expire every 7 days. It stays unverified, which
   is fine for one user: Google shows a warning screen at sign-in.
4. Clients, Create client, type **Desktop app**. Copy the Client ID and
   secret into `.env` as `GOOGLE_CLIENT_ID` and `GOOGLE_CLIENT_SECRET`.
5. Run `python scripts/connect_accounts.py youtube`. At "Google hasn't
   verified this app" choose Advanced, then Go to PFML playlists, then
   Continue. It saves `YOUTUBE_REFRESH_TOKEN` in `.env`.

Then `PFML_LIVE=1 python -m unittest discover -s tests -p
test_live_playlists.py -v` checks the lookups work against the real
services; it only reads. If the script ever says a sign-in failed, run
`connect_accounts.py` for that service again.

**Database:** `supabase/migrations/2026-10-19_round_playlists.sql` adds
the columns (`position`, `title`, `artist`, `spotify_match`,
`youtube_match` on submissions; the two playlist ids and when they were
built on rounds). None says who or when anything was submitted, and a test
holds that.

### Stage 3: the round player

A closed round's Submit page has **Play the round**. It plays every track
in the list's order, top to bottom (the round's shuffle, or the reader's
own after Shuffle), each in its own
service's official player, moving on by itself across Spotify, YouTube and
SoundCloud. There are Previous, Pause and Next buttons, and tapping a
track in the list plays the round from there. Once the playlists step has
found copies, a picker plays YouTube (or Spotify) copies where there are
any: the way to hear full tracks without being signed in to Spotify in the
browser, which otherwise gives 30-second previews. The choice is kept in
that browser only.

`site/player.js` drives each service through its own API, loaded only
when someone presses Play: Spotify's iFrame API (EmbedController;
`playback_update` carries the position, length and which track it's
about), YouTube's IFrame API on the nocookie host (the ENDED state), and
SoundCloud's Widget API (FINISH). A service's player is kept from track to
track while the service stays the same, since a player that's already
playing is likeliest to be allowed to start the next. Only one plays at a
time. A track that can't play (removed, not embeddable) is noted and
skipped. If a track hasn't started 6 seconds after the last one ended (12
after a button press), a full-size **Tap to play next** button covers the
player, for browsers that won't start one without a tap; Spotify's docs
say Safari is one.

**For a screen that's on.** It stops when a phone locks; the playlists
are for that, and the page says so.

**Measured 2026-10-19, in Chromium with real embeds** (a 19-second YouTube
video, a Spotify track as its 30-second preview, a SoundCloud track):
- One real click started it, and each track moved on to the next by
  itself: YouTube ended at 0:20 and Spotify started, Spotify's preview
  ended and SoundCloud started.
- Pause/resume, previous, next, the YouTube-copies picker (it replays
  the current track from YouTube), jumping from the list, and the end of
  the round ("That's the whole round.") all worked.
- A video id that doesn't exist was reported and skipped.
- The tap button was checked by making YouTube refuse to start: it
  appeared and covered the player. A real autoplay block couldn't be
  produced here, since Chromium had already let the site play sound.
- Phone width (375px): fits, nothing scrolls sideways.
- **Not measured:** Safari on an iPhone, where a tap per track may be
  needed; the button is there for exactly that.

### Listening on the round page

Asked for 2026-10-26. A closed round's listening (its playlists, its
track list and the round player) used to be on the Submit page, only until
the next round opened. It moved to the round's own page, where it stays for
good (`site/listen.js`, drawn into the round page's `rpListen` section):
- **`round?site=<site round id>`** reaches a site round from the moment
  submissions close. It shows the round's stats page once the round is in
  the stats. Until then it's a short page of its own (`renderSiteRoundPage`):
  the name, the prompt and where the round is up to.
- **The round's stats page** (`round?s=…&r=…`) shows the same listening
  section when that round was also run on the site.
- **The order inside it:** "Play the round here: tap any track below…",
  then the player, Shuffle and the list, and last the apps' playlists under
  "Prefer an app?" with Open in Spotify / Open in YouTube. The playlists
  came first until 2026-10-26, when the user saw their buttons read as the
  way to listen and send people off the site. The note no longer promises
  anything about a locked phone (the user's call).
- **Folded under the results** (asked 2026-11-01). On Round 7's stats
  page, the player and the 19-track list came before the results and
  pushed them a long way down. Now, wherever the round's results are on
  the same page, the section starts folded (`opts.fold` in `render`).
  - **What shows when folded:** a bar like Results by round's, with "Listen", the
    round's length, and Show / Hide.
  - **When it stays open:** a round still voting, since the ballot is in the
    list, and a `round?site=` page before the round is in the stats.
  - **The player when folded:** a phone's ready-made YouTube player is already
    hidden until something plays ("Measured on an iPhone", below), so folding
    changes nothing for it.
- **Before submissions close** it says the tracks show once they close,
  and asks the database for nothing.
- **The Submit page** shows "Listen to this round", linking to
  `round?site=`, once its round closes. It keeps the form, Who's in, and
  for a round voted on the site the ballot and the results. It no longer
  loads `player.js`.

**The round's total length** (asked 2026-10-26) heads the listening
section, as "19 tracks · 1 hr 42 min" (`totalText`). It adds up the
lengths saved with the playlists. When some tracks have none it says
"at least", and before the playlists are built it shows only the count.

**Home's banner** (asked 2026-10-26). A Music League round never votes on
the site, so once it closed, Home's banner used to go blank, and the only
way to its listening page was the Submit page.
- **Now:** with no round open and none voting, the banner shows the latest
  round that has closed (`listenBanner` in `app.js`), until the next round
  opens. It says "Submissions closed", or "Playlist ready" once the
  playlists are built, and links to `round?site=<id>`.
- **Until its results are in** (asked 2026-11-01). Round 7 took its
  tracks on the site, but voted in Music League, and Round 8 went back to
  the Music League app altogether. So Round 7 stayed on Home after its
  results were published, with no site round coming to replace it. Now the
  banner goes once the round is in the stats.
  - **How it tells** (`inStats`): the same match as `PFMLListen.statsIndex`,
    the same id first, then "Round N" of its season for a round voted in
    Music League.
  - **What it reads:** `lookup.json`, which every page loads anyway for the
    inbox. The ~1MB season file would be too much for a banner.
- **What wins the spot:** an open round first, then a round voting on the
  site, then this.
- **Checked in a browser** in each state, at 375 too.

**Each track's details** (asked 2026-10-26). Each track shows its length,
and its album and year where Spotify knows them, as "3:47 · Album ·
1999", and nothing links off the site from a track.
- **Where they come from:** `round_playlists.py` already looked every track
  up to build the playlists. It now keeps `seconds` (the submitted track's
  own length: Spotify's or the video's) and `album` and `year`, from
  Spotify, for a YouTube or SoundCloud track through its Spotify copy.
- **The database:** `2026-10-26_track_details.sql` adds the three columns
  to `site_submissions`, read through the existing closed-round policy.
- **Before a round's playlists are built** the details aren't known, so
  nothing shows.
- **Measured 2026-10-26** against the real Spotify (`test_live_playlists`):
  a track lookup and a search both bring the album and year ("Never Gonna
  Give You Up": 1987).

**Which stats round a site round is** (`PFMLListen.statsIndex`):
- **A season played on the site:** the same id, since its export keeps the
  site's ids.
- **A round voted in Music League:** the stats keep Music League's own ids,
  so it goes by the round's number. A site round named "Round N…" is the
  season's Nth stats round. That's how Season 3's rounds are named on the
  site from Round 7. A round named otherwise only gets the `?site=` page.

**Measured on an iPhone (2026-10-26),** in Safari and Chrome, signed in to
Spotify in both:
- the page player didn't move on to the next track by itself;
- a tap on a YouTube track in our list didn't start it, so it took a
  second tap on YouTube's own player;
- Spotify tracks played 30-second previews.

iOS lets media start only from a tap inside that player's own frame.
Google's reference says browsers may block `playVideo` and
`loadVideoById` without user interaction. So on an iPhone the round's
playlists are the way to listen, and they come first. The features page
says so.

**Playing in the background on an iPhone: measured, it doesn't**
(2026-10-26, the user's phone):
- with the page closed, nothing can play: the player lives in the page;
- with the screen locked, iOS pauses the video and YouTube stops, and
  YouTube keeps background play for Premium;
- pressing play on the lock screen didn't bring it back;
- full screen, then swiping home for picture-in-picture, didn't keep it
  playing.

Pulling YouTube's audio out to play it ourselves would break YouTube's
terms, so it's not an option. The way to listen in the background is the
round's Spotify playlist in the Spotify app, which plays locked on the
free plan too, or the YouTube playlist in the YouTube app with Premium.

**A phone starts the player on the YouTube copies** (asked the same day;
`readPref` in `player.js`). Spotify's player only previews there, so a
phone (`(hover: none) and (pointer: coarse)`) starts on "YouTube copies
where there is one".
- **The copies:** each Spotify track's YouTube copy is the exact track or
  the closest one. `round_playlists.py` finds it when it builds the
  playlists, and the round's YouTube playlist is the whole round from
  YouTube.
- **Before the playlists are built** there are no copies yet, so a Spotify
  track still previews.
- **A choice made in the picker is kept,** as ever. A computer starts on
  "each track as submitted".
- **One player for the whole round:** with every track on YouTube, the same
  YouTube player plays the whole round. Checked in the browser's phone
  view: track 1, a Spotify submission, played its YouTube copy, and Next
  kept the same player.
- **Measured on the user's iPhone (2026-10-26),** with everything on
  YouTube: only the first track needed an extra tap, on YouTube's own
  player. After that the round played on by itself.

**So that the first tap can be the one on our list,** a phone now gets its
YouTube player ready before anyone taps (`cue`). It's made hidden, with the
first track waiting and not playing. A tap on the list or on Play the
round then calls `loadVideoById` on that player straight away, inside the
tap, with no promise step in between (`load`). iOS starts sound only from
a tap, and a player made after the tap had missed it.
- **Measured on the user's iPhone (2026-10-26), after this shipped:** a tap
  on a track in our list starts it on the first tap, and the round plays
  on by itself from there. So iOS honours a tap on our page for a YouTube
  player that was already made, though not for one made after the tap.
- **If a track hasn't started after 2.5 seconds on a phone,** a line says
  "Tap ▶ on the video to start it. After that the round plays on by
  itself." The big "Tap to play next" cover isn't used there: its play
  can't start YouTube on an iPhone, and it sits over YouTube's own button.
- **Checked in the browser's phone view:** the hidden player was there,
  with track 1 waiting, before any tap. A tap on track 6 in the list played
  it through that same player. A computer makes nothing ahead. The line's
  contrast is 6.1:1 light and 5.8:1 dark.

**Checked in a browser,** with a stand-in sign-in and a local copy of the
real Season 3 stats:
- a site "Round 6" showed Season 3's real 6th round with its listening
  section on top, by `?site=` and by `?s=…&r=…` alike;
- a site "Round 8", not in the stats, got its own page;
- Season 3's Round 5, never run on the site, had no listening section;
- an open round said its tracks show once submissions close, and asked for
  none;
- an unknown id said "Round not found";
- the demo worked;
- the Submit page's Listen link led to the round page;
- play and pause worked from the list at 375 and 1280, in light and dark.

### The track list's play buttons

Asked for 2026-10-26: the list no longer shows each track's submission tag
(A1, B3: members don't need them), and neither does the player's "now
playing" line. A track that won't play is named by its place ("Couldn't
play track 3"). Each track has a play button instead:
- **Tap a track** to play the round from there.
- **Tap the one playing** to pause it, and again to resume.
- **The button shows pause** only while its track is sounding; a paused
  track keeps its outline and shows play.
- **Screen readers** hear "Play" or "Pause" and the track's name.

The player (`player.js`) tells the list when a track starts or stops and
when it's paused (`onTrack(i, paused)`). It reports a pause only when it
changes, since Spotify reports its state many times a second. The list
and the player's own ⏸ button stay in step either way.

Checked in a browser on the listening demo, at 375 and 1280, with real
clicks:
- play from the list;
- pause and resume from the list;
- jump from a YouTube track to a Spotify one;
- pause with the player's own button;
- Shuffle with a track paused.

Contrast is 6.5:1 in light and dark.

### Round demo (/round?demo=1)

Asked for 2026-10-26, to try listening and voting on the site before a
season votes here. **pfml.fun/round?demo=1** is the real round page,
signed in as usual, showing the newest closed round that has its
playlists built (Round 7 when it was made). It uses that round's real
tracks, as if the round voted here with its voting open: "Listen and
vote", the real round page's own code, with the ballot in the track list
(Voting on the site, Voting in the round's list). 19 points, at most 5 on
one track, a comment on any, and the reader's own track marked "Your
track".

The admin, and only the admin, has a **Round demo** link in the initials
menu (`acctDemo` in `account.js`), since the app installed on a phone's
home screen has no address bar.

**History, the same day:**
- **First, a listening demo:** a stand-in round of 10 tracks picked at
  random from Spotify, none a league submission, with a public YouTube
  playlist, "PFML listening demo", made on the user's account. That
  playlist is still on their account, unused.
- **Then a voting demo on the Submit page.**
- **Then this, at the user's call:** the demo became a round page,
  replacing both, first with the ballot as a second list under the
  listening one.
- **Then the two lists became one,** for real rounds too (Voting in the
  round's list).

`site/round-demo.js` does it, and only with `?demo=1` in the address. It
loads after `account.js` and before `voting.js`, `player.js`, `listen.js`
and `app.js`. It names a stand-in round id (`window.PFMLDemo.round`) for
`app.js` to open as if the address said `?site=`; from there it's the real
page's code. Once signed in, it wraps `PFML.api`:
- **`siteRounds`** answers with a copy of the real round under the
  stand-in's id. It's renamed "Demo: Round 7…", marked as voting here,
  with voting closing two days from when the page loads. Its prompt says
  nothing there counts, and the practice ballot saves to the reader's
  account, apart from real votes.
- **Three reads go to the database,** with the real round's id in place
  of the stand-in's: the round's tracks, the reader's own track and who's
  in (`READS`).
- **A sample note:** a round voted in Music League has no notes to show
  while voting, so when none of its tracks has one, the demo puts one on
  its first track, saying it's a sample, to show where a submitter's note
  goes (asked 2026-10-27). It exists only on the page.
- **The practice ballot:** the ballot, its draft (Voting on the site,
  Drafts) and who has voted go to the reader's practice ballot in the
  database, so they follow the reader between phone and computer as a
  real round's do. At first they stayed in the browser, and the user
  found a comment made on the phone missing on the computer
  (2026-10-27). A round voted in Music League can't take a real draft
  or ballot, so the practice ballot has its own table,
  `site_demo_ballots` (`supabase/migrations/2026-10-27_demo_ballots.sql`):
  - one row per member, for the round the demo copies, holding a draft
    and a "submitted" ballot; a demo of a newer round starts afresh;
  - row-level security on, no policies, no API grants;
  - `save_demo_ballot` and `my_demo_ballot` read and write the caller's
    own row only, and never touch `site_votes` or `site_ballot_drafts`;
  - `demo_ballot_problem` takes only what the demo can make (tracks of
    the round, each once, whole points, comments up to 2000 characters);
    the page holds the voting rules.
  The rehearsal is `supabase/checks/2026-10-27_demo_ballots_rehearsal.sql`
  (9 checks), and `tests/test_live_demo_ballots.py` runs the rules against
  the real database.
- **Any other call naming the stand-in** is answered on the page too.

So no vote reaches the database. The database would refuse one anyway:
Round 7 votes in Music League, and `cast_ballot` refuses any round whose
phase isn't "voting". The tracks come from the database when the page
loads, never from the file, since league data never goes in this public
repo. A reader with no track in the round sees "Only players with a track
in this round vote", as they would in a real round.

**Checked:**
- **In a browser,** with a stand-in sign-in that logged every database
  call:
  - with `?demo=1`: the listening section, then the ballot;
  - 19 points given with real clicks, then Save: "1/6 voted";
  - no `castBallot`, `myBallot`, `roundVoters` or stand-in id got
    through, only the three reads with the real round's id;
  - 375 wide with no sideways scroll, in light and dark;
  - `round?site=<the real id>` showed the real round with no ballot.
- **Tests:** `tests/test_round_demo.py`, break-checked in a scratch clone
  (13 breaks, all caught).
- **On real devices** (the user, 2026-10-27): the demo signed in on their
  phone and their computer, with points and comments syncing between the
  two once the practice ballot moved to the database.

## Commissioners

Asked for 2026-10-25: the admin can make any member a **commissioner**, and
commissioners run the league's rounds alongside the admin, who always counts
as one. It's Stage 1 of the commissioner work; Stage 2 is Seasons on the site,
Stage 3 More songs and downvotes, and Stage 4 Commissioner extras (allowed
services, submitter notes, a repeat rule and announcements), all below.

**The Commissioner page** (`/commissioner`, `commissioner.html` and
`commissioner.js`), linked as Commissioner in the initials menu for the
admin and commissioners only. Anyone else who opens it reads "This page is
for the league's commissioners." Since 2026-11-25 it's in tabs, with a Now
tab first (Commissioner tools, below); what's listed here is under More. It
has:

- **The open round, or opening one:** the form the Submit page used to have
  (season, name, description, closing time, and voting's fields once voting
  on the site is on), with Close submissions now. The Submit page keeps a
  link to it for commissioners.
- **Earlier rounds:** each one's name and description can change at any
  time; nothing else about it can from there.
- **Commissioners (the admin only):** every member who has joined, each with
  a switch. The admin's own row has none. A switch moves at once and goes
  back if the save fails.
- **League status (the admin only):** as before (Admin status, above).

**What a commissioner can't do:** choose commissioners, see who has an
invite link waiting, delete a round (the admin can, within limits: Deleting a
round, below), delete other members' replies, or see who submitted which
track (nobody can). The admin promotes someone from the
page, so no player's name goes into this public repo.

**Database** (`supabase/migrations/2026-10-25_commissioner.sql`, the same
block at the end of `schema.sql`):

- **The role:** `members.role` takes `commissioner` too.
  `is_commissioner()` is true for a commissioner or the admin.
- **Rounds:** the insert and update policies on `site_rounds` use
  `is_commissioner()` in place of `is_admin()`; delete stays the admin's.
- **`set_commissioner(player, on)`:** the admin only; refuses the admin's
  own row and anyone who hasn't joined.
- **`site_rounds_times_guard`:** a trigger that holds anyone signed in, the
  admin included, to the deadlines. It refuses:
  - reopening submissions or voting once closed;
  - moving a closed deadline;
  - moving a deadline into the past;
  - opening a round already closed;
  - moving a closed round to another season.
  Closing early takes the database's clock, not the browser's. The SQL Editor
  and scripts (not the `authenticated` role) are left alone, so a mistake
  can still be fixed by hand.

**Checked:**

- **Tests:** `tests/test_commissioner.py`, with each assertion
  break-checked in a scratch clone (31 breaks, all caught).
  `tests/test_live_commissioner.py` checks the live project (read-only).
- **The rehearsal:** `supabase/checks/2026-10-25_commissioner_rehearsal.sql`
  plays the admin and a member as the `authenticated` role, so the policies
  and the guard apply as they do to the page. It said "15 checks held" on
  2026-10-25, the day the migration ran.
- **In a browser:** checked at 375 and 1280, light and dark, against a
  stand-in following the same rules, as the admin, a commissioner and a
  member:
  - renaming an earlier round;
  - saving and closing the open round, then opening one;
  - the switches, including a failed save;
  - the menu link and the Submit page's link;
  - the member's refusal.
  No sideways scroll at 375, and text measured 5.6:1 or more.

## Seasons on the site

Commissioners, stage 2 (asked 2026-10-25). A commissioner sets up a whole
season on the Commissioner page, and it runs on pfml.fun from start to
finish: its rounds open on their own, members submit and vote here, and
the results reach the stats. The user's calls: every such season votes on
pfml.fun; playlists stay manual (`round_playlists.py`, with the user's
go-ahead each time); more songs a round and downvotes came in stage 3
(More songs and downvotes, below).

**Setting one up** (`seasons.js`), in Music League's steps, with Players
before Rounds since 2026-10-29 (DJs and Spectators, below):

| Step | Settings | Defaults |
| --- | --- | --- |
| Details | name, description | "Season N", the next number, never below 4 |
| Songs + Votes | songs a round (1–5), points to give (5–30), most on one song (no limit, 1–10), a penalty for not voting, downvotes (none, 1–10) and most on one song (no limit, 1–5) | 1, 19, 5, yes, none: Season 3's, measured from the exports |
| Timing | Steady, Accelerated or Speedy; days to submit and to vote (1–7 each) | Steady, 2, 5 |
| Players | who's playing, ticked from every player the league has had, each a DJ or a Spectator | the current season's players, all DJs |
| Rounds | each round's theme and description, in order, who wrote its prompt and any roles it changes; the date and time of the first playlist | everyone's season role, nobody named |

- **Fixed rules:** every upvote spent, downvotes optional up to their
  limit, and nobody votes for their own song.
- **Step checks:** each step is checked before Next, and all of them before
  Create, which asks to confirm.
- **The Rounds step** shows the schedule the database will lay out.
- **Enter in a round's name** adds the round.
- **Two of Music League's settings aren't here.** Max players is a cap on
  who can join, and here a commissioner picks the players. A separate
  deadline time is the first playlist's time, kept round to round.

**The schedule.** Round 1's submissions close at the first playlist and
open that many days before (or now, if that's sooner). Each later round
opens when the one before closes voting, takes its days to submit, then
its days to vote. Days count on Eastern time (`site_add_days`), so a
deadline stays at 8 PM across a daylight-saving change.

**Timing**, Music League's three modes:

- **Steady:** every deadline holds.
- **Accelerated:** submissions close as soon as every player who has
  joined the site has a track in, and voting as soon as everyone with a
  track has voted. The next round still opens at its scheduled time.
- **Speedy:** the same, and the rest of the season moves up by the time
  saved, so the next round opens the moment voting closes.
- **How it's done:** `submit_track` (for a new track) and `cast_ballot`
  check, after saving, through `site_round_finish_early`. Closing early
  uses the database's clock.
- **A gap:** a player who hasn't joined the site can't submit, so
  Accelerated and Speedy don't wait for them.

**Running it** (each season's section on the Commissioner page):

- **Rounds:** rename any round. Add one at the end. Move or remove one
  that hasn't opened (↑ ↓ ✕); after a change the rounds that haven't
  opened are laid out again.
- **Settings:** name, description, rules and timing.
  - Rules reach every round whose submissions haven't closed, except
    where a round has its own (Each round's own rules, below).
  - Days to submit and to vote move the rounds that haven't opened.
- **Players:** tick and save; at least 2.
- **The open round:** it's also in the round form above, for moving its
  deadline or closing it early, like any round.

**What members see:**

- **Before a round opens:** the Submit page says when the next one opens.
- **Coming up:** lists the rounds ahead, with their descriptions.
- **Who's in:** "x/N submitted" counts the season's players
  (`PFML.seasonPlayers`), here and on the Home banner.
- **Reminders:** a round is announced when it opens (`opens_at`), and only
  to its players.
- **Voting and results:** Voting on the site, below.

**Season 3 is safe.** A season set up here is Season 4 or later (a check
on the table and in `create_site_season`). The deadline guard refuses,
for anyone signed in:

- adding a round to such a season by hand;
- moving a round into or out of one;
- opening a round by hand that votes here.

The round form's season picker leaves such seasons out and no longer
offers a new season.

**Database** (`supabase/migrations/2026-10-25_seasons.sql`, the same block
at the end of `schema.sql`):

- **Tables:** `site_seasons` (the rules) and `site_season_players`.
  Members read them, with select granted explicitly; only the functions
  write.
- **A new column:** `site_rounds.opens_at`. Rounds made before it opened
  when they were made.
- **Phases:** `site_round_phase` gains `upcoming`.
- **Commissioners call:** `create_site_season`, `update_site_season`,
  `add_site_season_round`, `move_site_season_round`,
  `remove_site_season_round` and `set_site_season_players`.
- **Nobody calls these from outside:** `site_season_reschedule`,
  `site_season_shift`, `site_round_finish_early` and `site_add_days`.
- **Replaced:** `submit_track`, `cast_ballot`, `reminders_claim`,
  `site_rounds_export` (it dates a round by when it opened and names the
  seasons) and the deadline guard. In `schema.sql` the older definitions
  stay above, as the earlier migrations ran them; the last one stands.
  The tests' `function()` helper reads the last.

**The stats.** `publish.py` saves a season's name in its
`site_rounds.json`, and the build calls the season by it
(`build.season_label`). A season appears in the season list once its
first round has finished and been published. Until then the Submit page
calls it by its number.

**Checked:**

- **Tests:** `tests/test_seasons.py`, plus updates to the voting,
  submissions, reminders and stats tests. Each assertion was break-checked
  in a scratch clone (57 breaks, all caught).
- **Live:** `tests/test_live_seasons.py` (read-only).
- **The rehearsal:** `supabase/checks/2026-10-25_seasons_rehearsal.sql`
  plays a whole Accelerated season, a Speedy one and a Steady one as the
  admin and three members. It said "24 checks held" on 2026-10-25, the
  day the migration ran.
- **In a browser,** at 375 and 1280, light and dark, against a stand-in
  following the same rules: every step of setting up, with real clicks and
  typing; Create; the season's section (move, remove, add, a settings save
  that fails and one that works, players); the Submit page as a member,
  with Coming up and "2/5 submitted" from the season's players. No sideways
  scroll at 375; text 5.3:1 or more.
- **Found and fixed in the browser:**
  - Enter in a setup field reloaded the page and lost the setup.
  - The setup opened under the sticky top bar.
  - A long option was cut off at 375.
  - An empty schedule showed as a bar.
  - The chosen timing mode was hard to see in dark mode.
  - A season's section closed after a move.

## More songs and downvotes

Commissioners, stage 3 (asked 2026-10-25, the user's call: build both). A
season set up on the site chooses how many songs each player sends a round
(1 to 5) and how many downvotes each voter may give (none, or up to 20, with
a cap on one song). Every round that already exists keeps 1 song and no
downvotes.

**The rules, measured from the exports before choosing them (2026-10-25):**

- **No season ever had more than one song from a player in a round.**
- **Season 1 had downvotes:** every ballot spent all 16 upvotes, and only
  15 of 316 used downvotes, each time all 5.
- **So:** upvotes are spent in full, downvotes are optional up to the
  limit, and nothing goes on your own tracks.
- **A submitter who didn't vote** (when the round says it costs them) keeps
  only the downvotes their tracks got, as Music League's own penalty does.

**Submitting** (`submit_track`, `withdraw_track`):

- **One song a round:** as before. Sending again swaps it, and the tag stays.
- **More than one:** each goes in until the round's number is reached,
  then "You've sent all 2 of your tracks". The Submit page shows "Your
  tracks", each with its own Remove (by tag), and the picker below reads
  "Your pick, 2 of 2" until all are in.
- **The same track twice** is still refused, yours included.
- **Who's in, the Home banner and Accelerated** all count a player once all
  their songs are in. Who's in shows "1 of 2" beside someone part way.

**Voting** (`cast_ballot` and a new `ballot_problem` with the downvote
rules; the old one stays for the record):

- **Your own tracks:** none of them takes points.
- **Downvotes:** press − below 0 on a track. The bar adds "2 of 3
  downvotes". Save needs every upvote placed, and downvotes within their
  limit.
- **Results:** a downvote shows as −2. A non-voter's track says "only its
  downvotes count", with what voters gave it.
- **A commissioner** can set a round's downvotes in the round form while
  submissions are open.

**When things change:**

- How many songs a round takes can't change once it has opened
  (`site_rounds_voting_fixed`).
- Downvotes freeze with the other voting rules when submissions close.
- A season's change of songs reaches only its rounds that haven't opened
  and are still on the season's (Each round's own rules, below).

**The database** (`supabase/migrations/2026-10-25_more_songs.sql`, the same
block at the end of `schema.sql`):

- **New columns** on `site_seasons` and `site_rounds`: `songs_per_round`,
  `downvotes` and `max_down_per_track`.
- **Constraints changed:** the one-track-per-player rule on
  `site_submission_owners` is dropped, and `site_votes` takes −20 to 100.
  Those rules were written without names, so the migration finds them by
  kind (`pg_constraint`), not by a guessed name: a wrong guess would miss
  silently and leave the old rule in force. They come back named.

**The stats.** The build handles more than one song a round from each
player:

- **Rounds won and podiums:** once a round per player, by their best track.
- **The career's rounds:** rounds played, not tracks.
- **Round finishes:** once a round, by the best track.
- **The taste matrix's chances:** a round with that submitter's tracks.
- **A forfeit:** keeps only its downvotes.

Built from today's exports, every output file was byte-for-byte what it was
before (measured 2026-10-25), since each player sent one song a round.

**Checked:**

- **Tests:** `tests/test_more_songs.py` (the rules, the stats on made-up
  two-song rounds, the pages) and updates to the voting, seasons,
  submissions and stats tests. Each assertion was break-checked in a
  scratch clone (41 breaks, all caught; two got through at first, and the
  tests were tightened).
- **Live:** `tests/test_live_voting.py` runs the new ballot rule's cases in
  the real database.
- **The rehearsal:** `supabase/checks/2026-10-25_more_songs_rehearsal.sql`
  plays a two-song season with downvotes as the admin and two members. It
  said "16 checks held" on 2026-10-25, the day the migration ran.
- **In a browser,** at 375 and 1280, light and dark, against a stand-in:
  - sending two tracks and removing one;
  - who's in, with "1 of 2";
  - the ballot at every limit, saved and reloaded;
  - the results with a downvote and a non-voter;
  - the setup's new fields.
- **Found and fixed in the browser:**
  - the "you can remove one" note showed after the close;
  - a negative score showed a hyphen, not a minus;
  - "Yes, they score 0" wasn't true with downvotes.

## Commissioner extras

Commissioners, stage 4 (asked 2026-10-25). The user's picks from the
suggested extras: allowed services per round, submitter notes, a repeat
rule per round and announcements. **No Daily Double on the site** (the
user's call); Season 3's stays as it is (Daily Double (Season 3), below). Every
season and round that already exists keeps all three services and the
warning it had, so nothing changes for Round 7.

**Allowed services** (`services`, on `site_seasons` and `site_rounds`):
any of Spotify, YouTube and SoundCloud, at least one. The season setup and
the round form have a tick box for each, and a season's change reaches its
rounds that are still taking tracks, unless a round has its own (Each
round's own rules). On the Submit page the buttons for
the others are hidden, a line says "This round takes YouTube tracks only.",
and a pasted link from another service is refused with the same words.
`submit_track` refuses it too.

**The repeat rule** (`repeat_rule`): `off`, `warn` (the default: the
repeat box from Song ideas, as before), `block_song` or `block_artist`.
The user's call for what a block checks: **this round only**, not the
league's history. A blocked track turns the repeat box red, says "This
round doesn't take a song that's already in it. Pick another." and greys
out Send. The database holds it too:

- **`submit_described`** takes the track with its description (song and
  artists, the same fingerprint the repeat check uses), locks the round,
  and compares it with the round's other tracks by `fp_kind`. A song match
  (`track`, `version`, `song`) blocks under either rule; an `artist` match
  blocks only under `block_artist`. Your own track counts against you only
  in a round of more than one song, since a one-song round swaps it.
- **`submit_track` refuses a blocking round** unless `submit_described`
  sent it, through a transaction-local setting
  (`pfml.checked_round`), so no other path skips the check.
- **The description is the browser's word** for what the track is, the
  same as for the warning. A member who lies about it gets past the block;
  the playlists and the stats use the real track. The block is a guard
  against honest repeats, not a lock.

**Submitter notes** (up to 1000 characters), only in rounds voted on the
site. There's a box under the picker, and Edit your note / Add a note on
each of Your tracks while submissions are open (`set_submission_note`, by
tag). The export carries the notes, and the build reads each one as the
submission's Comment, so notes reach the round pages and the translation
check (RUNBOOKS.md, Translations) like Music League's.

**Notes: shown while voting, or only after** (asked 2026-10-25). Each note
has a switch, "Show it to voters while they vote", **off by default**:
- **Off:** the note shows once voting has closed, in the results, with the
  submitter's name.
- **On:** voters also see it with the track on the ballot while they vote,
  without the name. On the round page it sits in the track's row, under
  the title, labelled "From the submitter" (asked 2026-10-27; checked in a
  browser: 7.6:1 or better in light and dark).
- **Your tracks:** each says which ("Voters see it while they vote." or "It
  shows once the results are posted."), and the switch is in the edit box.

The database holds the rule, not the page. A round's tracks
(`site_submissions`) are readable by every member once submissions close,
since they are the ballot, so a note in that table could be read during
voting whatever the page showed. So `2026-10-25_note_toggle.sql` moves the
notes to their own table, `site_submission_notes` (`note`, `in_voting`),
and drops the old column. The table's row rule lets a member read a note
only:
- when its round is `finished`, or
- when it's `in_voting` and its round is `voting`.

Before that nobody reads any, the admin included. The page fetches the
tracks, then the notes it's allowed, and puts each with its track
(`roundSubmissions`). `my_submission` gives the owner their own note and
switch at any time. The rehearsal (`2026-10-25_note_toggle_rehearsal.sql`,
"10 checks held" on 2026-10-25, the day the migration ran) plays a round
through all three phases.

**Announcements** (`site_announcements`): a commissioner writes one on the
Commissioner page (1 to 1000 characters) and can take it down. Members see
the last 7 days' on Home, up to 3, under "From the commissioners". Each is
pushed once to every member with a device who has Announcements on in the
bell (`reminder_settings.announcements`, on by default):
`announcements_claim` marks it sent and returns who to tell, and
`send-reminders` pushes "From <name>". A day-old announcement that was
never pushed isn't pushed late.

**The database** (`supabase/migrations/2026-10-25_extras.sql`, the same
block at the end of `schema.sql`): the columns above, the table (members
read it; writes only through the functions), `submit_described`,
`set_submission_note`, `post_announcement`, `delete_announcement`,
`announcements_claim` (service role only), and new versions of
`submit_track`, `my_submission` (now with the note), the season functions,
the notification switches and `site_rounds_export`.

**Checked:**

- **Tests:** `tests/test_extras.py`, and updates to the seasons, more
  songs, repeats and reminders tests. Each assertion was break-checked in
  a scratch clone (45 breaks, all caught; one got through at first, and
  the test was tightened).
- **Live:** `tests/test_live_extras.py` (strangers refused, only a
  commissioner posts, every live round kept its services and rule).
- **The rehearsal:** `supabase/checks/2026-10-25_extras_rehearsal.sql`
  plays three made-up seasons (YouTube only, block song, block artist) as
  the admin and two members, with notes and an announcement. It said "16
  checks held" on 2026-10-25, the day the migration ran.
- **In a browser,** at 375 and 1280, light and dark, against a stand-in:
  a YouTube-only round, both blocks, notes on the picker, Your tracks, the
  ballot and the results, the setup's and round form's new fields, and
  announcements on the Commissioner page and Home.
- **Found and fixed in the browser:**
  - a refused Spotify link's message was replaced a moment later by the
    checking message;
  - when the repeat data failed to load, the repeat box vanished, block
    and all;
  - the form's own text still offered Spotify in a YouTube-only round.

## Each round's own rules

Asked 2026-11-28: "each round should have properties that are editable like
the season ... Every new round created should default to the season's
settings, but be changeable for that round as well."

**What a round can set for itself:** songs a round, points to give, most on
one song, the penalty for not voting, downvotes and most on one song,
services allowed, the repeat rule, and days to submit and to vote. Timing
(Steady, Accelerated, Speedy) stays the season's: it's how the whole
season's deadlines move, not one round's.

**Where:**

- **Setting up a season:** the Rounds step's Add round has a folded "Rules
  this round", starting as the season's. The list says what each round
  sets for itself, and the summary counts them. The schedule preview lays
  each round out with its own days, as the database does.
- **Add a round at the end:** the same fold. Its rules go in with it
  (`add_site_season_round`'s new `p_rules`), since a round added after the
  season's last vote opens at once and couldn't change its songs after.
- **Edit this round:** the same fold, while the round still takes tracks;
  its songs and days only before it opens (as before:
  `site_rounds_voting_fixed`, `set_site_round_days`). The round's row says
  "Its own rules: ..." while it can still change.

**The rule, the user's words: it defaults to the season's, and what's
changed is the round's.** Nothing records which settings a round "owns".
A round's setting is its own when it differs from the season's, and
`update_site_season` reads the season as it was before the change and
moves only the rounds still matching it. So:

- a round set to 3 downvotes keeps them when the season goes to 2;
- a round on the season's points follows a change of points;
- a round set back to the season's value follows the season again.

A round's most on one song is held to its own points (and its most
downvotes on one song to its downvotes) by `least()`, so a season raising
its most on one song to 12 gives a round with 10 points of its own 10,
never more than it has. The page does the same (`withOwn`).

**What the page sends:** only what differs from the season (`ownRules`),
compared as a member would read it (`ruleWords`: "no limit" is the same
whatever the points), and days only when one is picked. In the setup the
difference is worked out again at Create, so a round whose own value the
season later came to match sends nothing for it.

**The database** (`supabase/migrations/2026-11-28_round_rules.sql`, the
same block near the end of `schema.sql`):

- `update_site_season`, as above.
- `add_site_season_round(p_key, p_name, p_prompt, p_rules jsonb default
  '{}')`: the old three-argument one is dropped, and a call without rules
  still works (the default). Days out of 1 to 14 are refused.
- `create_site_season`: each round's `rules`, and its days lay it out
  (`prev_vote`), the same way `site_season_reschedule` does.

**The stats:** the build takes a season's point budget as the most common
one (`build.point_budget`), so a round with different points still counts
its points as given, and the taste note says the season's number.

**Checked:**

- **Tests:** `tests/test_round_rules.py`, and the season, extras, more
  songs, hidden prompts, roles and commissioner tools tests updated to the
  new code.
- **The rehearsal:** `supabase/checks/2026-11-28_round_rules_rehearsal.sql`
  sets up a season with rounds of their own, edits one, changes the season
  three times and adds rounds with and without rules: "12 checks held" on
  the local Postgres (the schema fresh, and the migration run on top), with
  the seasons, roles, hidden prompts, add person and commissioner tools
  rehearsals still holding.
- **In a browser,** at 1280 and 375, light and dark, against a stand-in
  following the same rules, with real clicks: a round's own rules saved,
  then a season change (the round kept its own and followed the rest); a
  round added at the end with its own points and days; a season set up
  with one round of its own. No sideways scroll at 375; text 5.3:1 or
  more.
- **Found and fixed in the browser:** an open round listed its song count
  as "its own" after the season's changed; it's fixed once a round opens,
  not chosen, so it's left out.

## Commissioner tools

Asked 2026-11-25: good commissioner tools, starting with a pause, and the
whole commissioner process reviewed for phone and desktop. From the
proposal, the user picked everything but season wrap-up and returning a
track. One migration, `supabase/migrations/2026-11-25_commissioner_tools.sql`
(the same block near the end of `schema.sql`), and its rehearsal,
`supabase/checks/2026-11-25_commissioner_tools_rehearsal.sql` (17 checks).
Everything here reaches only seasons set up on the site, never Season 3 or
Round 7.

**The Commissioner page in tabs** (`commissioner.html`): Now (`now.js`),
Seasons (`seasons.js`), Announce, People (the admin only), Log, and More
(the single-round form and Earlier rounds, for rounds played in Music
League, rarely needed now). The open tab is in the address (`#seasons`),
so a reload stays on it. Each renderer still sets its own section's
`hidden` for "has something to show"; the tab hides the rest with
`main[data-tab]` rules in `style.css`. Confirmations happen in the page
(`PFMLAsk` in `now.js`), not the browser's own box, which an iPhone shows
away from what it's asking about.

**The Now tab** shows, per season still running:

- **Needs you:** sit-out asks (Yes, No), prompts a round's winner has sent
  (edit, Approve, or Drop the turn), turns still waiting, a round opening
  within 3 days with no prompt, DJs who haven't joined so can't send a
  track, and (the admin) a closed round's playlists not built yet.
- **The open round:** its phase and deadline, a meter, and who it's still
  waiting on, in chips: still to send (or vote), in, sitting out, not
  joined. `site_round_status()` (commissioners only) gives each player's
  role, joined, how many tracks (never which) and whether they've voted.
- **Buttons:** +1 hour and +1 day (`extend_site_round()`: the deadline it's
  working to and everything after it in the season move together; a day is
  a day on the league's clock), Close now, and Nudge.
- **Nudge** (`nudge_round()`): a push to everyone the round is still
  waiting on (`site_round_waiting()`: DJs short of tracks, or everyone with
  a track and every Spectator who hasn't voted; never anyone sitting out),
  at most once every 6 hours a round. It goes out on the next run of the
  five-minute timer.

**Pausing a season.** Now, at a set time, or once a round's voting
closes; until a set time or until a commissioner resumes it
(`pause_season`, `set_pause_resume`, `resume_season`; one open pause per
season, in `site_season_pauses`). The user's calls (2026-11-25):

- **The clock stops.** When the pause starts, every deadline still ahead
  in the season (a round not open yet, a deadline not passed) moves out by
  the pause in whole days on the league's clock (`site_pause_move`), so
  each keeps its time of day: to the set resume time, or a year when
  there's none yet (`hold_days`). When it ends, they settle at the length
  it really took, rounded up to whole days (`site_days_until`), so the
  round that was open gets back at least the time it had left. Changing
  the resume time while paused settles them again.
- **What stops:** a track can't go in, change or come out, and a ballot
  can't be submitted, by any route: triggers on `site_submissions` and
  `site_votes` (`site_writes_allowed`) refuse anyone signed in, scripts and
  the SQL Editor aside. Reminders hold (`reminders_claim`), Accelerated
  and Speedy don't close early (`site_round_finish_early`), and nobody
  moves a deadline (`site_rounds_times_guard`, `extend_site_round`).
- **What still works:** drafts, comments, reactions and the voters' lounge.
- **Starting and ending** post an announcement to the season's players,
  from whoever set the pause.
- **The timer:** `site_pause_tick()`, every minute (`pg_cron` job
  `pfml-pauses`, scheduled by the migration), starts a pause whose time has
  come (time stops at its set moment, or at the moment that round's voting
  closed), ends one due to end, and hands out prompt turns. A pause whose
  time has come counts as on even before the timer runs
  (`site_season_paused`), so nothing slips in during that minute. To stop
  the timer: `select cron.unschedule('pfml-pauses');`
- **Members see** a strip under the top bar on every page (`account.js`,
  `site_pauses()`), and `PFML.pauseNote()` in place of a round's countdown
  on Home, the Submit page, the round page and the ballot. The Submit page
  shows no form while paused.

**Sitting a round out** (`site_round_sitouts`): a player asks on the
Submit page, for the open round or one in Coming up (`ask_sit_out`): a DJ
until submissions close, with no track in, and a Spectator until voting
does. The commissioners get a notification and say yes or no on the Now
tab (`decide_sit_out`; they can also set it without an ask). Once it's yes:
no track (a trigger refuses one), Accelerated and Speedy don't wait on
them, and no reminders or nudges. Sending a track takes back an ask not
yet answered. A player with no track has nothing to lose for not voting,
so the stats need no change.

**A round's own days:** a round not open yet can take its own days to
submit and to vote (`site_rounds.submit_days`, `vote_days`; blank is the
season's), in Edit this round. `site_season_reschedule` lays the season
out with them. The open round uses +1 day instead.

**Prompt rotation** (`site_seasons.prompt_rotation`, a switch in a season's
Settings and the setup's first step): when a round finishes, Round N's
winner (the owners of its top-scoring track by the points that count, more
than one on a tie; nobody when nothing scored) gets the prompt for Round
N+2 in the season's order, if it hasn't opened (`site_prompt_turns`). They
get a notification and write it on Home (`my_prompt_turns`,
`send_prompt_turn`); a commissioner edits and approves it on the Now tab
(`decide_prompt_turn`), which makes it the round's name and prompt and its
writers the round's prompters. Turning rotation on mid-season hands out
nothing for rounds already finished.

**Announcements:** now or at a set time (up to 60 days ahead), to the
whole league or to one season's players, and editable: its words any
time, its time until it goes out (`post_announcement(body, send_at,
season)`, `edit_announcement`). Members see one once its time comes, and a
season's only if they play in it (the table's policy); Home dates it from
its send time. Commissioners see them all.

**Notifications to one member** (`site_push_notices`): nudges, sit-out
answers and asks, and prompt turns. `announcements_claim` hands them to
`send-reminders` with the announcements, so the Edge Function needed no
change. A nudge to send respects the member's New round switch, a nudge to
vote their Voting switch, the rest their Announcements switch.

**Invite links from the page:** in League status, the admin's Make a link
(`create_invite()`, the admin only) makes a player's link, or returns their
unused one, with Copy and Share. The log says a link was made, never the
link.

**The activity log** (`site_activity`, read through `site_activity_list()`,
commissioners only): pauses, deadlines moved, nudges, sit-out answers,
prompt approvals, invite links, and, through triggers, rounds and seasons
added, changed or removed, players and roles, commissioners chosen and
announcements. Changes the site makes on its own (an early close, a pause
moving deadlines, a season laying out its rounds) mark the transaction
quiet (`site_quiet()`), so they don't flood it. The Log tab shows 50 at a
time.

**The season setup is kept as it goes:** `seasons.js` saves it to the
device (`pfml.seasonDraft`) on every step and change, so a reload, or a
phone dropping the tab, loses nothing. Seasons offers Pick up where you
left off; it's dropped once the season is created or the setup stopped.

**Checked:**

- **The SQL** ran on a local Postgres (`pgserver`, outside the repo) with
  Supabase's `auth`, `cron` and `storage` stubbed: `schema.sql` loads
  whole, the migration runs twice cleanly, and the rehearsal passes. Six
  breaks to the SQL each made it fail. Every earlier rehearsal that passes
  on today's schema still passes (the 2026-10-25 to 10-27 ones were written
  for the schema of their day, and later migrations changed what they test).
- **Tests:** `tests/test_commissioner_tools.py`, 15 breaks in a scratch
  clone with a passing baseline, all caught. `tests/test_live_commissioner_tools.py`
  checks the live functions are there and turn strangers away (read-only).
- **In a browser:** a stubbed copy at 375px and 1280px, light and dark,
  with real clicks: pausing (the in-page ask, then the paused card) and
  resuming, the strip, the Submit page's line and sit-out ask, the prompt
  card on Home, a scheduled announcement kept off Home, every tab, invite
  links, a round's days, and the setup surviving a reload. No sideways
  scroll; contrast at least 5.29.

## The live room

Asked 2026-11-25: a page at `/tt` that works like turntable.fm did, with
one room. Members take turns DJing a track each, live, from YouTube or
SoundCloud; everyone there hears it at the same moment. The user's calls:
members only, Awesome and Lame, no limit on DJs, a played track to the
bottom of its DJ's queue, initials for avatars, and **Lames never skip a
track: only the DJ playing it, the admin or a commissioner can**. It's the
mechanic, in PFML's own look; nothing of turntable.fm's name or artwork.

**The page** (`tt.html`, `tt.js`; Live room in the menu under the
initials):

- **The stage:** the player, what's playing and who's playing it, a
  progress bar, Awesome and Lame (never on your own track), Skip for who
  may, and Tune in, Volume and Tune out.
- **On the decks:** the DJs in turn order, the one playing marked, with
  Step up to DJ (once your queue has a track) or Step down. A track of
  yours that's playing plays on after you step down. The admin and
  commissioners get a ✕ to take someone off.
- **The crowd:** everyone else who's here. An Awesome sets its giver's
  avatar bobbing (still, with a ring, for reduced motion).
- **Chat:** the last 200 messages on coming in, 280 characters each, 20 a
  minute at most. Its writer or the admin can remove one; it's marked
  removed, never deleted.
- **Your music:** Library, Queue and Add a track. The library is every
  track you've saved, A to Z, and only Delete (which asks on the button,
  once) takes one out. The queue is the ones from it you'll play, top
  first (up, down, Top, Remove from queue). Queuing and unqueuing leave
  the library alone, and a track gets into the queue only from the
  library (the user's call, 2026-11-25: adding to the library comes
  first). Add a track searches YouTube (the same `search-tracks` function
  as the Submit page), or reads a pasted YouTube or SoundCloud link (the
  service's oEmbed, like the Submit page), and adds it to the library; a
  result already there can be queued from the same row. A library holds
  500 tracks. In the database a queued track is a library track with a
  place (`queue_pos`), so it never needed two copies.
- **Recently played:** the last 20, with Save.

**The database is the room** (`supabase/migrations/2026-11-25_live_room.sql`,
the same block near the end of `schema.sql`). Seven tables, all closed to
the API but one row:

- `room_tracks`: each member's library; `queue_pos` puts a track in their
  queue.
- `room_djs`: who's on the decks, `seq` in the order they stepped up.
- `room_plays`: every track played, the one playing included, with its
  own copy of the track.
- `room_state`: the one row. `play_id` is what's playing, `last_seq` the
  turn that played last, `version` goes up whenever anything members see
  changes, `chat_epoch` when a message is removed.
- `room_presence`, `room_votes`, `room_messages`.

**How it runs.** No timer. Every page calls `room_here()` every 20
seconds, and at once when the room changes or the playing track's time is
up. It marks the caller present, moves the room along (`room_advance`: a
track whose time is up ends and the next DJ's starts; anyone silent for
90 seconds has left the crowd and the decks), and returns everything the
page shows, with the database's own time. The next turn
(`room_start_next`) is the DJ with the next `seq` after the last one that
played, wrapping round; their top queued track starts, and moves to the
bottom of their queue. A DJ whose turn comes with an empty queue is off
the decks. With nobody left, the room goes quiet. A room nobody is in
just waits: the next person in finds stale DJs dropped.

**Hearing about changes:** `room_state` is in the `supabase_realtime`
publication, and it's the one table members can select, so a page
subscribed to its updates (`roomWatch` in `auth.js`) hears that
something changed and asks again. It's the site's only use of Supabase
Realtime. While that isn't connected, the page asks every 4 seconds
instead, so the room works without it.

**Staying in sync.** `room_here()` returns `now` on the database's
clock; the page takes the difference from its own (halfway through the
round trip) and works out how far into the track the room is. Its player
is told to play from there, and every 5 seconds a player more than 3
seconds out is moved back. Both players are made once and kept, since a
player that has already started is the likeliest to be allowed to start
the next track. YouTube plays without its own controls, so nobody
scrubs away from the room; a tap on the video pauses it, and the page
then offers "Tap to hear the room".

**Sound needs a tap.** Nothing plays until Tune in: browsers refuse
sound that no tap asked for. A player made before the tap only cues its
track, because an iPhone starts sound only inside a tap and only in a
player that already exists (measured for the round player, 2026-10-26).
If a track should be playing and isn't after 4.5 seconds, the button
comes back, and a phone is told to tap the video itself.

**A track's length.** A YouTube search result comes with its length. A
pasted link doesn't, so the track plays with its length unknown (the
database allows it 10 minutes) until the DJ's own player has it loaded
and reports it (`room_set_length`: once, from the DJ's page, or anyone's
when the DJ has gone). Their library remembers it.

**A track that won't play:** YouTube says so when a video is gone or its
owner doesn't let other sites play it. The page says "This track won't
play here", and if it's the DJ's own page, skips it.

**Skipping** (`room_skip`): the DJ whose track it is, the admin or a
commissioner. `room_vote` touches nothing but the vote. A commissioner
skipping someone else's track, taking someone off the decks, or the admin
removing someone else's message, goes in the activity log.

**Not built:** more than one room, DJ points, avatars beyond initials, a
notification when someone starts DJing (Home shows it instead: Live now
on Home, below), and Spotify (its player needs
each listener signed in to Spotify, and plays previews on a phone).

**Checked:**

- **The SQL** on the local Postgres: the migration runs twice cleanly and
  the rehearsal (`supabase/checks/2026-11-25_live_room_rehearsal.sql`, 14
  checks) passes: turns in order, one track each, the played track to the
  bottom, who can and can't skip, votes, a measured length, 90 seconds of
  silence, the chat's history and removal, and that nobody reads the
  tables.
- **Tests:** `tests/test_room.py`, break-checked in a scratch clone;
  `tests/test_live_room.py` for the live functions (read-only).
- **In a browser,** a stubbed copy following the database's rules, with
  real YouTube and SoundCloud players (2026-11-25): after Tune in the
  YouTube player sat 0.1 to 0.4 seconds from the room's clock and the
  SoundCloud one 0.2, joining mid-track with the device's clock set two
  minutes out. The next DJ's track started with no second tap, on the same
  service and across a change of service. Pausing the video brought back
  "Tap to hear the room", and tapping it rejoined at the room's second.
  Chat (HTML shown as text), votes, skip, queue order, a pasted link and
  the member's view (no Skip, no ✕) worked with real clicks. No sideways
  scroll at 375px or 1280px; contrast at least 5.29 in light and dark.
- **Not checked:** how it looks (the browser pane was hidden that day, so
  layout was measured, not seen); Realtime on the live project, which
  needs a signed-in member; any phone; SoundCloud on an iPhone.

### Live now on Home

Asked 2026-11-26, and made small the same day: a pill, the first thing
on Home (What's new moved to the initials menu the same day). The
user's calls: collapsed, small, expandable, and saying so when
nothing's on.

- **Playing:** a dark pill with a pulsing lime dot, "Live now: <track> ·
  <DJ>", cut short with an ellipsis rather than wrapping. A tap opens the
  card below it, the whole row wide: what's playing (YouTube's thumbnail,
  or ♫ for SoundCloud), who's playing it, a progress bar on the
  database's clock, Awesome and Lame as counts, who's up next in turn
  order, the crowd's initials (twelve, then "+N") with how many are
  there, and Listen live into `/tt`. Closed until opened; open or closed
  is remembered on that phone or computer (`pfml.liveOpen`).
- **Nothing playing:** a plain pill, "Live room: nothing playing now →",
  into the room.
- **No answer** (the function missing, or the network): no pill.

**Looking isn't being there.** `room_here()` marks its caller present,
so Home can't use it. `room_peek()`
(`supabase/migrations/2026-11-26_room_peek.sql`) is read only: members
only, `stable`, and it moves nothing along. Since nobody's page may have
moved the room on lately, it leaves out what `room_advance` would clear:
anyone silent for 90 seconds (off the decks and out of the crowd), a
track whose time is up, and a room nobody's in at all. Its rehearsal is
`supabase/checks/2026-11-26_room_peek_rehearsal.sql` (7 checks).

**How often.** Home asks on load, then every 30 seconds while the page
is in view, not at all while it's hidden, and again as soon as it's back.
As the track's time runs out it asks again 5 seconds later, and once
more 5 seconds after that if the next track hadn't started yet, so the
pill doesn't say nothing's playing for half a minute between tracks. No Realtime: the
room's one channel stays the room page's.

**Checked:** the SQL on the local Postgres (2026-11-26): the rehearsal
passes, and nine breaks of `room_peek` (looking puts you in the room,
looking moves it on, a finished track shows, an empty room shows, the
gone stay on the decks or in the crowd, no vote count, non-members, a
stranger) each made it fail. `tests/test_room.py` (LiveNowOnHome),
break-checked. In a browser on a stubbed copy, at 375px and 800px, light
and dark: no sideways scroll with a long title, a big crowd, SoundCloud,
a track of unknown length, nobody next; no card for nothing playing or a
missing function; a fresh look as a track ends; contrast at least 9 in
dark. The pill, the same day: one 37px line at 375px and 1280px, a long
title cut short at 440px (beside What's new on a wide screen, until
that moved to the menu);
opening it with a real click leaves the pill where it was and puts the
card on its own line; open or closed survives a reload; the quiet
pill's text is at least 6.76 against its background in dark. Not
checked: how either pill looks on a real phone.

## Secret Santa

Asked 2026-11-28, for Season 3's Round 13: each player is secretly given
another, to pick a song they think that person would like. The round itself
is on Music League; the site draws, tells each player who they have, and
reveals who had whom after voting. The user's calls that day:

- **One loop** through everyone: nobody draws themselves, and no two just
  swap.
- **Sealed:** the commissioners and the admin never see a pair, so it's
  drawn and sealed outside the database, by an Edge Function, with a key
  only it holds.
- **Told** in the inbox, by push and by email, but **the name only on the
  site**, after sign-in.
- **A gift note** (added the same day): the inbox note, the push, the
  email and the Home card all ask each player, when they submit, to leave
  a comment. Changed 2026-11-30, before the real draw: in the comments
  shown before voting, say only "A gift for ____." and nothing more (it
  had been a comment hidden until after voting, saying who they had and
  why). The notices leave the name blank, since none of them may carry
  it. The user's first wording also said a missing comment could be found
  on pfml.fun once the playlist was out; the site can't show that (it gets
  a Music League round only once voting is over), so it was dropped.
- **Told as a drawing** (2026-11-30): the reader is the one giving, so
  nothing opens "Your Secret Santa for ...", which reads as the one giving
  to them. The email's subject is "Secret Santa Drawing for PFML Round 13"
  and its first line "Names have been drawn for Round 13."; the inbox note
  and push open the same way; Home's card is headed "Secret Santa Drawing
  · Round 13". After a take-out: "There's been a change to the Secret
  Santa drawing for Round 13."
- **Throwing a draw away takes that draw's notes only** (2026-11-30).
  `santa_wipe` used to find a draw's inbox notes by how they open, which
  is by the draw's label, and two draws can share a label: a dry run named
  "Round 13", thrown away after the real Round 13 draw, would have taken
  the real draw's note out of every giver's inbox. (Never the pairs: those
  always went by the draw's id, so nobody's giftee was at risk.) Found by
  the review, before it happened; on the local Postgres, with the schema
  as it was, it took 4 of the real draw's 4 notes. Now each note carries
  its draw (`member_messages.draw_id`, deleted with the draw), and the
  wipe deletes one draw by id and nothing by label. So how a note opens no
  longer matters to it, and any new function that writes a Secret Santa
  note has to set `draw_id` (a test counts the writes).
  The migration places the notes that were already there, and deletes
  none: a draw's own note by the instant it shares with its draw (both are
  written in one transaction, so their timestamps match to the
  microsecond, which tells two draws of one label apart); a later note,
  from a take-out, only where a single draw could be its. A note it can't
  place keeps no draw, and stays in its inbox whatever is thrown away. It
  ends by showing three counts: draws, notes with their draw, notes left
  alone.
- **A dry run first** that tells only the admin, then thrown away, then the
  real draw.
- **Revealed after voting**, by the admin.
- The first real draw is among **Round 11's 19 players** (all linked
  members, checked 2026-11-28).

**What's sealed, and from whom.** `santa_pairs` holds, for each giver, a
box: base64 of AES-GCM's iv and ciphertext of the giftee's player id,
bound to the draw and the giver (as additional data), so a box copied to
another row or draw won't open. The key, `SANTA_KEY` (32 random bytes,
base64), is an Edge Function secret: it was put on the user's clipboard
for pasting into Supabase, never printed or written down. So:

- members, commissioners and the admin, signed in: no grant or policy on
  the tables, and no function that hands a box to a signed-in caller. The
  admin's list (`santa_draws_list`) says how many, never who.
- the project's owner in the SQL Editor sees only boxes. Opening one would
  take deliberately writing code with the key, which nobody has a copy of.
  That's as far as it goes: whoever owns the project could deploy such
  code. Honour system past that point, said plainly to the user.
- Claude: no script reads `santa_pairs`, and nothing ever prints a pair
  (the dry run on the local Postgres used made-up accounts).
- email and push never carry the name. Resend keeps a copy of every email,
  which its account holder can read, and a push's words pass through the
  phone's push service.

**The pieces:**

- `supabase/migrations/2026-11-28_secret_santa.sql` (the same block in
  `schema.sql`): `santa_draws`, `santa_pairs`, `member_messages` (notes in
  a member's inbox from the site itself), and the functions. The ones the
  Edge Function calls with the secret key (`santa_members`, `santa_save`,
  `santa_emails`, `santa_emails_for`, `santa_box`, `santa_boxes`,
  `santa_take_out`) are
  granted to `service_role` only; the pages call `santa_status`,
  `santa_draws_list`, `santa_reveal`, `santa_wipe` and `my_messages`.
  Its push is a `site_push_notices` kind, `santa`, so `send-reminders`
  needed no change. Rehearsal:
  `supabase/checks/2026-11-28_secret_santa_rehearsal.sql` (16 checks; it
  counts only its own `rehearsal-` draws, since the league's real ones are
  there too and the members it plays give in them: as first written it
  would have failed on the live database once a real draw existed).
  Follow-ups for the live database, each run after the first:
  `2026-11-28_secret_santa_email_type.sql` and
  `2026-11-28_secret_santa_gift_note.sql`, then
  `2026-11-30_secret_santa_gift_comment.sql`, then
  `2026-11-30_secret_santa_drawing_wording.sql`, then
  `2026-11-30_secret_santa_email_again.sql`, then
  `2026-11-30_secret_santa_wipe_by_draw.sql`.
- `supabase/functions/santa/index.ts`: `draw` (admin), `mine`, `reveal`,
  `takeout` (admin), `email` (admin, Email again, below). Members only (it asks `is_member()` with the
  caller's own sign-in), the admin's actions checked with `is_admin()`.
  Its core (the loop, sealing and unsealing) is plain JavaScript between
  two marked lines, so the same code runs in a browser: there's no Deno
  here.
- Home (`app.js` `renderSanta`): "Your giftee: …", linking to their
  profile, inside the round's own tile (asked 2026-11-30), with nothing
  else, since the round's prompt says what to do; a dry run says so. A
  draw labelled "Round N" goes in Round N's tile (`data-round` on each
  tile, and `homeTilesReady` so it waits for them); a draw with any other
  label, or whose round has no tile, keeps a card of its own in the
  `#santa` section, the same line. After the reveal, the whole loop for 14
  days, in that section. The inbox note links to `#santa`, which scrolls to
  the tile or the card. It asks the Edge Function only when `santa_status`
  says there's something to unseal.
- The inbox (`account.js`) takes `my_messages()` beside reactions and
  replies; a note links only to a page of the site.
- The Commissioner page, People tab, the admin only (`santa-admin.js`):
  Draw (which round it's for; who's in: everyone who played a round, from
  the season's data; Dry run, on by default), and for each draw Reveal,
  Take someone out, Throw away, and Email again. Each asks in the page
  first.

**Email in one batch, and Email again** (2026-11-30). Round 13's real draw
emailed its 19 players one request at a time, and Resend refused 9 with
429: its default limit is 10 requests a second (its docs, read
2026-11-30), and exactly the first 10 went. The inbox note, the push and
Home weren't affected. Now `sendEmails` sends a draw's emails through
Resend's batch call (`POST /emails/batch`, up to 100 a request, one email
per address so nobody sees anyone else's), a 429 waits as long as
`retry-after` says (at most 5 seconds) and tries twice more, and nothing
else tries again, so a refused batch is the only thing ever resent and
nobody gets two. Run in a browser against a fake Resend, the same code:
19 went in one request; a 429 then a success sent all 19 once, a second
apart; three 429s gave up; a 500 didn't retry; 250 went as 100, 100 and
50.

**Email again** is for a draw whose emails didn't all go: the admin ticks
who missed theirs (from Resend's own list of what it delivered), and only
those players get the same email again. The user's call: they pick, so
nobody gets two. Nobody is ticked to start, it asks first with the
number, the ticks clear once it's sent, and `santa_emails_for` gives the
function only the picked players who give in that draw, while it isn't
revealed, and for a dry run only the admin.

**Taking someone out:** whoever had them takes their giftee, sealed afresh,
and is told it changed (inbox, push, email; for a dry run only if that's
the admin). Nobody else's changes, and the loop stays whole. Not below 3
players, and not once revealed.

**Email** goes through Resend from `mail.pfml.fun` (set up 2026-11-28: DKIM
TXT `resend._domainkey.mail`, CNAMEs `send.mail` and `rsend.mail`, and
`_dmarc` on the root; Resend now uses those CNAMEs where its own Namecheap
guide still shows an MX). The Edge Function secrets are `RESEND_API_KEY`
and `EMAIL_FROM` (`PFML <hello@mail.pfml.fun>`), general for any later
email. **Never add `REMINDERS_FROM`:** every member's reminder emails are on
by default (`reminder_settings.email_on`), and `send-reminders` starts
emailing everyone once it finds both that and `RESEND_API_KEY`. Turning
reminder emails on later means pointing it at `EMAIL_FROM` on purpose,
with its own switch and the privacy page.

**Setup, in this order** (the daily security check calls every function
in `schema.sql` and every Edge Function as a stranger, so code mustn't go
out before they exist):

1. Run the migration, then the rehearsal ("15 checks held").
2. `SANTA_KEY`: generated with OpenSSL straight onto the clipboard, pasted
   into Edge Functions → Secrets. Changing it later means no box opens:
   draw again.
3. Deploy the `santa` function from the dashboard: Edge Functions, Deploy
   a new function, Via Editor, named exactly `santa`, the code in
   `supabase/functions/santa/index.ts`. Then in its settings turn **Verify
   JWT off**, as for the others: it checks membership itself, and the
   gateway's own check can reject sign-ins made with the newer signing keys.
4. Push the site.
5. The dry run: the admin draws Round 13 among Round 11's players with Dry
   run on. Only the admin gets the email, the inbox note and the push, and
   sees "You're picking a song for …" on Home. Throw it away.
6. The real draw, with Dry run off: everyone in it is told at once. Then
   the features page's What's new line goes in, with `FEATURES_UPDATED`:
   held back until then on the user's call (2026-11-28), so the dot on
   everyone's initials doesn't give it away early.
7. After Round 13's voting, Reveal.

**Checked (2026-11-28):**

- **The SQL** on the local Postgres: schema and migration load, the
  rehearsal passes, and 16 breaks (a member drawing, a dry run telling or
  emailing others, someone else's dry run boxes, a draw showing to those
  not in it, everyone's messages, a member listing or revealing, a
  revealed draw changing, take-outs telling nobody or the wrong person, a
  wipe leaving notes, the pairs readable, a member opening the boxes, a
  stranger asking) were each caught.
- **The core** in a browser, the same code: 2,000 draws of 19 were each
  one loop with no self and no swap; one player's giftee spread evenly
  over the other 18 (94 to 132 of 2,000); `randomBelow(7)` even; a box
  opens only with its key, draw and giver; the same giftee seals
  differently each time; a short or missing key is refused.
- **Tests:** `tests/test_santa.py`, break-checked;
  `tests/test_live_santa.py` (read-only) for the live functions.
- **The pages** on a stubbed copy at 375px and 1280px, light and dark,
  with real clicks: Home's card (yours, a dry run, one that won't open, the
  reveal, nothing), the inbox note and its link, and the admin's Draw,
  Take out, Reveal and Throw away; a commissioner gets no box. Contrast at
  least 5.29 in dark.
- **Not checked yet:** the real Edge Function (no Deno here: it runs for
  the first time when deployed, which is what the dry run is for), a real
  email arriving, a real push.
- **Throwing a draw away, by its id (2026-11-30),** on the local Postgres:
  the bug reproduced on the schema as it was; the migration run on a
  database with a history like the live one's (two draws sharing a label,
  take-outs, notes in the old wording, a note whose draw was gone) linked
  20 of 22 notes and left the two it shouldn't guess, the same when run
  twice; the rehearsal passes on that database and on a fresh one; 10
  breaks of the functions and 6 of the migration's placing were each
  caught, and 17 breaks of the text were each caught by
  `tests/test_santa.py`. Then on the live database, run by the user the
  same day: the migration showed 1 draw, 19 notes with their draw and none
  left alone (the real draw's 19 givers), and the rehearsal passed there,
  16 checks; `tests/test_live_santa.py` passes after it.
- **Caught by the live rehearsal:** Supabase's `auth.users.email` is
  `varchar(255)`, and `santa_take_out` returned it where `text` was
  promised; the local harness had it as `text`, so passed. Fixed with a
  cast (`2026-11-28_secret_santa_email_type.sql`), and the harness now
  makes the column as Supabase does.

## Deleting a round

Asked for 2026-10-25, after four test rounds from 2026-10-18/19 ("Round 7:
Live Tracks" 1 to 4, each open 15 minutes or less) had to be deleted by
hand in the SQL Editor. The user's call: **the admin only**, and only a
round nobody really played.

**On the Commissioner page,** under Earlier rounds, the admin sees "Delete
this round" on each round the database says can go. It asks first ("Its 1
track goes with it. This can't be undone."), and a refusal shows in the
round's own form.

**What can go** (`site_round_delete_problem`, one rule for the list and the
delete). A round qualifies only if:
- it's voted in Music League (a season set up on the site removes its
  rounds under Seasons, before they open);
- its submissions have closed;
- it has no playlists;
- no more than one player sent tracks to it;
- it has no votes on the site.

The "one player" line is what keeps real rounds safe. "Nobody voted on it"
alone wouldn't do it: a Music League round is never voted on the site, so
the real Round 7 would qualify between its close and its playlists.

**The database** (`supabase/migrations/2026-10-25_delete_round.sql`, the
same block at the end of `schema.sql`):
- **`deletable_site_rounds()`:** the admin's list, with how many tracks each
  round would take with it.
- **`delete_site_round(p_round)`:** locks the round, checks it, deletes it
  (its tracks and anything else tied to it go by `on delete cascade`), and
  returns its name.
- **No direct delete:** the admin's direct delete policy is dropped. It
  would have deleted any round, the real Round 7 too, so these functions
  are the only way now.

**Checked:**
- **Tests:** `tests/test_delete_round.py`. Each assertion was
  break-checked in a scratch clone (19 breaks, all caught; one got
  through at first, and the test was tightened).
- **Live:** `tests/test_live_delete_round.py`. Strangers are refused, the
  secret key isn't the admin, and no round there now qualifies.
- **The rehearsal:** `supabase/checks/2026-10-25_delete_round_rehearsal.sql`,
  "8 checks held" on 2026-10-25, the day the migration ran. It also tries to delete every
  real round and checks they all stay.
- **In a browser,** at 375 and 1280, light and dark, against a stand-in:
  - the admin sees Delete only on the listed rounds;
  - the confirm text;
  - after a delete the list reloads without the round;
  - the database's refusal shows in place;
  - a commissioner sees no Delete, and the list isn't even asked for.

## DJs and Spectators

Asked for 2026-10-29: room for people who only vote. Everyone playing a
season set up on the site is a **DJ** (sends tracks and votes, as before)
or a **Spectator** (votes and comments on every track, with every voter's
powers, and never sends one). The user's calls:

- **The role is set for the season,** in the setup's Players step and on
  the Manage season page's Players form, and **any round can change it**
  when it's made or edited ("Roles this round"). Everyone starts each
  round with their season role.
- **Each round can name who wrote its prompt** ("Prompt by"): any members
  who have joined the site, several when they wrote it together. It shows
  under the prompt on the Submit page and the round page.
- **Later the same day:** points for backing the podium (Spectators'
  podium points, below), then hiding the prompt from Spectators and
  guessing it (Hidden prompts and guesses, below).

**The rules** (`supabase/migrations/2026-10-29_season_roles.sql`, the same
block in `schema.sql`):
- A round outside a season set up on the site, Round 7 and every one
  before it, has no roles: everyone is a DJ there (`site_round_role`).
- A Spectator can't send a track: a trigger on `site_submission_owners`
  refuses it, so no way of submitting gets round it.
- A Spectator votes and saves drafts with no track of their own
  (`cast_ballot`, `save_ballot_draft`), gets the voting reminders, and can
  get into the voters' lounge once they've voted. "A new round is open,
  send your track" goes to DJs only.
- Accelerated and Speedy close submissions once the DJs who've joined are
  in, and voting once everyone with a track and every Spectator who's
  joined has voted.
- A round's roles can change while it still takes tracks, never after; a
  DJ who has sent a track to a round stays a DJ in it; a round needs at
  least 2 DJs, or nobody could vote. A round keeps only the roles that
  differ from the season's (`site_round_roles`), so a later change to the
  season still reaches the rest.
- A change to the season's roles (`set_site_season_roster`) reaches the
  rounds still taking tracks and the ones to come. A round whose
  submissions have closed keeps the roles it had, written into it before
  the change.
- Roles and prompters are readable by every member (`site_round_roster`,
  and the two tables); only the admin and commissioners change them
  (`set_site_round_people`). The old `set_site_season_players` is still in
  the database, unused by the pages; it keeps a kept player's role.

**On the pages:**
- **The setup:** Players comes before Rounds now, so each round starts
  from everyone's season role. Each player has a DJ / Spectator choice;
  each new round has "Prompt by" and "Roles this round", folded, saying
  what they hold ("Prompt by: Ben and Cat", "Roles this round: Cat a
  Spectator").
- **Manage season:** the same on the Players form, on "Add a round at the
  end" and on each round's Edit (roles only while it takes tracks). Each
  round's line says who wrote it and which roles it changes.
- **Submit page:** a Spectator gets "You're a Spectator this round"
  instead of the form. "Who's in" counts the DJs, and lists the
  Spectators apart. Home's banner says the same.
- **Round page:** a Spectator's ballot covers every track, with no "your
  track"; "8/12 voted" counts the Spectators who've joined.
- **The stats:** a Spectator's points count like anyone's; with no track
  they're never in the standings or on the career page
  (`tests/test_season_roles.py` builds one).

**Checked** (2026-10-29), in a browser at 375 and desktop, light and dark,
against a stand-in database following these rules:
- the setup: Players before Rounds, the roster count as roles change, a
  round with one DJ refused, the summary following the first playlist,
  and the season sent with every player's role and only the rounds that
  differ;
- Manage season: a round's prompter and roles saved with real clicks, a
  season with one DJ refused before saving;
- as a Spectator: no submit form, the banner, a ballot over every track
  submitted with real clicks, and "2/4 voted" counting them;
- a member outside the season saw no ballot;
- contrast 5.3:1 or better.

Found and fixed there: `.cm-pick` was already the comment emoji picker's
class, which squeezed the new pickers to 38px (now `.cm-people-pick`);
the folded roles summary read its fields through `.elements`, which a
`<details>` doesn't have; the setup's summary, now on the same step as
the date, didn't follow it; and the "players who don't vote score 0"
line showed to a Spectator.

The rehearsal is `supabase/checks/2026-10-29_season_roles_rehearsal.sql`
(12 checks), and `tests/test_live_season_roles.py` checks the new parts
are there and that a stranger gets nothing.

**Live** since 2026-10-29 (ff5c38d): the user ran the migration and the
rehearsal (12 checks held), `tests/test_live_season_roles.py` passed
against the real database, and the deployed scripts and stylesheet
matched the commit. **Not yet seen:** a real season with Spectators.

### Someone new

Asked for 2026-10-29: room for people who never played in Music League,
such as someone joining only to vote. The players table held only Music
League's competitors (`publish.py` fills it from the exports), so a
newcomer couldn't be picked for a season, or sent an invite.

- **On the Commissioner page:** both player lists (the setup's Players step
  and a season's Players form) end with "Someone new, who hasn't played in
  the league": a name and Add, or Enter. They join the list ticked as a
  Spectator, the usual reason, and changeable. A season's list still needs
  Save players.
- **The database** (`add_player`, migration `2026-10-29_add_person.sql`):
  the admin or a commissioner only; 1 to 60 characters, spaces tidied; no
  two players with one name, case aside, because `invites.py` finds people
  by name. Their id is `site` and 32 hex characters, never mistaken for a
  Music League one. `publish.py` only adds and updates Music League's
  players, so a newcomer stays.
- **Their invite:** `python scripts/invites.py --player "Their Name"`, as
  for anyone; they show among the unlinked players without anything else.

**Checked** (2026-10-29) in a browser at 375, against a stand-in following
`add_player`'s rules: typed with real keys, Enter added the person rather
than saving the season's list; a second "dee newcomer" was refused; Save
players then sent them as a Spectator; the setup's Players step added and
counted one the same way. The rehearsal is
`supabase/checks/2026-10-29_add_person_rehearsal.sql` (5 checks), and
`tests/test_live_add_person.py` checks the function is there and wants a
commissioner. Not on the features page: it's a commissioner's power.

**Live** since 2026-10-29 (c4ca833): the user ran the migration and the
rehearsal (5 checks held), `tests/test_live_add_person.py` passed against
the real database, and the deployed `seasons.js`, `auth.js` and
`style.css` matched the commit. **Not yet seen:** a real newcomer added
and invited.

### Spectators' podium points

Asked for 2026-10-29, like Tastemaker: a Spectator earns points for
backing the round's podium. **Each point they gave a track that finished
1st earns 3, 2nd 2, 3rd 1**, places shared on a tie as the results share
them (two tracks tied for 2nd are both worth 2). A Spectator who didn't
vote earns 0. Only people who were Spectators in that round earn them, so
the DJs' standings and the Spectators' stay apart.

**Why per point**, not "3/2/1 for where your biggest vote finished" (the
first idea), measured on the 743 real ballots in Seasons 1–3 on
2026-10-29: 48% split their biggest vote across two or more tracks
(5-5-5-4 is common on 19 points), so "your biggest vote" was often three
tracks, and any tie rule either rewarded hedging, made fractions or scored
nothing. That rule also left 35% of ballots on 0, at 1.5 a round on
average. Per point there are no ties to settle, nothing to game (the
budget is fixed), and rounds separate people: 10.2 a round on average,
spread 4.2 against 1.3.

**Where it's worked out:**
- **The stats:** `build.py` (`PODIUM_POINTS`, `podium_points`,
  `spectator_standings`) scores each site round from its places and
  votes. The export names each round's Spectators
  (`site_rounds_export`, migration `2026-10-29_spectator_points.sql`);
  `publish.py` keeps the name of a Spectator who didn't vote.
- **The round's results**, before the round is in the stats: `voting.js`
  scores it from the same places as the list above it
  (`PFML.podiumScores` in `account.js`, the same 3/2/1, which a test holds
  to the build's).

**Where it shows:** "Spectators' podium points" under the round's results,
on the round page while it waits for the stats and from the stats after;
and "Spectator Standings" under the season's standings, each Spectator's
points across the rounds and how many rounds they were one in. It's drawn
by `app.js`, not the season template, so the generated season pages
didn't change. The career page can come later.

**Checked** (2026-10-29): `tests/test_spectator_points.py` builds a round
with two Spectators, one tie for 2nd and one Spectator who didn't vote;
in a browser at 375 and desktop, light and dark (contrast 5.9:1 or
better), against a stand-in with the same round: the live results, the
stats round page and the season table all gave the same 12 points. The
rehearsal is `supabase/checks/2026-10-29_spectator_points_rehearsal.sql`
(3 checks).

**Live** since 2026-10-29 (d660e81): the user ran the migration and the
rehearsal (3 checks held), and the deployed scripts and stylesheet
matched the commit. **Not yet seen:** a real round with Spectators.

### Hidden prompts and guesses

Asked for 2026-10-29: a round can hide its prompt, and who wrote it, from
its Spectators until voting closes. They guess the prompt from the
playlist, and pick its writer from the round's DJs. The user's calls:

- **Claude grades each prompt guess, 0 to 5,** when voting closes, and a
  commissioner can change a score. 0 is for a guess nowhere near (or
  blank); 1 means something in it was right.
- **Picking one of the writers is worth 3** (`PROMPTER_POINTS`), so a
  perfect round of guessing (5 + 3) sits near an average round of podium
  points (about 10 on real ballots) and neither swamps the other.
- **A guess locks when its Spectator first submits their ballot.** The
  voters' lounge opens to them then, and DJs there know the prompt.

**Hiding means hiding the name too,** since a round's name is its theme.
For a Spectator in such a round (not the admin or a commissioner, who set
it up), until voting closes:
- the round is "Round 3" with no prompt, on every page (`site_rounds_list()`,
  the only way members read names and prompts now: the table grants every
  other column, and `tests/test_prompt_guesses.py` checks a new column gets
  granted too);
- who wrote it is left out, in the list and in its own table;
- notifications call it "Season 4, Round 3";
- a submitter's note shown while voting is kept back until the close;
- the playlists are titled "PFML · Season 4, Round 3"
  (`round_playlists.py`), since Spectators see them too.

**On the pages:**
- **The setup and Manage season:** "Hide from Spectators until voting
  closes", the prompt (and name) and who wrote it, per round, changeable
  until its submissions close (a trigger holds that).
- **The round page:** a Spectator gets "Guess the prompt" above the list
  while voting is open (`guess.js`): the prompt as they'd guess it (280
  characters) and "Who wrote it?" from the DJs, saved with Save guess,
  shown locked once their ballot is in. Everyone else sees that the
  Spectators are guessing.
- **The results:** "Spectators' points": each Spectator's total, split into
  podium, guess and prompter points, with their guess, who they picked and
  Claude's reason; a commissioner gets a 0-5 control on each guess. The
  stats round page and the season's Spectator Standings add them up the
  same way (`build.py`).

**The grading** is the `grade-guesses` Edge Function
(`supabase/functions/grade-guesses/`). Opening a finished round's page
that has a guess with no score asks it to grade: it checks the caller is a
member, claims the round's unscored guesses with the secret key
(`prompt_guesses_claim`, which hands them out only after voting closes and
holds them 10 minutes against a second call), sends the round's name and
prompt and the guesses' words, never names, to `claude-opus-5-5` in one
request with a fixed rubric and a JSON schema for the answer, and saves the
scores (`prompt_guesses_grade`). A guess is treated as text to score, never
instructions. A declined request falls back to Anthropic's recommended
model (`fallbacks: "default"`). It costs a few cents a round. A guess
still unscored at a publish counts 0, and the build says so.

**Setting it up, in order:**
1. `2026-10-29_hidden_prompts.sql`, then `2026-10-29_hidden_prompts_hotfix.sql`
   at once. The first, run alone (2026-10-29), broke every member's reads:
   a row-level security policy runs with the reader's own rights, and two
   called `site_hides_from()`, which members couldn't run. And the pages
   then on pfml.fun read names and prompts from the table. The hotfix lets
   members run it and gives the two columns back for now. A test now
   checks every function a policy calls is one members can run.
2. The user deploys `grade-guesses` from the Supabase dashboard (Edge
   Functions, name exactly "grade-guesses") and adds the Edge Function
   secret `ANTHROPIC_API_KEY`. The daily security check probes every Edge
   Function in the repo as a stranger, so the code ships only once it's
   deployed.
3. Push the pages, which read rounds through `site_rounds_list()`.
4. `2026-10-29_hidden_prompts_names.sql` takes names and prompts away
   from the table again; then the rehearsal and the live test.

**Checked** (2026-10-29), in a browser at 375 and desktop, light and dark
(contrast 5.6:1 or better), against a stand-in following these rules:
- as a Spectator: "Round 1" and the hidden note; a guess typed and a writer
  picked, then saved; submitting a ballot with real clicks locked it;
- as the admin, once voting had closed: grading asked for once, the total
  6 + 4 + 3 = 13, and a changed score redrawing it as 11;
- the setup and Manage season sending what each round hides.

Found and fixed there: Claude's reason still showed under a score a
commissioner had replaced. The rehearsal is
`supabase/checks/2026-10-29_hidden_prompts_rehearsal.sql` (13 checks), and
`tests/test_live_hidden_prompts.py` checks the parts are there and that a
stranger gets nothing, the Edge Function included.

**Live** since 2026-10-29 (7513c5e), set up in the order above: the
migration, the hotfix, `grade-guesses` deployed with its key, the push,
the names migration once browsers' 10-minute copies of the old pages had
expired, then the rehearsal (13 checks held) and
`tests/test_live_hidden_prompts.py` (5 of 5). Signed in as the user, in
their own Chrome, Home and Round 7's page loaded, and the rounds came
through `site_rounds_list()`, before and after the names migration.
**Not yet seen:** a real grading by Claude, and a real season with a
hidden prompt.

## Voting on the site

The league means to run everything on pfml.fun eventually, with no
Music League app. Voting is the next piece. It was built on 2026-10-25,
switched off, and switched **on** the same day with seasons set up on the
site (Seasons on the site, below): the user's call was that every such
season votes here. The user's calls when it was built:

- **It must never touch Round 7.** A round votes here only if it was
  *opened* that way (`site_rounds.votes_on_site`, default false). The
  `site_rounds_voting_fixed` trigger refuses to change it afterwards, either
  way, so Round 7 and every round before it vote in Music League for good.
  Since seasons, only a season set up on the site opens rounds that vote
  here: the deadline guard refuses a round opened by hand that asks to.
- **Who submitted what is revealed when voting closes**, like Music League.
  Until then a round that votes here is as anonymous as any other, the
  admin included.
- **Season 3's rules, set per round**, measured from the exports
  2026-10-25. Every one of the 115 Season 3 ballots spent exactly 19
  points. No single vote went above 5 in any season. Negatives stopped
  after Season 1. Only players who submitted ever voted. So the defaults
  are 19 points, at most 5 on a track, all of them spent, no negatives,
  only submitters vote (and, since 2026-10-29, a round's Spectators), and
  nobody votes for themselves. A comment can go
  on any track, your own included, with or without points; 0-point
  comments are common in the exports. **A submitter who doesn't vote
  scores 0.** That's the user's call: Music League let the 10 who skipped
  voting in Seasons 2 and 3 keep their points. Since downvotes (stage 3),
  they keep only the downvotes they got, as Music League's own penalty
  does; with none, that's still 0. The admin can change any of
  these when opening a round, and they freeze when submissions close.

**The switch.** `var SITE_VOTING = true;` in `account.js` (`PFML.siteVoting`),
on since seasons set up on the site (2026-10-25). Off, no page showed a
ballot, results or a voting banner, even for a round that votes here. The
test that pinned it off now pins it on, and checks the pages that say what
it changed (the checklist below, done in the same change).

**How a round runs, once it's on.** The admin ticks "Vote on pfml.fun"
when opening a round and sets when voting closes (after submissions) and
the rules. When submissions close, the round's own page, "Listen and
vote", gives each submitter a ballot inside its track list (Voting in the
round's list, below; on the Submit page until 2026-10-26):

- **The ballot:** − and + on every other track, in the row it plays from,
  a running "7 points left" bar that stays in view, and a comment box,
  open and optional, on every track.
- **Saving:** points and comments save on their own as a draft (Drafts,
  below); Save saves at once. Submit works once every point is placed, and
  only a submitted ballot counts. They can change it and Submit again until
  voting closes.
- **Others:** the round's Spectators vote too (DJs and Spectators, below);
  anyone else without a track sees "Only players with a track in this
  round, and its Spectators, vote". Everyone sees "8/12 voted" and who
  still hasn't: who, never how.
- **The banner:** Home's says "Voting is open", with the deadline, and
  whether the reader's ballot is in.
- **The admin:** can move the deadline or close voting early.
- **After voting closes:** the Results, under the round page's list until
  the round is in the stats, show every track's submitter and score,
  ranked, ties sharing a place. Tap a track for each voter's points and
  comment. A non-voter's track shows "Didn't vote, so it scores 0 (voters
  gave it 15)".

### Voting in the round's list

Asked for 2026-10-26: real voting happens on the round page, and in the
round's own list, so a member plays, gives points and comments in one
place, on the track as it plays. Built and tried on the round demo
(`/round?demo=1`), since no round votes here yet.

- **One list:** for a round voting here, `listen.js` asks
  `PFMLVoting.ballot(r, rows, parts)` for the ballot once the plain list is
  drawn, and redraws with it. Each row is the track's play button, then its
  points (− and +, or "Your track"), its gap note and submitter note, and
  its comment, under it. On a phone the points sit under the title, lined
  up with it; beside it from 560px.
- **Shuffle and Original order** move the ballot with the play order,
  since points and comments are kept by track, not by place. The track
  playing stays on top after a Shuffle.
- **Comment boxes are open from the start** (the user's call, 2026-10-27),
  with "Add a comment (optional)" in them: nothing to press before typing.
- **Above the list:** the rules and "8/12 voted". **Below it:** the points
  left, Save and Submit, then where the ballot stands on its own row, in a
  bar that stays in view while scrolling the list. Two rows, because one
  squeezed the text to a sliver at 375 wide (134px tall; 88 now).
- **Without a track in the round** there's no ballot: the line says only
  players with one vote, with who has voted.
- **The way there:** the Submit page's closed-round box says "Listen and
  vote" and links to the round page; Home's voting banner goes there too.
  So do the voting and playlist-ready reminders (`send-reminders`
  `message()`); a new round's still opens the Submit page. That part ships
  only when the user redeploys the function.
- **Checked** in a browser with a stand-in sign-in (2026-10-26): points
  given on the track playing didn't disturb the player; a comment stayed
  open with its text through Shuffle and Original order; a full ballot
  saved with real clicks, "1/6 voted", and no ballot call reached the
  stand-in database; 375 and 884 wide with no sideways scroll; contrast
  5.3:1 or better in dark; a finished site round showed its results under
  the list. One run in the browser pane skipped through every track: its
  console showed YouTube's player script failing to load (connection
  closed), not the page.
- **On a real phone** (the user, 2026-10-27): voting in the list on the
  demo, signed in, syncing with their computer. Not yet seen: a real round
  in voting.

### Drafts

Asked for 2026-10-27: points and comments save on their own as a member
gives them, even before the ballot is whole, so leaving the page loses
nothing, and they follow the member between their phone and computer.
Save keeps their place; Submit, only with every point given, counts.

- **Two things are kept:** the draft, and the submitted ballot
  (`site_votes`, through `cast_ballot`, as before). Only the submitted one
  counts: a draft isn't in the voted count, the results, the reminders or
  the stats. After Submit the draft is saved to match, so every device
  opens on what was submitted.
- **How often:** 0.8 seconds after the last point or keystroke, and at
  least every 4 seconds while someone keeps typing (measured on the demo:
  10 seconds of steady typing saved at 4.0s, 8.0s and 0.8s after it
  stopped). At once when the page is hidden or left (switching apps,
  locking the phone, closing the tab), and on Save. One save at a time; a
  change made during one is saved straight after. Nothing is sent when
  nothing changed. Each save is one small request, so even every member
  typing at once is light work for the database.
- **This browser's copy:** every change is written to the browser's own
  storage first (`pfml.ballot.<round>.<player>`), and removed once the
  database has it. If the page closes before a save lands, the next visit
  opens on that copy, since it's newer, and saves it. A copy older than the
  database's is dropped.
- **Between devices:** the page opens on the database's draft. It checks
  for another device's draft when the page becomes visible or focused
  again, and every 15 seconds while it's open, since neither event fires
  for a page left open on screen, or a window only moved behind another
  (found 2026-10-27, when a comment typed on the computer didn't reach the
  phone's open page). It takes the draft if another device saved one
  since, unless this device has changes of its own still to save. A check
  that finds nothing new changes nothing on screen; one that does redraws
  the list and puts the cursor back in the comment box it was in. Last
  save wins; there's no merging of two devices typing at the same moment.
  Each check is two small reads.
- **The status line** under the buttons: "Saving…", "Saved. It counts once
  you Submit, with every point given.", "Submitted. You can change it until
  voting closes.", "Saved. Submit again for these changes to count.", or
  "Not saved: …" with the reason. A failed save tries again every 10
  seconds unless the database refused it (a rule, or voting closed). Submit
  reads "Submit", "Submitted" (nothing new to submit) or "Submit changes".
- **Database** (`supabase/migrations/2026-10-27_ballot_drafts.sql`, the
  same block in `schema.sql`): `site_ballot_drafts`, one row per voter and
  round, with RLS on, no policies and no API grants. `save_ballot_draft`
  takes the same checks as `cast_ballot` but lets the total fall short
  (`draft_problem`, pure), only while voting is open and only from a player
  with a track. `my_ballot_draft` returns the caller's own, only while
  voting is open. The rehearsal is
  `supabase/checks/2026-10-27_ballot_drafts_rehearsal.sql` (11 checks,
  Round 7 refused among them), and `tests/test_live_ballot_drafts.py` runs
  `draft_problem` against the real database.
- **The demo** keeps its draft and ballot in the reader's practice ballot
  (Round demo), so it syncs between devices the same way.
- **Checked** between two tabs as phone and computer, with a stand-in
  database they shared (2026-10-27): a comment typed on the phone showed
  when the computer opened the page; one typed on the computer reached the
  phone's open page within 11 seconds, with its cursor still in the box it
  was in; a check that found nothing new redrew nothing.
- **Checked** in a browser on the demo with a stand-in sign-in
  (2026-10-27): points and a comment saved on their own and came back
  after a reload; a newer copy left in the browser won over the saved
  draft, was saved, and then cleared; a newer draft from "another device"
  came in when the page became visible; Submit stayed off until all 19
  points were given, then read "Submitted", and a change after it read
  "Submit changes" with "Saved. Submit again…"; nothing about the ballot
  reached the stand-in database. Comment placeholders measured 6.8:1 in
  dark and 5.9:1 in light (the browser's own grey was 3.8:1).
- **On real devices** (the user, 2026-10-27): on the demo, comments and
  points made on the phone showed on the computer, and the other way, once
  the demo's practice ballot moved to the database (Round demo).
- **The SQL** ran in the user's rehearsals (drafts: 11 checks; the demo's
  practice ballot: 9) and in `tests/test_live_ballot_drafts.py` and
  `tests/test_live_demo_ballots.py`, all passing (2026-10-27).
- **Not yet seen:** a real round in voting, whose drafts go to
  `site_ballot_drafts` rather than the demo's table; the page code is the
  same.

### Voters' lounge

Asked for 2026-10-28: a room where only the people who have submitted their
ballot can chat, while voting is open, anonymously, limited so it doesn't
take over the talk after the round. The user's calls: **one message every
24 hours, 280 characters, chatters never named, and when voting closes it
locks and stays readable under the results.** My additions, to make it work
well:
- **It opens once 3 people have voted.** With 1 or 2, "anonymous" would
  mean "obviously them".
- **Everyone's an instrument** for the round (Kazoo, Theremin, Cowbell...),
  given at random and the same all round, so a conversation can be
  followed; a new one next round. 48 names, then numbers (Kazoo 2).
- **Reactions are unlimited:** the six quick emoji, so the room stays
  lively between messages.
- **A house rule** at the top: no saying which track is yours. It's asked,
  not filtered.
- **The admin can remove a message,** without learning who wrote it; it
  keeps its place, "Removed by the admin", and still counts toward its
  writer's day.

**On the page** (`site/lounge.js`, the `rpLounge` section): on a round voted
here, under the listening list while voting, and under the results after,
on the site round's page and later the stats page. Its states:
- **The door,** a dark card: "For this round's voters only", "Submit your
  ballot to get in. 4 people have voted so far.", or "It opens once 3 people
  have voted (2 so far)...", with how many messages are inside.
- **The room:** "You're Cowbell in here", the house rule and the limits; the
  messages in a scrolling box, each with its instrument's initials, when,
  and the six reactions; then the box to write in with "238 left", or "Your
  next message can go in 23h 12m".
- **Locked:** read-only under the results, reactions frozen; nothing at all
  if nobody spoke.

**Live:** while the room is open and the page visible, it checks every 6
seconds (status and messages, two small reads); at the door, every 30, so
it opens as the third person votes. Submitting your ballot opens it at once
(voting.js sends `pfml:ballot-submitted`). A check redraws the list only
when a message or reaction changed (and once a minute, for "5m ago"), and
the writing box only when it switches between the box and the countdown,
so it never moves the reader's place or touches what they're typing.

**Database** (`supabase/migrations/2026-10-28_voters_lounge.sql`, the same
block in `schema.sql`): three tables, `site_lounge_aliases`,
`site_lounge_messages` and `site_lounge_reactions`, with RLS on, no policies
and no API grants. The functions are the only way in, and none gives out a
writer:
- `lounge_state` and `lounge_can` (internal): the phase, how many have
  voted (`site_votes`), whether the caller has, and so who may read or
  write. Read and write while voting, once in and 3 have voted; read only,
  every member, once voting has closed.
- `lounge_status`: everything for the door or the room, including the
  caller's instrument and when their next message can go.
- `lounge_messages`: instrument, words (none once removed), when, whether
  it's the caller's, and the reactions.
- `lounge_post`: 1 to 280 characters, trimmed; one per 24 hours per writer,
  held with a lock so two taps can't both get in.
- `lounge_react` and `lounge_remove` (the admin).
- A round voted in Music League, Round 7 among them, has no lounge.

**The demo's practice lounge:** `practice` on every row and call keeps it a
separate room, for the round the demo copies. "Voted" means a practice
ballot submitted, it opens with 1 voter, and a message can go every 10
minutes, so it can be tried. The demo's stand-in round carries
`practice: true`, and `round-demo.js` sends its lounge calls to the real
round with `practice` forced on.

**Checked** in a browser with a stand-in database following these rules
(2026-10-28): on the demo, the door said to submit, then submitting a
ballot with real clicks opened the room at once as Cowbell; a message
typed and sent showed with "You" and the 10-minute countdown; a reaction
counted; another chatter's message arrived live in 4 seconds; text being
typed survived a live check with the cursor still in the box. A real
voting round showed "Submit your ballot to get in. 1 person has voted so
far.", then "It opens once 3 people have voted (2 so far)..." after
voting; a finished round showed the transcript read-only under the
results; Round 7's own page had no lounge and made no lounge calls. 375
wide with no sideways scroll; contrast 5.3:1 or better in light and dark.
The rehearsal is `supabase/checks/2026-10-28_voters_lounge_rehearsal.sql`
(13 checks), and `tests/test_live_voters_lounge.py` checks the names and
that a stranger gets nothing.

**Live** since 2026-10-28 (b3777fc): the user ran the migration and the
rehearsal (13 checks held), and `tests/test_live_voters_lounge.py` passed
against the real database: the 48 instruments then "Kazoo 2", a 401 from
all six functions to a stranger, and none of the three tables readable.
The deployed `lounge.js`, `auth.js`, `app.js`, `rounds.js`, `voting.js`,
`round-demo.js` and `style.css` matched the commit, stamped
`?v=b3777fcac94a`. **Not yet seen:** a real round's lounge with real
members, since no round votes on the site yet; the demo's practice lounge
is the place to try it.

**Database** (`supabase/migrations/2026-10-25_site_voting.sql`, the same
block in `schema.sql`):

- **The round's columns:** `site_rounds` gains `votes_on_site`,
  `voting_closes_at`, `voting_closed_at`, `point_budget`, `max_per_track`
  and `nonvoters_keep_points`. A constraint ties them together: a voting
  deadline exactly when it votes here, after submissions, and the cap no
  bigger than the budget.
- **`site_votes`:** one row per track a voter gave points or a comment to.
  RLS is on with no policies, and the API grants are revoked, so the
  functions are the only way in.
- **`site_round_phase()`:** submitting, voting, finished, or "closed" for a
  Music League round. `PFML.roundPhase` is the same in the page, and a
  test keeps them alike.
- **`cast_ballot()`:** checks the caller is a member with a track, that
  voting is open, and that every track is in the round once. Then the
  rules, through `ballot_problem()`, which is pure. Then it replaces the
  caller's ballot.
- **During voting:** `my_ballot()` is the caller's own;
  `site_round_voters()` gives player ids only.
- **Only once voting has closed:** `site_round_results()` (submitter,
  points, earned, voted) and `site_round_votes()` (every vote and comment,
  with who).

**Checked against the real database** (there's no Postgres here):

- **`tests/test_live_voting.py`:** runs `ballot_problem` with the secret
  key, and confirms a stranger can't call any of it. Read-only.
- **`supabase/checks/2026-10-25_site_voting_rehearsal.sql`:** the user
  runs it in the SQL Editor. It plays a whole round as three real members
  and ends by raising an error on purpose, which rolls everything back.
  "Rehearsal passed: 25 checks held" means every rule above held: Round 7
  refusing, submitting, eight bad ballots refused, good ones and a changed
  one, nothing showing before the close, and the non-voter's 0.
- **The pages:** checked in a browser against a stand-in that follows the
  same rules, with the switch on in that copy only. At 375 and 1280px,
  light and dark: the ballot, someone without a track, the results, the
  admin's fields and panel, and the Home banner. Then with the switch off,
  where all of it was gone.

**Switching it on** needed the migration run (and the rehearsal passed),
then, in one change (all done 2026-10-25, with seasons; the league still
has to be told):

- `SITE_VOTING = true` and the test that pins it.
- The privacy page and the Submit page's footer: "stored without your
  name" and "nobody can see who submitted which track" become "until
  voting closes" for a round that votes here.
- The footers on Home, All-Time, profiles and the season pages ("Results
  come from the league's Music League exports") and the round page's
  ("Built from Music League's CSV export"): results can come from pfml.fun
  too.
- The features page, with a What's new line.
- Telling the league.

**Not built yet:** the page is still titled "Submit a track" during
voting. (Submitter notes were built since: Commissioner extras. The site
has no Daily Double, by the user's call.)
(Reminders to vote were built since: README, Reminders.) Results reach the stats (Site rounds in the stats, below).

## Site rounds in the stats

A round voted on pfml.fun counts in the season pages and every stat,
exactly like a round from Music League's export (built 2026-10-25, ahead of
voting being switched on):

- **Getting it out of the database.** `site_rounds_export()`
  (`supabase/migrations/2026-10-25_site_rounds_export.sql`) returns every
  round voted here whose voting has closed, whole: tracks with their
  submitters, every vote and comment, and the players' names. It hands
  over nothing else, so who sent what can't leave the database before the
  close, whatever a script does. Only the secret key can call it.
- **Saving it.** `publish.py` calls it first, before anything else, and
  writes each season's rounds to `data/<season>/site_rounds.json`
  (local-only like the rest of `data/`; backed up with the exports). It
  makes the season folder if a season is played only on the site. A
  season whose file the database no longer backs keeps it, with a warning.
  A dry run fetches too when the keys are there.
- **Building it.** `build.site_season_rows()` turns the file into rows
  shaped like Music League's CSVs and `build_season` adds them to the
  export's, so standings, places, voter stats, comments, profiles, the
  vault and the repeat checker all count them with no special cases.
  With no file, the build is byte for byte what it was (measured on the
  real data, 2026-10-25).
- **Tracks off Spotify.** A site track is keyed `<platform>:track:<id>` in
  place of a Spotify URI (`build.site_uri`); `track_id` reads only
  `spotify:` keys, so a SoundCloud path is never taken for a Spotify id.
  Its `spotifyId` is its own for a Spotify pick, or the Spotify copy the
  playlists step found (album art, repeat checks), or none. A YouTube or
  SoundCloud pick also carries `link`, which follows it into highlights,
  comment cards, profiles, the vault and the catalog; every page links a
  track through `PFML.songUrl` (`account.js`), which goes to where it was
  submitted, then Spotify. Comment ids and `lookup.json` use the site key.
- **A submitter who didn't vote** (when the round says that costs them):
  the track scores 0, places on 0, and adds 0 to the standings; it keeps
  `forfeit.earned`, and the round page says "Didn't vote, so it scored 0
  (voters gave it 6)". The votes on it still show and still count in the
  voters' own stats.
- **Kingmaker** (who backed the winner) compares the build's own track
  keys, not Spotify ids: two site tracks with no Spotify copy would both
  have none and look like one track.
- **A track the playlists step never named** gets "YouTube track B3" and a
  warning in the build.

**Checked:** `tests/test_site_results.py` (a made-up season with a Music
League round and a site round), break-checked; and in a browser against a
build of that made-up season: the round page links each track to its own
service and explains the 0, the season standings count the round, and the
repeat checker links a SoundCloud pick to SoundCloud.

## Reminders

Reminders reach members on their phones (built and set up 2026-10-25; the
setup steps below were all done that day). Email is built too but off, on
purpose: the user put it on hold. Resend and its DNS records have been set
up since 2026-11-28 (Secret Santa), so the only thing between the league
and reminder emails is one secret, `REMINDERS_FROM`, which must not be
added (Secret Santa, Email). The user's calls that day:

| Reminder | Who | When |
| --- | --- | --- |
| New round open | everyone | within 5 minutes of the round opening |
| Playlist available | everyone | within 5 minutes of the playlists step |
| Voting at halfway, 5 hours, 2 hours, 1 hour left | only players with a track in the round who haven't voted | dormant until voting is on: only rounds voted on the site get them |
| Replies and reactions on your comments | the commenter | within 5 minutes, one summary a run (added with the bell, below) |

**The bell** (asked for 2026-10-25): a bell in the top bar, just left of
the inbox, where anyone sees it as soon as a page loads. It replaced the
Notifications item in the initials menu. Its icon has a slash while this
device has notifications off. It opens:

- **This device's switch:** turns notifications on or off for this phone or
  browser (below). On iPhone in Safari, and where they're blocked or
  unsupported, it says why instead, with Show me how on iPhone.
- **Tell me when:** a switch for each kind, the member's own and the same
  on every device they turn on: a new round opens, a round's playlist is
  ready, replies to your comments, reactions to your comments, and (once
  voting on the site is switched on, `PFML.siteVoting`) voting closes and
  you haven't voted. They're columns of `reminder_settings`, all on unless
  turned off; `my_notification_choices()` reads them and
  `set_notification_choice(kind, on)` sets one, refusing any name but those
  five. A switch moves at once and goes back if the save fails.
- **Send me a test**, while this device is on.

`reminders_claim` leaves out a kind the member turned off. The panel shares
the inbox's open and close rules (one pop-up at a time, Escape, a click
outside). **Gotcha, found in the browser:** opening the bell redraws its
icon, and with the answers already in hand that happened in a microtask
before the page's click-outside handler ran. The handler then saw a
detached target, decided the click was outside, and closed the panel at
once. It now checks `composedPath()`, the path as it was when the click
began, and the icon is only redrawn when it changes.

**Replies and reactions** (`inbox_claim()`, sender only): what the inbox
shows, as a notification. A comment's id ends with the commenter's player
id, so a reply or reaction on a comment id ending in a member's id is on
their comment; their own don't count.

- **One per member per run:** "Pat replied to your comment" with the reply,
  "Pat reacted 🔥 to your comment", or "New on your comments: 2 replies and
  1 reaction" with who was latest. A tap opens the inbox (`?inbox=1`, then
  taken out of the address).
- **Nothing twice, no flood:** `inbox_notified` keeps each member's mark;
  each run counts what's after it and moves it to the run's start, under a
  lock so two runs can't both count the same items. A member's first mark
  is when they first turned on a device, and nothing older than a day
  counts, so turning on doesn't bring a pile.
- **Only members with a device**, and each kind only if they want it.

**On the phone.** The bell's device switch turns them on for that phone or
browser:

- **Turning on:** it asks for permission, registers `sw.js`, subscribes
  with the public push key (`vapidPublicKey` in `config.js`), and saves
  where the push service reaches the device (`save_push_subscription`).
  Send me a test sends one to the member's own devices; Turn off removes
  it.
- **iPhone:** web notifications only work in the installed app (iOS
  16.4+), so in Safari the panel says to add PFML to the home screen
  first. If permission is blocked, it says where to allow it.
- **`sw.js`** only shows notifications: no caching, no fetch handler. A tap
  opens the page the reminder is about, and only ever on this site.
- **Hidden until set up:** the bell stays hidden while
  `vapidPublicKey` is empty. A test requires the privacy and features
  pages to cover notifications once it isn't.

**Sending** (`supabase/functions/send-reminders/index.ts`, one file, no
libraries, deployed from the dashboard with JWT verification off). A
`pg_cron` job (`supabase/setup/reminders_cron.sql`) calls it every five
minutes through `pg_net`, with a shared secret kept in Vault. It calls
`reminders_claim(channels)`:

- **Recording first:** the claim records each due reminder in
  `reminders_sent` before anything is sent, so two runs can't send one
  twice.
- **What's due:** a round opened in the last 6 hours (so one already open
  isn't announced late), playlists built in the last 12, and for a round in
  voting the latest of halfway, 5, 2 or 1 hour that has passed, never one
  from before voting opened. A late run sends one reminder, not a pile, and
  a short voting window never says "5 hours left" with 3 to go.
- **Gone devices:** a device the push service says is gone (404, 410) is
  forgotten.

**The function's other two callers:** a member's test (with their own
sign-in, so only their own devices), and email's signed unsubscribe link.
Everyone else gets 401.

**Push encryption** is WebCrypto alone: RFC 8291 (aes128gcm) and RFC 8292
(VAPID, ES256, signed for the push service's origin, 12 hours). The block
between `index.ts`'s webpush markers is plain JavaScript, so it was taken
out as it stands and run in a browser against RFC 8291's worked example
(Section 5, Appendix A), on 2026-10-25:

- the message body matched byte for byte;
- a fresh message decrypted back with the receiver's key;
- the VAPID signature verified with its public key.

The file has `// @ts-nocheck` because of that untyped block.

**Tables:** `push_subscriptions` (the device's endpoint and keys, per
member), `reminder_settings` (email and each kind on or off; no row means
all on), `reminders_sent` and `inbox_notified`. They're reached only
through the functions, with no policies and no grants. Members call
`save_push_subscription`, `remove_push_subscription`,
`my_push_subscriptions`, `set_email_reminders`, `my_notification_choices`
and `set_notification_choice`; only the secret key calls
`reminders_claim`, `inbox_claim`, `forget_push_endpoint` and
`email_reminders_off`.

**Email, when it's switched on:**

- **Secrets:** the function asks for email only when it finds both
  `RESEND_API_KEY` and `REMINDERS_FROM`. `RESEND_API_KEY` has been there
  since 2026-11-28, for Secret Santa, so adding `REMINDERS_FROM` alone
  starts reminder email for every member (`email_on` defaults to true).
  Don't add it before the two things below exist.
- **Each email:** carries a signed unsubscribe link and a
  `List-Unsubscribe` header.
- **Pages:** the menu gets an email switch (`set_email_reminders` is ready
  for it), and the privacy page says what's sent and to which address.

**Setup, in this order:** the code can't go live before the database and
the function exist. The daily security check calls every function in
`schema.sql` and every Edge Function as a stranger, so it would fail.

1. Run `supabase/migrations/2026-10-25_reminders.sql`.
2. Run `supabase/checks/2026-10-25_reminders_rehearsal.sql`. It should say
   "Rehearsal passed: 12 checks held".
3. Turn on `pg_cron` and `pg_net` (Database, Extensions).
4. Deploy `send-reminders` from the dashboard, with JWT verification off.
   Add its secrets: `REMINDERS_SECRET` and `VAPID_PRIVATE_JWK`, which
   Claude generates and puts on the clipboard, never in a file, message or
   log.
5. Run `supabase/setup/reminders_cron.sql`, with the secret filled in. Claude
   puts that copy on the clipboard.
6. Set `vapidPublicKey` in `config.js`, and update the privacy and features
   pages. Push, then turn notifications on and send a test from a phone.

**Done on 2026-10-25, measured at each step:**

1. **The rehearsal** said "12 checks held".
2. **Read-only checks:** a stranger was refused by all seven new functions,
   and a claim with no channel claimed nothing.
3. **The keys:** both secrets were made with OpenSSL and went to the
   clipboard one at a time, never shown. The scratch copy was deleted once
   they were in Supabase.
4. **The first deploy** answered 500 to a forged unsubscribe link while
   `REMINDERS_SECRET` wasn't set yet, because signing with an empty key
   throws. Fixed to refuse (401), with a test.
5. **After redeploying:** strangers got 401 on every path, and a call with
   the secret answered `{"claimed":0,"sent":0}`. So both secrets were read,
   and the claim reached the database with nobody subscribed yet.
6. **The timer** is `pg_cron` job 1, `pfml-reminders`.

If a secret is ever lost, make new ones. Replace both function secrets,
then the Vault secret:
`select vault.update_secret((select id from vault.secrets where name = 'reminders_secret'), '<new>');`.
A new push key also means a new `vapidPublicKey`, and every device has to
turn notifications on again.

**Checked:**

- **Tests:** `tests/test_reminders.py` (the rules as text), break-checked;
  `tests/test_live_reminders.py` against the live project.
- **In a browser:** the Notifications panel, with the browser's push
  objects faked inside the page:
  - turning on asks, registers `sw.js`, subscribes with the 65-byte key,
    then saves the device;
  - the test and Turn off work;
  - the iPhone and blocked messages show;
  - nothing shows without the key.
- **`sw.js`'s own code**, with `self`, `registration` and `clients` faked:
  it shows the message, opens or moves to the page, keeps a foreign link
  on pfml.fun, and copes with a message that isn't JSON.
- **Not possible here:** the browser pane allows no service workers at all
  (a one-line worker failed too), and it blocks notifications. So the real
  end-to-end check is a phone after setup.
- **On a real phone, 2026-10-25:** the user's iPhone, in the installed app,
  turned notifications on and Send me a test arrived. The database then
  held one device, on Apple's push service (`web.push.apple.com`), so
  Apple accepted the WebCrypto encryption and VAPID signature.
  - **Gotcha:** right after the deploy, the menu had no Notifications.
    The installed app kept showing the page it already had (and Pages lets
    phones keep files for 10 minutes). Fully closing the app and reopening
    it brought the new version.

**The bell, setup** (after the steps above):

1. Run `supabase/migrations/2026-10-25_notification_choices.sql`.
2. Run `supabase/checks/2026-10-25_notification_choices_rehearsal.sql`. It
   should say "Rehearsal passed: 12 checks held". It plays three members
   with no device yet, so a real phone never comes into it.
3. Redeploy `send-reminders` with the new `index.ts` (JWT verification
   stays off). Until then the timer sends reminders but no reply or
   reaction notices.
4. Push the pages.

**Done on 2026-10-25:** all four, in that order. The rehearsal said "12
checks held"; after the migration the three new functions answered a
stranger 401 (`tests/test_live_reminders.py`); the pages went out as
d9c757d and matched the commit live; the bell showed on the user's iPhone,
in the installed app. Not yet seen: a real reply or reaction notification.

**The bell, checked:** `tests/test_reminders.py` (TheBell,
InboxNotifications), each assertion break-checked in a scratch clone. In a
browser at 375 and 1280 wide, light and dark, with the push objects and
the api faked: the top bar still fits at 375 with Get the app, the bell,
the inbox and the initials; the panel opens, a switch saves, a failed save
goes back with a message, turning the device on swaps the icon and shows
Send me a test, the voting switch shows only with `PFML.siteVoting`, the
iPhone message and Show me how work, and `?inbox=1` opens the inbox and
leaves the address without it. The panel's text measured 5.3:1 contrast
or more in both themes.

## Scoring model

These were verified against the real exports rather than assumed, and a few
of them are not obvious:

- Each voter gets a fixed point budget per round, but not the same one
  every season: 16 in Seasons 1 and 2, 19 in Season 3. The build reads it
  from the votes (`pointBudget`, the most common per-voter round total)
  rather than assuming it, and the Voting style copy shows each season's
  real number. A handful of Season 1 voter-rounds total 11 instead.
- A row in `votes.csv` with 0 points is a comment, not a vote. Every
  zero-point row in all three seasons carries a comment. The build counts
  these as commentary and never as scoring.
- Self-voting is blocked. The only rows where voter equals submitter are
  zero-point comments on your own track.
- Season 1 allowed negative votes (35 of them, -5 to -1). Seasons 2 and 3
  did not.

Because the budget is fixed, "average points given" measures nothing:
everyone gives exactly the same budget a round. The voting stats measure
*where* a voter puts their points instead.

## Daily Double (Season 3)

Season 3 adds a rule: once per season, a submitter can ask, in their own
note on a submission (`submissions.csv` "Comment"), to have that track's
points doubled toward their season total. A second request from the same
person is disregarded.

**Decisions are recorded, not detected.** A note can mention the prop
without invoking it ("no daily double this week", a joke about someone
else's), so whether a note is a request is a judgement about intent. The
build never parses notes for it. Each round's notes are read when that
round's export arrives, and the outcome goes in
`data/season3/daily_doubles.json`, a hand-maintained file that
Music League exports never touch:

- `reviewedRounds`: one entry per round whose notes have been checked,
  including rounds with no requests, so "reviewed, nothing found" is
  distinguishable from "never looked". The build warns about any round
  missing from this list.
- `requests`: one entry per note that reads as a request, with the round
  id, Spotify URI, submitter id, the note, `decision` (`accepted` or
  `rejected`) and a reason. Only `accepted` entries affect scores.

**What it changes.** The track's points count twice toward the
submitter's season total: a track that earned 23 adds 46, and the
standings row shows the +23 with the track and round it came from. The
bonus flows everywhere the season total does: standings order, the home
page leader, the Standing over time and Cumulative points charts, and the
All-Time page's Career Score (through points per round).

**What it doesn't.** The track's own score is still what the votes gave
it, so the round's placings, round wins, podiums, Top tracks and the
per-submission average are all unaffected. Doubling is literal: a track
that scored 0 adds nothing, and the Daily Double is still used up.

**Safety checks.** Rounds are applied in the order they were played
(Round order, above), so if two accepted requests from one person ever made it into the file, the
earlier round counts and the later one is ignored with a printed reason.
The build refuses to run, rather than quietly dropping a bonus, if the file
is unreadable or the wrong shape (an object whose `requests` and
`reviewedRounds` are lists of objects, each reviewed round with a
`roundId`), if a request's `decision` isn't exactly `accepted` or
`rejected` (so `"Accepted"` stops the build rather than being skipped), if
an accepted request lacks its `roundId`, `spotifyUri` or `submitterId`, if
an accepted request doesn't match a real submission, or if two accepted
requests point at the same track. The message names the entry
(`requests[2]`). A request whose
submitter doesn't match the track's submitter is ignored with a warning.

**Checking a publish.** The season file's `dailyDouble` records what the
build did: the Daily Doubles applied (`used`), and how many rounds have
been reviewed and which haven't (`reviewedRounds`, `unreviewedRounds`).
The page reads only the per-player and per-track entries, but this is the
quickest way to confirm a new round's review landed.

Seasons without a `daily_doubles.json` file (Seasons 1 and 2) don't use
the rule at all.

## Translations

A vote comment or submitter note written in another language shows the
original first, then its English underneath, labelled "Translated from
Icelandic" (or whichever language), inside the same box: on the round
page, and in the longest-comment and quote cards wherever that comment
turns up. Mock languages count too ("Løpe Løpe Rudølf" is labelled as mock
Norwegian). Names, song titles and the odd foreign word inside an English
comment don't.

**Kept by hand, like the Daily Double.** The build has no network and no
API key, so nothing translates at build time. Translations are written when
a round's export arrives (RUNBOOKS.md, Update the data) into
`data/translations.json`, local-only and backed up by `publish.py`:

```json
{
  "comments": { "<round id>|<spotify uri>|<voter id>":
                { "from": "Icelandic", "original": "Stutt og gott", "text": "Short and sweet" } },
  "notes":    { "<round id>|<spotify uri>":
                { "from": "Swedish", "original": "...", "text": "..." } }
}
```

Comments use the same id as everything else (`comment_id()` in
`build.py`); a note has no id of its own, so it's keyed by its track.
`original` is the exact text the translation was made from: the build shows
a translation only while the comment still says that, so an edited export
or a mistyped id never puts someone else's English under a comment. It
prints a warning for a translation whose text no longer matches, or whose
id matches nothing, and skips a broken entry or file rather than stopping
(unlike the Daily Double, nothing here changes a score).

First done 2026-10-11, over every season: 24 items, all but two from
Season 3's Nordic round (Icelandic, Swedish, Dutch and two mock-Nordic
jokes), plus one Spanish and one Portuguese comment from earlier rounds.
Found by reading Round 4 in full and screening the rest for comments made
mostly of words the league doesn't otherwise use, then reading every hit.

## Prompt writers

Every round in a season's JSON has `promptBy`: who wrote its prompt, or
`null` when nobody has worked it out. Each round's tile in a season's
Results by round shows it (`promptByLine` in `rounds.js`, asked
2026-11-14): "Prompt by" and the names, plain rather than linked since
the tile is itself a link, and a Commissioner tag when `commissioner` is
true. Checked 2026-11-14 on a stubbed copy with the real data at 375px
and 1280px, light and dark: no tile wider than the page, the tag at
4.96:1 (dark) and 5.33:1 (light).

```json
"promptBy": { "people": [{ "id": "<player id>", "name": "..." }],
              "commissioner": true, "certainty": "confirmed" }
```

**Kept by hand.** Music League's export doesn't say who wrote a prompt, so
it's recorded per season in `data/seasonN/prompters.json` (local-only,
since it names players; `publish.py` backs it up with the exports):

```json
{ "_nicknames": { "<nickname>": "<player name>" },
  "rounds": { "<round id>": { "round": "<round name>",
                              "prompters": ["<player id>"],
                              "commissioner": false, "certainty": "high" } } }
```

- `prompters` is a list, because two players can share a round (a Season
  3 round was written by the two who tied for first two rounds before).
  Each has to be one of that season's players.
- `commissioner` is true for a prompt written as the commissioner rather
  than as a winner: all of Season 1, and the openers and extra rounds since.
- `certainty` is `confirmed` (the user said so), `high` (named in the
  round's title, and the rotation or the writer's own comment agrees),
  `medium` (worked out without a name) or `low`. `round` and `_nicknames`
  are for a person reading the file; the build ignores them.
- Like translations, it isn't a scoring input: a broken entry or file is
  skipped with a warning, and an id that matches no round is named.
- Names stay out of this README (the repo is public): the nicknames the
  round titles use, and which player each one is, are in the files'
  `_nicknames`.

**How they were worked out** (2026-11-14, all 48 rounds of Seasons 1-3):

- The "(from …)" in a round's name, decoded with the league's nicknames.
- **The rotation:** a round's winner writes the prompt two rounds on, in
  play order (Season 3 throughout; Season 2 until an extra round partway
  through, after which it was three rounds on). Every named round fits it,
  which is what pins each nickname to a player, and it names the writer of
  the one unnamed Season 3 round after the opening two.
- Comments: a writer saying so in their own vote comment ("this was my
  prompt"), and a Season 2 prompt signed by the commissioner.
- Season 1 and Season 2's extra round have nothing in them, and the user
  confirmed they're the commissioner's.

For a new round, add its entry when its export arrives (RUNBOOKS.md,
Update the data). A round voted on the site already records its prompters in the
database (DJs and Spectators, above), but `site_rounds_export()` doesn't
carry them, so a site round needs an entry here too for now.

**On each profile** (asked 2026-11-17): Prompts written, under Season by
season (`renderProfilePrompts` in `app.js`), from `prompts` and
`promptCounts` in `profiles.json` (`build_profiles`). A count, how many as
the commissioner and how many from round wins (every prompt not marked
`commissioner`, since a round's winner writes a later one), then each
round, newest first, linked to its results, with a Commissioner or Round
win tag and the co-writer of a shared prompt. A shared prompt counts once
for each writer. The first five show, the rest under Show all. It counts
every recorded entry whatever its `certainty`, like the round tiles do.
Checked 2026-11-17 on a stubbed copy with profiles built from the real
season data, at 375px and 1280px, light and dark: the commissioner's 27
(26 and 1), a shared prompt naming its co-writer, a player with none; no
sideways scroll, the tag held top right, contrast at least 5.33:1.

## Writer's Pick

Asked 2026-11-14: an award for whoever "got" the prompt best by its own
writer's ballot. Named Writer's Pick, by the user's choice.

- **A round's** (`writersPick` on each round, `writers_pick()` in
  `build.py`): the player whose songs the round's prompt writers gave the
  most points, read from each song's `votes`, so a Daily Double or a
  forfeit doesn't move it. A duo's points are added together. A tie
  shares it. `null` when the round has no recorded writer (Prompt writers,
  above), or the writer gave nobody a point. Shape: `points` (what the
  writers gave), `share` (1 / how many share it) and `people`.
- **A season's and all-time** (`highlights.writersPick` in the season JSON
  and `career.json`): most picks, where each round adds its `share`, so a
  clear pick counts 1 and a 4-way split 0.25 each (the user's call, over
  sharing it whole or dropping tied rounds). The entry carries `picks`,
  `rounds` (picked at all) and `outright` (picked alone), and ties are
  named in `tiedWith` like the other highlights.
- **On the pages:** a line in each round's recap, naming who wrote the
  prompt, and a tile in the season's highlights and All-Time's League
  Highlights.
- **Measured 2026-11-14 on the real data:** the writer's top score was tied
  in 23 of 48 rounds, at worst 7 ways, which is why the split matters.
  Every one of the 48 rounds has a pick.

## Ties

Ties are real in this data (Season 3's first round ended with two players
level on 29), so nothing that names a winner picks one silently:

- **Standings** go by points, and equal points share a place, shown as
  `T1`, `T1`, `3` (competition ranking, the same rule rounds and the
  Standing over time chart use). Rounds won orders people within a shared
  place but doesn't break the tie.
- **Rounds**: tracks level on points share a finishing place, and every
  track in first place is credited with a round win (and so a podium, and
  the Career Score's round-finish bonus).
- **Home page**: a season whose top spot is shared says "Tied for the
  lead" (or "Joint winners" once it's over) and names everyone in it
  (`leaderNames` in `index.json`).
- **Every superlative** (season in numbers, comment superlatives, League
  Highlights) is computed with `best_of()` in `build.py`, which returns the
  whole group tied for the best value rather than whichever one `max()`
  met first. The card names the first of the group, in a fixed order
  (alphabetical for people and tracks, earliest first for rounds), and a
  "Tied with ..." line names the rest (`tiedWith` in the JSON). A long tie
  shows three names and "and N more", with the full list on hover.
  "Silent treatment" and "Most talked at" rank on the comment rate and then
  the number of chances, so a tie there means both are equal.
- **Biggest blowout** only appears once some round was won by a wider
  margin than the closest round. With one round, or every round won by the
  same margin, it would repeat the closest round, and after a tie it read
  "won by 0 points".

## Derived metrics

**Taste: points a round** — how many points a voter gave one submitter's
songs, divided by the rounds they could have voted on them (`perRound`).
Because every voter spends the same fixed budget a round across nearly the
same songs, this compares fairly between voters as it stands, in the
league's own units; an even split comes out near 1 (`tasteEvenSplit`: all
points given over all chances, 1.08, 1.07 and 1.01 in Seasons 1-3), so 3.3
is a big fan and 0.0 never gave them a point. Self-votes are excluded and a
pair needs at least 4 chances to vote (one per round) before it is shown,
so one lucky round does not read as a lifelong grudge.

It replaced a **taste index** on 2026-10-11: the voter's share of points
to that submitter over the share an even spread would give, shown as
"1.97×". Members didn't follow it, even with the note. Measured on the real
data before switching: both measures picked the same top five pairs and
the same Biggest fan and Coldest shoulder in every season. The visible
difference is honest ties: in Season 1 four pairs gave exactly 0.5 a round
over 20 rounds, which the ratio's decimals had split. It was 5 until 2026-10-11, when the league asked to see Season 3's
after four rounds rather than five; at 4 nothing in Seasons 1 and 2 changed
(every pair there had at least 5). `MIN_PAIR_OPPORTUNITIES` in `build.py`
sets it, and the page's note reads it from the season file.

**How the section shows it** (`renderTaste` in `app.js`). On a wide screen,
the full grid. On a phone it isn't usable: measured at 375px, 21 players
made it 2,070px wide, about six screens, with one column visible at a time
beside the pinned names. So a phone gets one player's two ranked lists
instead (how they rate everyone, how everyone rates them), opening on the
signed-in member as "you", with a menu for anyone else. Everyone also gets
the league's five strongest and five coldest pairings (side by side, or
stacked on a phone); coldest ties go to the pair with more chances, since a
zero over more rounds says more. Under them, the five most lopsided
(`lopsidedPairs`): who gives someone's songs far more a round than they get
back, each pair once from the bigger giver, and only where both directions
show. Its gap is the difference of the two figures as displayed (one
decimal), so a row always adds up: rounded apart, 1.15 and 0.35 showed as
1.1 and 0.4 with a gap of 0.8. Pick one player in Standings and both
widths show their lists; pick several and both show a grid of just them,
small enough for a phone. A player with no pair to show yet (hasn't played,
or not enough rounds together) is named under it rather than drawn as a
blank row and column.

**Top bet** — the average size of a voter's single largest bet in a round.
High means they concentrate, low means they spread.

**Tracks backed** — how many tracks a voter puts at least one point on per
round. The other half of the same picture.

**Top pick won** — how often the track a voter gave their most points to
went on to win the round (a tie for their top pick, or for the win, counts).
Its award is **Tastemaker**, on a season page (5 rounds voted to qualify,
`MIN_TASTEMAKER_ROUNDS`) and on All-Time, summed over every season (10
rounds, `MIN_SCORED_ROUNDS`, as the Career Score: without a minimum, 3 of
4 rounds at 75% topped it). Both read "23 of 44 rounds (52%)", from one
tile (`tastemakerTile`); at the same rate, more rounds wins. The season
award was called Best read on the room until 2026-10-12.

**Divisive track** — the widest standard deviation of points among the
voters who actually backed it, limited to tracks with at least 3 backers.

## Comment metrics

Two different things live in the export and the build keeps them apart:

- **Vote comments** come from the `Comment` column of `votes.csv`: what a
  voter said about someone else's track. 2,194 of 3,879 vote rows in
  Season 1, 3,057 of 4,189 in Season 2.
- **Submitter notes** come from the `Comment` column of
  `submissions.csv`: the submitter explaining their own pick. Far rarer
  (60 of 316 submissions in Season 1, 36 of 318 in Season 2) and a
  different act, so they are never mixed into the vote-comment numbers.

Every zero-point vote row carries a comment, and the build treats those as
commentary and never as scoring (see the Scoring model above). That is why
someone can have a low vote total and a high comment count: **zero-pt** in
the table counts exactly those, comments that awarded nothing.

**A word**, everywhere a word is counted, is a run of letters and
apostrophes (`comment_words()` in `build.py`). "don't" is one word; "2024"
and a bare "..." are none. For the stopword filter and for the distinctive
word, words are also lowercased with apostrophes stripped, so "Don't",
"don't" and "dont" are the same word.

**Comment rate** — the share of a player's vote rows carrying a comment.
The denominator is every row they filed, including the zero-point rows
that exist only to carry a comment.

**Style rates** (exclamation, question, ALL-CAPS) — the share of a
player's comments containing *at least one*, not an average count per
comment. One comment shouting "YES!!!!!!!!" would drag a per-comment
average into nonsense; "what fraction of their comments do this" is robust
to it and is what the page claims. An ALL-CAPS word means three or more
letters, all uppercase, so "I", "a" and "OK" don't count as shouting.

**Vocabulary richness** — mean segmental type-token ratio: unique words
divided by total words, measured on consecutive fixed 500-word chunks and
averaged, not computed over a player's whole corpus at once.

This one needs the explanation. A raw unique/total ratio falls as a body
of text grows, because you run out of new words to use, so comparing it
between players mostly ranks them by how little they wrote. In this
league's real data that inversion is nearly total: on a raw ratio the top
of the ranking is the player with 813 words and the bottom is the player
with 13,549. Chunking fixes the denominator so everyone is compared over
the same amount of text. Anyone with fewer than 500 words is left out of
the comparison rather than given a flattering number. Only the chunked
figure is written (`vocabRichnessSampled`); the raw ratio used to sit next
to it "for reference", but nothing read it, so it went. `VOCAB_SAMPLE_WORDS`
in `build.py` is the chunk size.

**Distinctive word** — a share-versus-baseline ratio, applied to
vocabulary: the player's share of a word divided by the league's share of
that word. A word must appear at least 3 times for that
player to qualify, so a one-off can't win on a denominator of one, and
stopwords are removed first. The stopword list is hand-written in
`build.py` (`STOPWORDS`), deliberately small and dependency-free. It
covers English function words plus the handful that dominate *every*
Music League comment ("song", "track", "love") and would otherwise be the
answer for every player, telling you nothing about any of them.

**Comment matrix** — how often a voter comments on a given submitter's
tracks, out of the chances they had to. It shares the taste matrix's
denominator exactly (one "chance" is one of that submitter's tracks the
voter could have voted on, self-votes excluded), but keeps its own minimum:
a pair needs at least 5 chances before it counts, so one round can't read
as a habit (`MIN_COMMENT_PAIR_OPPORTUNITIES`; it stayed at 5 when the
taste matrix's came down to 4). **Silent treatment** is the pair with the lowest
comment rate over the most chances: the person you have had every
opportunity to say something to and never have. The build works the matrix
out only for that and Most talked at; the matrix itself isn't written to
the season file, since no page shows it (it was about 46KB of each
finished season's download).

**Longest comment** — ranked by word count, with character count as the
tiebreak. The text is shown in full, because the length is the point; it
is the only place the page prints a comment verbatim.

Superlatives and rate-based stats require at least `MIN_COMMENTS_FOR_RATES`
(10) comments. Below that a single exclamation mark reads as a 33%
exclamation rate, so those players appear in the table but are not
eligible to win anything.

### Comment sentiment (optional, and not part of the build)

`scripts/enrich_comments.py` is a standalone local tool that labels each
vote comment with any mix of *funny, witty, angry, mean, heartfelt,
hot_take, appreciative, storytelling, analytical*, each with a strength
from 1 (a touch) to 3 (the whole point of the comment), plus a one-line
rationale. It costs money to run (the `grade-guesses` function is the
other thing here that calls the Claude API). It has not been run yet
(checked 2026-10-05, and again 2026-11-30: there is no
`data/comment_sentiment.json`).

**What the labels unlock** (all absent until the file exists, so the site
looks exactly as without it): on the All-Time page, six quote cards judged
by the labels (funniest, wittiest, angriest, meanest, most heartfelt,
hottest take: the highest strength wins, ties to the shorter comment,
except heartfelt, which goes to the longer), under a line saying they're
judged by Claude; and four player titles among the award tiles (class
clown, sweetheart, resident grump, hot-take artist: the highest share of a
player's comments carrying those labels, 10 comments minimum).
`sentiment_awards()` in `build.py`. The first version's labels had no
strengths and a *rude* label; a file in that shape still loads (strength
1, *rude* dropped). The label list lives in `build.py`
(`SENTIMENT_LABELS`), and the script takes it from there, along with
`comment_id()`, the CSV reader and the season-folder scan; it used to keep
its own copies, and its CSV reader had already drifted.

**Nothing automatic ever runs it.** `build.py` does not call it, and
neither does the GitHub Action — the deploy has no API key and must never
need one. The script's only output is `data/comment_sentiment.json`;
`build.py` reads that file if it exists and merges the labels in, and if
it is absent the build behaves exactly as it did before and the site omits
every sentiment-based stat. Labels are never inferred at build time, and a
label outside the known set is dropped rather than rendered.

```bash
pip install anthropic          # local only; build.py stays stdlib-only
export ANTHROPIC_API_KEY=sk-ant-...

python scripts/enrich_comments.py --estimate   # measured cost; counts tokens, labels nothing
python scripts/enrich_comments.py --dry-run    # prints what would be sent
python scripts/enrich_comments.py              # label what isn't labelled yet
```

**Cost.** Run `--estimate` first: it counts real tokens with
`messages.count_tokens` against the real prompt and prints a dollar figure
for both the batch and standard paths, rather than guessing. It defaults
to the Batch API, which is half price and usually finishes well inside an
hour; `--sync` sends requests one at a time at full price if you want to
watch it work. The per-MTok prices used for the estimate are constants at
the top of the script — check the pricing page if they look stale.

**Re-running after a new export.** Labels are keyed by a stable comment id
(round id + spotify URI + voter id), computed the same way in both
scripts. A re-run only sends comments that aren't already in the file, so
adding a season costs only that season. `--force` re-labels everything in
the run, and `--season seasonN` restricts it to one season; labels outside
the run are kept either way (an earlier version of `--force` started from
an empty file and wiped them). An unreadable labels file stops the script
rather than being overwritten. Let a batch run finish: after Ctrl-C the
batch still runs and is billed, but its results aren't saved.

**Going live.** `data/` is never committed (the site is members-only), so
the labels reach the site the way all data does: run the script, then
`python scripts/publish.py`, which builds locally, where it can read
`data/comment_sentiment.json`, and uploads. (An earlier version of this
section said to commit the file; that predates the members-only setup.)
Deleting the file breaks nothing: the next build just drops the
sentiment stats. `publish.py` backs it up to the private
`league-exports` bucket with the season exports (as it does
`track_art.json`), so a lost laptop doesn't mean paying to relabel. Sending the comments to the API sends every member's
vote comments to Anthropic, so it's the league organizer's decision.

## Spotify links

Track and playlist IDs are in the export, so those links are exact. Artist
and album names appear in the export as text with no IDs, so those links go
to a Spotify search scoped to the name. See `searchLink()` in `app.js`; if
real IDs are ever added to the data, swap it for `/artist/{id}` and
`/album/{id}`.
