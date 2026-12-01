"""Secret Santa (asked 2026-11-28; README, Secret Santa): each player is
secretly given another, in one loop through everyone, to pick a song for.
The user's calls: one loop; the giftee sealed with a key only the santa Edge
Function holds, so nobody reads a pair in the database, the admin included;
told by inbox, push and email, never with the name outside the site; a dry
run that tells only the admin; revealed after voting.

The SQL runs in the user's rehearsal
(supabase/checks/2026-11-28_secret_santa_rehearsal.sql), and ran before that
on a local Postgres, where 16 breaks of it were each caught, and 16 more
of throwing a draw away (2026-11-30). The Edge
Function's core (the loop, sealing and unsealing) was run in a browser,
the same code; tests/test_live_santa.py checks the live functions turn
strangers away. These pin the rules in the text."""
import re
import unittest

from support import ROOT
from test_reminders import js_body
from test_submissions import function, read, schema

SITE = ROOT / "site"
MIG = read(ROOT / "supabase" / "migrations" / "2026-11-28_secret_santa.sql")
REHEARSAL = read(ROOT / "supabase" / "checks" / "2026-11-28_secret_santa_rehearsal.sql")
FN = read(ROOT / "supabase" / "functions" / "santa" / "index.ts")
# the newest follow-up for santa_save, santa_take_out and santa_wipe, as the
# live database has them
LATEST = read(ROOT / "supabase" / "migrations" / "2026-11-30_secret_santa_wipe_by_draw.sql")
TABLES = ("santa_draws", "santa_pairs", "member_messages")
# only the Edge Function, with the secret key, calls these
FUNCTION_ONLY = (("santa_members", "text[]"), ("santa_save", "text, text, boolean, uuid, jsonb"), ("santa_emails", "text"),
                 ("santa_emails_for", "text, text[]"),
                 ("santa_box", "uuid"), ("santa_boxes", "text"), ("santa_take_out", "text, uuid, uuid, uuid, text"))
PAGE_FUNCTIONS = (("santa_status", ""), ("santa_draws_list", ""), ("santa_reveal", "text"), ("santa_wipe", "text"), ("my_messages", ""))


def fn_body(name):
    return FN.split(f"async function {name}(", 1)[1].split("\n}\n", 1)[0]


