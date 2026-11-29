"""Each round's own rules (README, Each round's own rules; asked
2026-11-28): every round in a season set up on the site starts from the
season's settings, and whatever a commissioner sets differently for it is
its own, kept when the season's change. The database rules as text (there's
no Postgres here; supabase/checks/2026-11-28_round_rules_rehearsal.sql plays
them in the real database and rolls back), and the page wiring (checked in a
browser)."""
import re
import unittest

from support import ROOT
from test_reminders import js_body
from test_submissions import function, read, schema

SITE = ROOT / "site"
MIGRATION = ROOT / "supabase" / "migrations" / "2026-11-28_round_rules.sql"
REHEARSAL = ROOT / "supabase" / "checks" / "2026-11-28_round_rules_rehearsal.sql"
RULES = ("songs_per_round", "point_budget", "max_per_track", "nonvoters_keep_points", "downvotes",
         "max_down_per_track", "services", "repeat_rule")


class TheDatabase(unittest.TestCase):
    def setUp(self):
        self.sql = schema()
        self.update = function(self.sql, "update_site_season")

    def test_the_migration_is_in_the_schema(self):
        mig = read(MIGRATION)
        self.assertIn(mig[mig.index("-- A season's change, as before"):], self.sql)

    def test_a_season_change_reaches_only_rounds_still_on_its_setting(self):
        # the season as it was, read before it changes
        self.assertLess(self.update.index("select * into o from public.site_seasons where key = p_key for update;"),
                        self.update.index("update public.site_seasons set"))
        for rule in ("nonvoters_keep_points", "repeat_rule"):
            with self.subTest(rule):
                self.assertIn(f"case when r.{rule} = o.{rule}", self.update)
                self.assertIn(f"then s.{rule} else r.{rule} end", self.update)
        for rule, alias in (("point_budget", "budget"), ("downvotes", "down")):
            with self.subTest(rule):
                self.assertIn(f"case when x.{rule} = o.{rule} then s.{rule} else x.{rule} end as {alias}", self.update)
        self.assertIn("services = case when r.services @> o.services and r.services <@ o.services then s.services else r.services end,", self.update)
        self.assertIn("where season_key = p_key and now() < opens_at and songs_per_round = o.songs_per_round;", self.update)
        # never a whole-season copy over every round
        self.assertNotIn("set point_budget = s.point_budget", self.update)

    def test_most_on_one_song_is_held_to_the_rounds_own_points(self):
        self.assertIn("max_per_track = least(case when r.max_per_track = o.max_per_track then s.max_per_track else r.max_per_track end, n.budget),",
                      self.update)
        self.assertRegex(self.update, r"max_down_per_track = least\(case when r\.max_down_per_track = o\.max_down_per_track\s+"
                                      r"then s\.max_down_per_track else r\.max_down_per_track end, n\.down\),")
        for name, src in (("create_site_season", "own"), ("add_site_season_round", "p_rules")):
            with self.subTest(name):
                fn = function(self.sql, name)
                self.assertIn(f"least(coalesce(({src}->>'max_per_track')::smallint, s.max_per_track), budget)", fn)
                self.assertIn(f"least(coalesce(({src}->>'max_down_per_track')::smallint, s.max_down_per_track), down)", fn)

    def test_a_new_round_takes_what_it_sets_and_the_season_for_the_rest(self):
        for name, src in (("create_site_season", "own"), ("add_site_season_round", "p_rules")):
            with self.subTest(name):
                fn = function(self.sql, name)
                read_keys = set(re.findall(rf"{src}(?:->>|->)'(\w+)'", fn))
                self.assertEqual(read_keys, set(RULES) | {"submit_days", "vote_days"})
                for rule in ("songs_per_round", "nonvoters_keep_points"):
                    self.assertRegex(fn, rf"coalesce\(\({src}->>'{rule}'\)::\w+, s\.{rule}\)")

    def test_a_rounds_days_are_checked_and_lay_it_out(self):
        add = function(self.sql, "add_site_season_round")
        self.assertIn("if (sd is not null and sd not between 1 and 14) or (vd is not null and vd not between 1 and 14) then", add)
        self.assertLess(add.index("not between 1 and 14"), add.index("insert into public.site_rounds"))
        self.assertIn("closes := public.site_add_days(opens, coalesce(sd, s.submit_days));", add)
        self.assertIn("public.site_add_days(closes, coalesce(vd, s.vote_days)),", add)
        create = function(self.sql, "create_site_season")
        self.assertIn("where (e->'rules'->>'submit_days')::smallint not between 1 and 14", create)
        self.assertLess(create.index("not between 1 and 14"), create.index("insert into public.site_seasons"))

    def test_adding_a_round_takes_rules_and_the_old_call_still_works(self):
        self.assertIn("drop function if exists public.add_site_season_round(text, text, text);", read(MIGRATION))
        self.assertIn("create or replace function public.add_site_season_round(p_key text, p_name text, p_prompt text, "
                      "p_rules jsonb default '{}'::jsonb)", self.sql)
        # the drop comes before the new one, which is the last word
        self.assertLess(self.sql.rindex("drop function if exists public.add_site_season_round(text, text, text);"),
                        self.sql.rindex("create or replace function public.add_site_season_round("))
        self.assertIn("revoke all on function public.add_site_season_round(text, text, text, jsonb) from public, anon;", self.sql)
        self.assertIn("grant execute on function public.add_site_season_round(text, text, text, jsonb) to authenticated;", self.sql)

    def test_the_rehearsal_keeps_nothing_and_plays_the_real_role(self):
        script = read(REHEARSAL)
        self.assertTrue(script.rstrip().endswith("raise exception 'Rehearsal passed: % checks held. Nothing was kept.', checks;\nend $$;"))
        self.assertNotRegex(script, r"(?i)\bcommit\b")
        self.assertIn("execute 'set local role authenticated';", script)
        self.assertEqual(script.count("checks := checks + 1;"), 12)


