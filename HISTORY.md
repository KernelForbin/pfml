# HISTORY.md

How each feature was checked, rehearsed and switched on, as the README
recorded it at the time. Moved out of the README on 2026-11-30 so that
file says how things work now. The headings are the README's own, in its
order, so "README, Secret Santa" and the part of this file under "Secret
Santa" are about the same thing.

This file is frozen: nothing is added to it. How a new change was checked
goes in its CHANGELOG entry, and a measurement that will matter again goes
in the README or RUNBOOKS.md.

## Submissions on the site (/submit)

### Listening on the round page

- **Checked in a browser** in each state, at 375 too.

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

### Round demo (/round?demo=1)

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

### Voting in the round's list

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

## Site rounds in the stats

**Checked:** `tests/test_site_results.py` (a made-up season with a Music
League round and a site round), break-checked; and in a browser against a
build of that made-up season: the round page links each track to its own
service and explains the 0, the season standings count the round, and the
repeat checker links a SoundCloud pick to SoundCloud.

## Reminders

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