class TheDatabase(unittest.TestCase):
    def setUp(self):
        self.sql = schema()

    def test_schema_has_the_migration(self):
        self.assertIn(MIG[MIG.index("-- ---------------------------------------------------------------- tables\n\n-- One draw"):], self.sql)

    def test_nobody_signed_in_reads_the_tables(self):
        # the admin included: no grant, no policy, only the functions
        for table in TABLES:
            with self.subTest(table):
                self.assertRegex(MIG, rf"alter table public\.{table}\s+enable row level security;")
                self.assertRegex(MIG, rf"revoke all on table public\.{table}\s+from anon, authenticated;")
                self.assertNotRegex(MIG, rf"grant [^;]* on table public\.{table}")
                self.assertNotRegex(MIG, rf"create policy [^;]* on public\.{table}")

    def test_no_pair_is_ever_in_the_clear(self):
        pairs = MIG.split("create table if not exists public.santa_pairs (", 1)[1].split(");", 1)[0]
        self.assertEqual([c for c in re.findall(r"^\s+(\w+)\s", pairs, re.M) if c != "primary"], ["draw_id", "giver", "box"])
        self.assertNotIn("giftee", re.sub(r"--[^\n]*", "", MIG))   # in the SQL, not the comments

    def test_who_can_call_what(self):
        for name, args in FUNCTION_ONLY:
            with self.subTest(name):
                self.assertIn(f"revoke all on function public.{name}({args}) from public, anon, authenticated;", MIG)
                self.assertIn(f"grant execute on function public.{name}({args}) to service_role;", MIG)
                self.assertNotIn(f"grant execute on function public.{name}({args}) to authenticated", MIG)
        for name, args in PAGE_FUNCTIONS:
            with self.subTest(name):
                self.assertIn(f"revoke all on function public.{name}({args}) from public, anon;", MIG)
                self.assertIn(f"grant execute on function public.{name}({args}) to authenticated;", MIG)

    def test_only_the_admin_draws_reveals_or_changes_a_draw(self):
        for name in ("santa_save", "santa_take_out"):
            with self.subTest(name):
                self.assertIn("where user_id = p_by and role = 'admin') then", function(self.sql, name))
        for name in ("santa_reveal", "santa_wipe"):
            with self.subTest(name):
                self.assertIn("if not public.is_admin() then raise exception", function(self.sql, name))
        self.assertIn("where public.is_admin()", function(self.sql, "santa_draws_list"))
        # a revealed draw doesn't change any more
        self.assertIn("if d.revealed_at is not null then raise exception 'That draw has been revealed.'; end if;",
                      function(self.sql, "santa_take_out"))

    def test_a_dry_run_reaches_only_its_admin(self):
        save = function(self.sql, "santa_save")
        self.assertEqual(save.count("where s.draw_id = p_draw and (not p_dry or s.giver = p_by);"), 2)
        self.assertIn("and (not d.dry_run or s.giver = d.drawn_by)", function(self.sql, "santa_emails"))
        self.assertIn("and (not d.dry_run or d.drawn_by = p_user)", function(self.sql, "santa_box"))
        self.assertIn("and (not d.dry_run or d.drawn_by = auth.uid())", function(self.sql, "santa_status"))
        self.assertIn("tell := not d.dry_run or p_giver = d.drawn_by;", function(self.sql, "santa_take_out"))

    def test_a_member_sees_only_their_own_until_the_reveal(self):
        status = function(self.sql, "santa_status")
        self.assertIn("exists (select 1 from public.santa_pairs s where s.draw_id = d.id and s.giver = auth.uid()))", status)
        self.assertIn("or d.revealed_at > now() - interval '14 days')", status)
        self.assertNotIn("box", status)
        self.assertIn("where x.user_id = auth.uid() and public.is_member()", function(self.sql, "my_messages"))

    def test_notes_never_name_anyone(self):
        # the notes go to the inbox, by push and (from the function) by email
        for name in ("santa_save", "santa_take_out"):
            with self.subTest(name):
                body = function(self.sql, name)
                note = body.split("note :=", 1)[1].split(";\n", 1)[0]
                self.assertNotRegex(note, r"name|competitor|box")

    def test_every_note_asks_for_the_gift_comment(self):
        # the user's call (2026-11-30), replacing the hidden gift note of
        # 2026-11-28: say only "A gift for ____." in the comments shown
        # before voting. Never the name: the notes go by push and email.
        ask = 'In visible, pre-voting comments, simply say "A gift for ____." No more context needed.'
        for name in ("santa_save", "santa_take_out"):
            with self.subTest(name):
                note = function(self.sql, name).split("note :=", 1)[1].split(";\n", 1)[0]
                self.assertIn(ask, note)
                self.assertNotIn("hidden until after voting", note.lower())
        for name in ("santa_save", "santa_take_out"):
            with self.subTest("follow-up " + name):
                self.assertIn(function(LATEST, name), self.sql)
        self.assertIn('in visible, pre-voting comments, simply say "A gift for ____." ` +\n      `No more context needed.', FN)
        self.assertNotIn("hidden until after voting", FN.lower())
        # Home doesn't repeat it (2026-11-30): the round's prompt says so
        card = js_body(read(SITE / "app.js"), "function renderSanta() {")
        self.assertNotIn("A gift for", card)
        self.assertNotIn("hidden until after voting", card.lower())

    def test_the_notes_open_with_the_drawing(self):
        # the user's call (2026-11-30): the reader is the one giving, so not
        # "Your Secret Santa for ...", which reads as the one giving to them
        save = function(self.sql, "santa_save").split("note :=", 1)[1]
        take = function(self.sql, "santa_take_out").split("note :=", 1)[1]
        self.assertTrue(save.startswith(" 'Names have been drawn for ' || btrim(p_label) || '. "))
        self.assertTrue(take.startswith(" 'There''s been a change to the Secret Santa drawing for ' || d.label || '. "))
        for name in ("santa_save", "santa_take_out", "santa_wipe"):
            with self.subTest("follow-up " + name):
                self.assertIn(function(LATEST, name), self.sql)
        # the email: the subject and first line asked for
        mail = FN.split("\nfunction email(", 1)[1].split("\n}\n", 1)[0]
        self.assertIn("subject: changed ? `Secret Santa Drawing for PFML ${label}, changed` : `Secret Santa Drawing for PFML ${label}`,", mail)
        self.assertIn("`There's been a change to the Secret Santa drawing for ${label}.` : `Names have been drawn for ${label}.`", mail)
        self.assertIn("text: `${what} Sign in to PFML to see who you're picking a song for, and keep it to yourself.", mail)
        for text in (save, take, FN, js_body(read(SITE / "app.js"), "function renderSanta() {")):
            self.assertNotIn("your secret santa for ' ||", text.lower())
            self.assertNotIn("your secret santa for ${", text.lower())

    def test_throwing_a_draw_away_takes_only_its_own_notes(self):
        # the wipe found notes by how they open, which is by the label, and
        # two draws can share one: a dry run named "Round 13", thrown away,
        # would have emptied the real Round 13 draw's notes from every inbox
        # (2026-11-30; on the local Postgres it took 4 of 4). A note carries
        # its draw now, and goes with it.
        column = ("alter table public.member_messages add column if not exists draw_id text\n"
                  "  references public.santa_draws (id) on delete cascade;")
        for name, sql in (("schema", self.sql), ("the first migration", MIG), ("the follow-up", LATEST)):
            with self.subTest(name):
                self.assertIn(column, sql)
        # every note the database writes says whose it is
        writes = re.findall(r"insert into public\.member_messages \(([^)]*)\)", self.sql)
        self.assertEqual(writes, ["user_id, kind, body, link, draw_id"] * 2)
        self.assertIn("select s.giver, 'santa', note, './#santa', p_draw from public.santa_pairs s", function(self.sql, "santa_save"))
        self.assertIn("values (p_giver, 'santa', note, './#santa', p_draw);", function(self.sql, "santa_take_out"))
        # the wipe names one draw and nothing else: no label, no note's words
        wipe = function(self.sql, "santa_wipe")
        self.assertIn("delete from public.santa_draws where id = p_draw;", wipe)
        self.assertEqual(wipe.count("delete from"), 1)
        for gone in ("label", "body", "member_messages", "left("):
            with self.subTest(gone):
                self.assertNotIn(gone, wipe)
        self.assertIn(function(LATEST, "santa_wipe"), self.sql)

    def test_the_follow_up_places_the_notes_already_there(self):
        # a draw's own note by the instant they share (one transaction), a
        # later one only where a single draw could be its; never by guessing
        self.assertIn("where m.kind = 'santa' and m.draw_id is null and m.created_at = d.drawn_at\n", LATEST)
        self.assertIn("on x.created_at >= d.drawn_at\n", LATEST)
        self.assertIn("having count(*) = 1) one\n", LATEST)
        self.assertLess(LATEST.index("m.created_at = d.drawn_at"), LATEST.index("having count(*) = 1"))
        # it never deletes a note, and what it shows at the end is counts
        self.assertNotIn("delete from public.member_messages", LATEST)
        shown = LATEST[LATEST.rindex("\nselect "):]
        self.assertEqual(re.findall(r" as (\w+)", shown), ["draws", "notes_with_their_draw", "notes_left_alone"])
        self.assertNotRegex(shown, r"user_id|body|email|giver|competitor")

    def test_emailing_again_reads_only_the_picked_in_a_draw_not_revealed(self):
        fn = function(self.sql, "santa_emails_for")
        self.assertIn("where d.id = p_draw and d.revealed_at is null and m.competitor_id = any (p_players)", fn)
        self.assertIn("and (not d.dry_run or s.giver = d.drawn_by) and u.email is not null;", fn)
        self.assertIn("select u.email::text, d.label, d.dry_run from public.santa_draws d", fn)
        fix = read(ROOT / "supabase" / "migrations" / "2026-11-30_secret_santa_email_again.sql")
        self.assertIn(function(fix, "santa_emails_for"), self.sql)
        self.assertIn("revoke all on function public.santa_emails_for(text, text[]) from public, anon, authenticated;", fix)
        self.assertIn("grant execute on function public.santa_emails_for(text, text[]) to service_role;", fix)

    def test_an_email_address_comes_back_as_text(self):
        # Supabase's auth.users.email is varchar(255): returned where text was
        # promised, santa_take_out failed on the live database (2026-11-28)
        self.assertIn("select u.email::text from public.santa_draws d", function(self.sql, "santa_emails"))
        self.assertIn("(select u.email::text from auth.users u where u.id = p_giver)", function(self.sql, "santa_take_out"))
        fix = read(ROOT / "supabase" / "migrations" / "2026-11-28_secret_santa_email_type.sql")
        self.assertIn(function(fix, "santa_emails"), self.sql)
        # santa_take_out was replaced since, keeping the cast
        self.assertIn("(select u.email::text from auth.users u where u.id = p_giver)", function(fix, "santa_take_out"))
        self.assertIn(function(LATEST, "santa_take_out"), self.sql)

    def test_its_push_is_a_kind_the_notices_take(self):
        self.assertIn("check (kind in ('nudge_submit', 'nudge_vote', 'sitout', 'rotation', 'santa'));", MIG)

    def test_the_rehearsal_counts_its_checks(self):
        n = REHEARSAL.count("checks := checks + 1;")
        self.assertEqual(n, 16)
        self.assertIn(f'"Rehearsal passed: {n} checks held. Nothing was kept."', REHEARSAL)
        # two draws with one label, and one of them thrown away
        self.assertIn("n := public.santa_save('rehearsal-twin', 'Rehearsal Real', true, a, pairs);", REHEARSAL)
        self.assertLess(REHEARSAL.index("public.santa_save('rehearsal-twin'"), REHEARSAL.index("perform public.santa_wipe('rehearsal-twin');"))
        # it counts only its own draws: the league's real ones are there too,
        # and the first members it plays give in them
        for counted in ("public.santa_box(b) where draw_id like 'rehearsal-%'", "public.santa_box(a) where draw_id like 'rehearsal-%'",
                        "public.santa_status() where draw_id like 'rehearsal-%'"):
            with self.subTest(counted):
                self.assertIn(counted, REHEARSAL)
        self.assertNotRegex(REHEARSAL, r"from public\.santa_(box|status)\(\w*\)\)")
        # it never shows an address, even failing
        self.assertNotRegex(REHEARSAL, r"raise exception '[^']*%[^;]*email")