class ThePages(unittest.TestCase):
    def setUp(self):
        self.seasons = read(SITE / "seasons.js")

    def test_the_page_and_the_database_know_the_same_rules(self):
        keys = re.search(r"var RULE_KEYS = \[(.*?)\];", self.seasons, re.S).group(1)
        self.assertEqual(set(re.findall(r'"(\w+)"', keys)), set(RULES))

    def test_only_what_differs_from_the_season_is_a_rounds_own(self):
        own = js_body(self.seasons, "function ownRules(r, s) {")
        self.assertIn("if (r[k] !== undefined && !sameRule(r[k], s[k])) out[k] = r[k];", own)
        # services compare as a set
        self.assertIn(".slice().sort().join()", js_body(self.seasons, "function sameRule(a, b) {"))
        both = js_body(self.seasons, "function withOwn(s, own) {")
        self.assertIn("r.max_per_track = Math.min(r.max_per_track, r.point_budget);", both)
        self.assertIn("r.max_down_per_track = Math.min(r.max_down_per_track, r.downvotes);", both)

    def test_the_setup_sends_each_rounds_own(self):
        make = js_body(self.seasons, "function roundForCreate(r, roster, d) {")
        self.assertIn("var own = ownRules(withOwn(d, r.rules), d);", make)
        self.assertIn("if (Object.keys(own).length) out.rules = own;", make)
        self.assertIn("rounds: d.rounds.map(function (r) { return roundForCreate(r, roster, d); })", js_body(self.seasons, "function create() {"))
        self.assertIn('mine = readOwn($("cmNew-rrules"), d);', self.seasons)

    def test_adding_and_editing_a_round_send_its_rules(self):
        submit = js_body(self.seasons, "function onSubmit(ev) {")
        self.assertIn("var mine = readOwn(form, season || {});", submit)
        self.assertIn("api().addSiteSeasonRound(key, name, form.elements.prompt.value.trim(), mine.own)", submit)
        self.assertIn("RULE_KEYS.forEach(function (k) { if (own.rules[k] !== undefined) fields[k] = own.rules[k]; });", submit)
        self.assertIn('p_rules: rules || {}', js_body(read(SITE / "auth.js"), "addSiteSeasonRound: function (key, name, prompt, rules) {"))

    def test_a_round_that_has_opened_keeps_its_songs(self):
        fields = js_body(self.seasons, "function votesFields(s, id, opts) {")
        self.assertIn("(round && !opts.songs ? \"\" :", fields)
        self.assertIn("songs_per_round: f.songs_per_round ? +f.songs_per_round.value : undefined,",
                      js_body(self.seasons, "function readVotes(f) {"))

    def test_every_new_round_form_starts_from_the_season(self):
        self.assertIn('roundRulesFields(withOwn(s, {}), s, "cmAdd-" + esc(s.key) + "-r", true)', js_body(self.seasons, "function seasonPanel(s) {"))
        self.assertIn('roundRulesFields(withOwn(d, {}), d, "cmNew-r", true)', js_body(self.seasons, "function drawWizard() {"))

    def test_the_preview_uses_each_rounds_own_days(self):
        self.assertIn("schedule(first, d.rounds.map(function (r) { return roundDays(r, d); }))", js_body(self.seasons, "function previewHtml(d) {"))


if __name__ == "__main__":
    unittest.main()