class TheFunction(unittest.TestCase):
    def test_the_key_lives_only_in_its_secret(self):
        self.assertIn('const key = await sealingKey(Deno.env.get("SANTA_KEY"));', FN)
        self.assertIn('if (raw.length !== 32) throw new Error("SANTA_KEY must be 32 bytes, in base64");', FN)
        # nothing that looks like a key written down
        self.assertNotRegex(FN, r"[A-Za-z0-9+/]{43}=")

    def test_each_box_is_sealed_to_its_draw_and_giver(self):
        seal, unseal = fn_body("seal"), fn_body("unseal")
        for body in (seal, unseal):
            self.assertIn('const bound = new TextEncoder().encode(draw + "|" + giver);', body)
            self.assertIn('name: "AES-GCM"', body)
            self.assertIn("additionalData: bound", body)
        self.assertIn("const iv = crypto.getRandomValues(new Uint8Array(12));", seal)

    def test_the_draw_is_one_loop_from_real_randomness(self):
        self.assertNotIn("Math.random", FN)
        loop = FN.split("function drawLoop(ids) {", 1)[1].split("\n}\n", 1)[0]
        self.assertIn("const j = randomBelow(i + 1);", loop)
        self.assertIn("giftee: order[(i + 1) % order.length]", loop)
        below = FN.split("function randomBelow(n) {", 1)[1].split("\n}\n", 1)[0]
        self.assertIn("crypto.getRandomValues(buf);", below)
        self.assertIn("if (buf[0] < limit) return buf[0] % n;", below)

    def test_the_core_is_marked_for_the_browser_check(self):
        # README, Secret Santa: the core between these lines runs in a browser too
        self.assertEqual(FN.count("// ---- core: plain JavaScript"), 1)
        self.assertEqual(FN.count("// ---- end core ----"), 1)
        core = FN.split("// ---- core: plain JavaScript", 1)[1].split("// ---- end core ----", 1)[0]
        for name in ("b64", "unb64", "randomBelow", "drawLoop", "sealingKey", "seal", "unseal"):
            self.assertIn(f"function {name}(", core)
        self.assertNotRegex(core, r"\)\s*:\s*\w|: (string|number|boolean)\b")   # no TypeScript in it

    def test_members_only_and_the_admin_for_changes(self):
        serve = FN.split("Deno.serve(", 1)[1]
        self.assertIn('return reply({ error: "members only" }, 401, origin);', serve)
        self.assertLess(serve.index('"members only"'), serve.index("await req.json()"))
        self.assertIn('if ((await asCaller("is_admin", authorization!)) !== true) return reply({ error: "the admin only" }, 403, origin);', serve)
        self.assertLess(serve.index('"the admin only"'), serve.index("await draw(body, me, key)"))

    def test_a_member_gets_only_their_own_until_the_reveal(self):
        self.assertIn('await rpc("santa_box", { p_user: me });', fn_body("mine"))
        reveal = fn_body("reveal")
        self.assertIn('await asCaller("santa_status", authorization);', reveal)
        self.assertLess(reveal.index("s.revealed_at"), reveal.index("await openAll(id, key)"))

    def test_no_pair_in_a_log_an_email_or_a_push(self):
        # every log line, each saying only what went wrong
        self.assertEqual(sorted(re.findall(r"console\.\w+\(([^;]*)\);", FN)),
                         sorted(["\"a box wouldn't open\"", "`email: ${res.status}`", "String(e instanceof Error ? e.message : e)"]))
        email = FN.split("\nfunction email(", 1)[1].split("\n}\n", 1)[0]
        self.assertTrue(email.startswith("from: string, to: string, label: string, dry: boolean, changed: boolean)"))
        self.assertNotRegex(email, r"giftee|competitor|names?\b")

    def test_a_draws_emails_go_in_one_batch(self):
        # one request each went past Resend's 10 a second: 9 of Round 13's 19
        # were refused with 429 (2026-11-30)
        send = FN.split("async function sendEmails(", 1)[1].split("\n}\n", 1)[0]
        self.assertIn('await fetch("https://api.resend.com/emails/batch", {', send)
        self.assertIn("for (let i = 0; i < to.length; i += 100) {", send)
        self.assertIn("const batch = to.slice(i, i + 100).map((t) => email(from, t, label, dry, changed));", send)
        self.assertIn("body: JSON.stringify(batch),", send)
        # only a 429 tries again (it was refused, so nobody gets two), 3 tries at most
        self.assertIn("if (res.status !== 429 || tries >= 3) break;", send)
        self.assertNotIn('api.resend.com/emails"', FN)   # no one-at-a-time sends left
        draw = FN.split("async function draw(", 1)[1].split("\n}\n", 1)[0]
        self.assertIn("const emailed = await sendEmails(emails.map((e) => e.email), label, dry, false);", draw)

    def test_email_again_only_the_admins_picks(self):
        # asked 2026-11-30: the admin ticks who missed theirs; nobody gets two
        again = FN.split("async function emailAgain(", 1)[1].split("\n}\n", 1)[0]
        self.assertIn('await rpc("santa_emails_for", { p_draw: id, p_players: players });', again)
        self.assertIn("players.length < 1 || players.length > 100 || new Set(players).size !== players.length", again)
        self.assertIn("await sendEmails(rows.map((r) => r.email), rows[0].label, rows[0].dry_run, false);", again)
        serve = FN.split("Deno.serve(", 1)[1]
        self.assertIn('if (action === "draw" || action === "takeout" || action === "email") {\n'
                      '      if ((await asCaller("is_admin", authorization!)) !== true) return reply({ error: "the admin only" }, 403, origin);\n'
                      '      if (action === "email") return reply(await emailAgain(body), 200, origin);', serve)

    def test_its_email_comes_from_the_shared_sender_not_the_reminders(self):
        # REMINDERS_FROM would switch every member's reminder emails on
        self.assertIn('Deno.env.get("EMAIL_FROM")', FN)
        self.assertNotIn("REMINDERS_FROM", FN)


class ThePages(unittest.TestCase):
    def setUp(self):
        self.app = read(SITE / "app.js")

    def test_home_shows_your_own_and_the_reveal(self):
        home = read(SITE / "index.html")
        self.assertIn('<section class="shell announce" id="santa" hidden></section>\n  <section class="shell announce" id="announceBox" hidden></section>', home)
        self.assertIn("renderSanta();", js_body(self.app, "function initHome() {"))
        draw = js_body(self.app, "function renderSanta() {")
        # the function is asked only when there's something to unseal
        self.assertIn('open.length ? PFML.api.santa("mine") : { draws: [] }', draw)
        self.assertLess(draw.index("PFML.api.santaStatus()"), draw.index('PFML.api.santa("mine")'))
        self.assertIn('return \'<a href="profile?p=\' + encodeURIComponent(id) + \'">\' + esc(names[id] || "A member") + "</a>";', draw)
        self.assertIn("esc(d.label)", draw)

    def test_your_giftee_goes_in_the_rounds_tile(self):
        # asked 2026-11-30: inside the round's tile, not a card of its own,
        # and only who it is, linked: the prompt says the rest
        draw = js_body(self.app, "function renderSanta() {")
        self.assertIn("homeTilesReady\n      ]).then(function (res) {", draw)
        self.assertIn(r"var n = /^Round (\d+)$/i.exec(String(d.label).trim());", draw)
        self.assertIn("""document.querySelector('.material-card[data-round="' + Number(n[1]) + '"]')""", draw)
        self.assertIn('tile.insertBefore(el("div", null, giftLine(d)).firstChild, tile.querySelector(".material-links"));', draw)
        self.assertIn('"Your giftee: <b>" + who(d.giftee) + "</b>"', draw)
        for gone in ("Find one you think", "Only you can see this", "Your gift note"):
            with self.subTest(gone):
                self.assertNotIn(gone, draw)
        # each tile says which round it is, and the line waits for the tiles
        self.assertIn("""'<article class="material-card" data-round="' + n + '">'""",
                      js_body(self.app, "function roundTile(season, n, r, submit) {"))
        home = js_body(self.app, "function initHome() {")
        self.assertIn("homeTilesDone(renderHomeRounds(index));", home)
        self.assertIn("homeTilesDone();   // no tiles", home)
        self.assertIn('return PFML.loadJSON("round_material.json")', js_body(self.app, "function renderHomeRounds(index) {"))

    def test_the_inbox_takes_notes_from_the_site(self):
        account = read(SITE / "account.js")
        self.assertIn('typeof api().myMessages === "function" ? api().myMessages().catch(function () { return []; }) : []', account)
        note = js_body(account, "function messageHtml(item, fresh) {")
        self.assertIn("esc(item.body)", note)
        # a link only to a page of the site, never wherever a row says
        self.assertIn('var link = /^\\.\\/(#[a-z-]+)?$/.test(item.link || "") ? item.link : "";', note)

    def test_the_draw_box_is_the_admins_alone(self):
        html = read(SITE / "commissioner.html")
        self.assertIn('<section class="shell block" id="cmSanta" data-panel="people" hidden></section>', html)
        admin = read(SITE / "santa-admin.js")
        boot = js_body(admin, "function boot() {")
        self.assertIn('if (!box || !PFML.member || PFML.member.role !== "admin" || typeof PFML.api.santaDraws !== "function") return;', boot)
        # a dry run unless the admin says otherwise, and asked first either way
        self.assertIn('<input type="checkbox" name="dry" checked>', admin)
        draw = js_body(admin, "function onDraw(ev) {")
        self.assertLess(draw.index("ask(b, dry"), draw.index('api().santa("draw"'))
        self.assertIn('api().santa("draw", { draw: id, label: label, players: players, dry: dry })', draw)

    def test_email_again_starts_with_nobody_ticked_and_asks(self):
        admin = read(SITE / "santa-admin.js")
        picker = js_body(admin, "function againPicker(names) {")
        self.assertIn('<input type="checkbox" name="again" value="\' + esc(p.competitorId) + \'">', picker)
        self.assertNotIn("checked", picker)
        self.assertIn('(d.revealed_at ? "" : againPicker(names))', admin)
        again = js_body(admin, "function emailAgain(li, b, id, label) {")
        self.assertIn('if (!ticked.length) { say("Tick who to email first."); return; }', again)
        self.assertLess(again.index("ask(b, "), again.index('api().santa("email"'))
        self.assertIn('api().santa("email", { draw: id, players: ticked.map(function (x) { return x.value; }) })', again)
        # unticked once sent, so a second tap can't send them another
        self.assertIn("ticked.forEach(function (x) { x.checked = false; });", again)

    def test_the_pages_call_the_function_by_its_name(self):
        auth = read(SITE / "auth.js")
        self.assertIn('client.functions.invoke("santa", { body: body })', auth)
        self.assertTrue((ROOT / "supabase" / "functions" / "santa" / "index.ts").exists())

    def test_the_site_says_so(self):
        self.assertIn("Secret Santa", read(SITE / "features.html"))
        privacy = read(SITE / "privacy.html")
        self.assertIn("<p>For a Secret Santa round,", privacy)
        para = privacy.split("<p>For a Secret Santa round,", 1)[1].split("</p>", 1)[0]
        for needle in ("scrambled", "an email to the address you sign in with", "none of them says the name"):
            self.assertIn(needle, para)


if __name__ == "__main__":
    unittest.main()
