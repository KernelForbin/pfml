"""scripts/build.py: the scoring rules the site shows. Offline, made-up data."""
import contextlib
import io
import json
import os
import re
import subprocess
import sys
import textwrap
import unittest
from unittest import mock

from support import ROOT, build, make_season, publish, quiet, sandbox, uri

# One round, four players. a and b tie on 3; Dan's row on c is 0 points
# with a comment, which is a comment, not a vote.
TIE_ROUND = {
    "id": "r1", "name": "Round One", "created": "2025-01-01T00:00:00Z",
    "subs": [("a", "p1"), ("b", "p2"), ("c", "p3"), ("d", "p4")],
    "votes": [("p1", "b", 2), ("p1", "c", 1),
              ("p2", "a", 2), ("p2", "c", 1),
              ("p3", "a", 1), ("p3", "b", 1), ("p3", "d", 1),
              ("p4", "c", 0, "nice pick")],
}
# A second round: e (Ann) and f (Ben) tie on 3.
SECOND_ROUND = {
    "id": "r2", "name": "Round Two", "created": "2025-01-08T00:00:00Z",
    "subs": [("e", "p1"), ("f", "p2")],
    "votes": [("p3", "e", 2), ("p3", "f", 1), ("p4", "e", 1), ("p4", "f", 2)],
}


def song(data, track):
    for r in data["rounds"]:
        for s in r["songs"]:
            if s["spotifyId"] == track:
                return s
    raise KeyError(track)


def player(data, pid):
    return next(p for p in data["standings"] if p["id"] == pid)


def dd_request(round_id, track, submitter, decision="accepted"):
    return {"roundId": round_id, "spotifyUri": uri(track), "submitterId": submitter, "decision": decision}


class Scoring(unittest.TestCase):
    def build(self, rounds, **kw):
        with sandbox() as root, quiet():
            folder = make_season(root / "data" / "season1", rounds, **kw)
            data, _ = build.build_season(folder, "season1", "Season 1")
        return data

    def test_zero_point_row_is_a_comment_not_a_vote(self):
        c = song(self.build([TIE_ROUND]), "c")
        self.assertEqual(c["points"], 2)
        self.assertEqual(sorted(v[0] for v in c["votes"]), ["p1", "p2"])
        self.assertIn("p4", [x["voterId"] for x in c["comments"]])

    def test_comment_id_is_round_track_voter(self):
        # Member votes, reactions and replies in Supabase are keyed on this.
        c = song(self.build([TIE_ROUND]), "c")
        self.assertEqual(c["comments"][0]["id"], "r1|spotify:track:c|p4")

    def test_equal_points_share_a_place_in_a_round(self):
        data = self.build([TIE_ROUND])
        places = {s["spotifyId"]: s["place"] for s in data["rounds"][0]["songs"]}
        self.assertEqual(places, {"a": 1, "b": 1, "c": 3, "d": 4})

    def test_standings_ties_share_a_place_and_are_flagged(self):
        data = self.build([TIE_ROUND])
        ranks = {p["id"]: (p["rank"], p["tied"]) for p in data["standings"]}
        self.assertEqual(ranks, {"p1": (1, True), "p2": (1, True), "p3": (3, False), "p4": (4, False)})

    def test_daily_double_doubles_the_total_not_the_round_score(self):
        data = self.build([TIE_ROUND, SECOND_ROUND],
                          daily_doubles={"reviewedRounds": [], "requests": [dd_request("r2", "e", "p1")]})
        ann = player(data, "p1")
        self.assertEqual(ann["points"], 3 + 3 + 3)
        self.assertEqual(ann["avgPerSubmission"], 3.0)
        self.assertEqual(song(data, "e")["points"], 3)
        self.assertEqual(song(data, "e")["dailyDouble"], {"bonus": 3})

    def test_second_daily_double_by_the_same_player_is_ignored(self):
        data = self.build([TIE_ROUND, SECOND_ROUND], daily_doubles={
            "reviewedRounds": [], "requests": [dd_request("r1", "a", "p1"), dd_request("r2", "e", "p1")]})
        self.assertEqual(player(data, "p1")["points"], 9)
        self.assertEqual(player(data, "p1")["dailyDouble"]["roundId"], "r1")
        self.assertNotIn("dailyDouble", song(data, "e"))

    def test_rejected_daily_double_is_not_applied(self):
        data = self.build([TIE_ROUND, SECOND_ROUND], daily_doubles={
            "reviewedRounds": [], "requests": [dd_request("r2", "e", "p1", decision="rejected")]})
        self.assertEqual(player(data, "p1")["points"], 6)

    def test_daily_double_matching_no_submission_stops_the_build(self):
        with self.assertRaises(SystemExit):
            self.build([TIE_ROUND], daily_doubles={"reviewedRounds": [],
                                                    "requests": [dd_request("r1", "nope", "p1")]})

    def test_unreadable_daily_double_file_stops_the_build(self):
        with self.assertRaises(SystemExit):
            self.build([TIE_ROUND], daily_doubles="{not json")

    def assert_stops(self, daily_doubles, says):
        with self.assertRaises(SystemExit) as cm:
            self.build([TIE_ROUND, SECOND_ROUND], daily_doubles=daily_doubles)
        self.assertIn(says, str(cm.exception))

    def test_a_misspelled_decision_stops_the_build(self):
        # "Accepted" used to be skipped silently, dropping the bonus
        for decision in ("Accepted", "accept", None):
            req = dd_request("r2", "e", "p1", decision=decision)
            self.assert_stops({"reviewedRounds": [], "requests": [req]}, "requests[0] has decision")

    def test_an_accepted_request_missing_a_field_stops_the_build(self):
        for field in ("roundId", "spotifyUri", "submitterId"):
            req = dd_request("r2", "e", "p1")
            del req[field]
            self.assert_stops({"reviewedRounds": [], "requests": [req]}, f"has no {field}")

    def test_a_badly_shaped_file_stops_the_build_with_a_message(self):
        self.assert_stops([], "expected an object")
        self.assert_stops({"requests": {}}, "\"requests\" must be a list")
        self.assert_stops({"reviewedRounds": ["r1"]}, "reviewedRounds[0] needs a \"roundId\"")
        self.assert_stops({"requests": ["r1"]}, "requests[0] must be an object")

    def test_a_rejected_request_needs_no_track_details(self):
        data = self.build([TIE_ROUND, SECOND_ROUND], daily_doubles={
            "reviewedRounds": [{"roundId": "r1"}], "requests": [{"decision": "rejected", "reason": "second one"}]})
        self.assertEqual(player(data, "p1")["points"], 6)

    def test_blowout_is_hidden_when_no_round_was_won_by_more_than_the_closest(self):
        self.assertNotIn("blowoutRound", self.build([TIE_ROUND])["highlights"])

    def test_blowout_names_the_widest_winning_margin(self):
        wide = {"id": "r2", "name": "Round Two", "created": "2025-01-08T00:00:00Z",
                "subs": [("e", "p1"), ("f", "p2")],
                "votes": [("p3", "e", 3), ("p4", "e", 2), ("p4", "f", 1)]}
        blowout = self.build([TIE_ROUND, wide])["highlights"]["blowoutRound"]
        self.assertEqual((blowout["name"], blowout["margin"]), ("Round Two", 4))

    def test_album_art_comes_from_the_cache_and_is_optional(self):
        with sandbox() as root, quiet():
            (root / "data" / "track_art.json").write_text(json.dumps({"a": "https://img.example/a.jpg"}))
            folder = make_season(root / "data" / "season1", [TIE_ROUND])
            data, _ = build.build_season(folder, "season1", "Season 1")
        self.assertEqual(song(data, "a")["art"], "https://img.example/a.jpg")
        self.assertIsNone(song(data, "b")["art"])


class ReadCsv(unittest.TestCase):
    def test_line_breaks_inside_cells_become_lf(self):
        # A Windows checkout hands the build CRLF; the Linux deploy sees LF.
        with sandbox() as root:
            p = root / "votes.csv"
            p.write_bytes(b'Comment,Round ID\r\n"line one\r\nline two",r1\r\n')
            rows = build.read_csv(p)
        self.assertEqual(rows[0]["Comment"], "line one\nline two")


class Main(unittest.TestCase):
    def test_writes_season_page_and_names_every_co_leader(self):
        with sandbox() as root, quiet():
            (root / "site" / "season.template.html").write_text(
                "<title>{{TITLE}}</title><body data-season-key=\"{{SEASON_KEY}}\">{{LABEL}}", encoding="utf-8")
            make_season(root / "data" / "season1", [TIE_ROUND])
            build.main()
            page = (root / "site" / "season1.html").read_text(encoding="utf-8")
            index = json.loads((root / "site" / "data" / "index.json").read_text(encoding="utf-8"))
        self.assertEqual(page, '<title>PFML - Season 1</title><body data-season-key="season1">Season 1')
        self.assertEqual(index["seasons"][0]["leaderNames"], ["Ann", "Ben"])

    def test_latest_round_is_reported_without_a_guessed_phase(self):
        # Music League's export only holds finished rounds, so the build
        # can't know an unfinished round's phase. It once labelled the
        # latest round "Voting" because it had votes, which every exported
        # round does; finished seasons read "Voting" too.
        with sandbox() as root, quiet():
            make_season(root / "data" / "season1", [TIE_ROUND, SECOND_ROUND])
            build.main()
            index = json.loads((root / "site" / "data" / "index.json").read_text(encoding="utf-8"))
        live = index["seasons"][0]["liveRound"]
        self.assertEqual((live["number"], live["name"], live["id"]), (2, "Round Two", "r2"))
        self.assertNotIn("phase", live)

    def test_the_latest_rounds_podium_goes_to_homes_results_tile(self):
        # Round Two: e (Ann) and f (Ben) share first on 3
        with sandbox() as root, quiet():
            make_season(root / "data" / "season1", [TIE_ROUND, SECOND_ROUND])
            build.main()
            index = json.loads((root / "site" / "data" / "index.json").read_text(encoding="utf-8"))
        podium = index["seasons"][0]["liveRound"]["podium"]
        self.assertEqual([(t["place"], t["submitterName"], t["points"]) for t in podium], [(1, "Ann", 3), (1, "Ben", 3)])
        self.assertEqual(set(podium[0]), {"place", "title", "artistText", "submitterName", "points"})
        # Round One alone: Ann and Ben share first, Cat third, Dan fourth stays off
        with sandbox() as root, quiet():
            make_season(root / "data" / "season1", [TIE_ROUND])
            build.main()
            index = json.loads((root / "site" / "data" / "index.json").read_text(encoding="utf-8"))
        self.assertEqual([(t["place"], t["submitterName"]) for t in index["seasons"][0]["liveRound"]["podium"]],
                         [(1, "Ann"), (1, "Ben"), (3, "Cat")])

    def test_a_round_is_stamped_when_a_build_first_finds_it_and_keeps_that_time(self):
        # asked 2026-11-17: Home shows a round's results for 24 hours from
        # when the data came in, which the export can't say
        def live():
            index = json.loads((root / "site" / "data" / "index.json").read_text(encoding="utf-8"))
            return index["seasons"][0]["liveRound"]
        with sandbox() as root, quiet():
            make_season(root / "data" / "season1", [TIE_ROUND])
            build.main()
            self.assertNotIn("seenAt", live(), "no earlier index to compare with: no stamp")
            build.main()
            self.assertNotIn("seenAt", live(), "the same round again is not new")
            make_season(root / "data" / "season1", [TIE_ROUND, SECOND_ROUND])
            build.main()
            seen = live()["seenAt"]
            self.assertRegex(seen, r"^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$")
            with mock.patch.object(build, "datetime") as clock:
                clock.now.return_value = build.datetime(2099, 1, 1, tzinfo=build.timezone.utc)
                build.main()
            self.assertEqual(live()["seenAt"], seen, "kept while it stays the latest round")
            make_season(root / "data" / "season2", [TIE_ROUND])
            build.main()
            index = json.loads((root / "site" / "data" / "index.json").read_text(encoding="utf-8"))
            self.assertIn("seenAt", index["seasons"][1]["liveRound"], "a new season's first round is new too")
            self.assertEqual(index["seasons"][0]["liveRound"]["seenAt"], seen)

    def test_the_top_three_places_go_to_homes_current_season_card(self):
        # Ann and Ben share first, Cat is third, Dan fourth stays off
        with sandbox() as root, quiet():
            make_season(root / "data" / "season1", [TIE_ROUND])
            build.main()
            index = json.loads((root / "site" / "data" / "index.json").read_text(encoding="utf-8"))
        self.assertEqual(index["seasons"][0]["top"], [
            {"name": "Ann", "points": 3, "rank": 1, "tied": True},
            {"name": "Ben", "points": 3, "rank": 1, "tied": True},
            {"name": "Cat", "points": 2, "rank": 3, "tied": False}])

    def test_the_players_taking_part_are_the_latest_rounds_submitters(self):
        # The Submit page's "x/20 submitted" counts out of these. Round One
        # had four players, Round Two only Ann and Ben.
        with sandbox() as root, quiet():
            make_season(root / "data" / "season1", [TIE_ROUND, SECOND_ROUND])
            build.main()
            index = json.loads((root / "site" / "data" / "index.json").read_text(encoding="utf-8"))
        self.assertEqual(index["seasons"][0]["activePlayers"], [{"id": "p1", "name": "Ann"}, {"id": "p2", "name": "Ben"}])

    def test_the_players_taking_part_are_in_alphabetical_order_whatever_the_case(self):
        # "josh storm" is lowercase in the real export; a plain sort put him last
        round_ = dict(SECOND_ROUND, subs=[("e", "p2"), ("f", "p1")])
        with sandbox() as root, quiet():
            make_season(root / "data" / "season1", [round_], players={"p1": "ann", "p2": "Ben", "p3": "Cat", "p4": "Dan"})
            build.main()
            index = json.loads((root / "site" / "data" / "index.json").read_text(encoding="utf-8"))
        self.assertEqual([p["name"] for p in index["seasons"][0]["activePlayers"]], ["ann", "Ben"])


class CareerScore(unittest.TestCase):
    """Score = 20 x points per round played + 3/2/1 per round finish +
    6/4/2 per finished season's podium; scored from 10 rounds played.
    Season 1 here is TIE_ROUND + SECOND_ROUND; Season 2 (the newest, so
    not finished) repeats SECOND_ROUND."""

    def career(self, min_rounds=None):
        with sandbox() as root, quiet():
            s1, _ = build.build_season(make_season(root / "data" / "season1", [TIE_ROUND, SECOND_ROUND]), "season1", "Season 1")
            s2, _ = build.build_season(make_season(root / "data" / "season2", [SECOND_ROUND]), "season2", "Season 2")
        if min_rounds is None:
            return build.build_career([s1, s2])
        with mock.patch.object(build, "MIN_SCORED_ROUNDS", min_rounds):
            return build.build_career([s1, s2])

    def player(self, c, pid):
        return next(p for p in c["players"] if p["id"] == pid)

    def test_score_adds_its_three_parts(self):
        ann = self.player(self.career(min_rounds=1), "p1")
        # 9 points over 3 rounds; won a, e and e again (ties share 1st);
        # tied 1st in Season 1
        self.assertEqual(ann["rounds"], 3)
        self.assertEqual(ann["avgSeason"], 60.0)
        self.assertEqual(ann["roundFinishes"], {"first": 3, "second": 0, "third": 0})
        self.assertEqual(ann["roundBonus"], 9)
        self.assertEqual(ann["seasonBonus"], 6)
        self.assertEqual(ann["careerScore"], 75.0)

    def test_third_places_and_a_season_bronze(self):
        cat = self.player(self.career(min_rounds=1), "p3")
        # 2 points in 1 round, 3rd in it, 3rd in Season 1
        self.assertEqual((cat["avgSeason"], cat["roundBonus"], cat["seasonBonus"], cat["careerScore"]), (40.0, 1, 2, 43.0))

    def test_the_newest_season_podium_does_not_count_yet(self):
        # Ann and Ben also share 1st in Season 2, which is still the newest.
        ann = self.player(self.career(min_rounds=1), "p1")
        self.assertEqual([s["key"] for s in ann["seasonPodiums"]], ["season1"])

    def test_too_few_rounds_means_no_score_and_the_bottom_of_the_table(self):
        c = self.career(min_rounds=2)
        order = [(p["id"], p["rated"], p["careerScore"]) for p in c["players"]]
        self.assertEqual(order[:2], [("p1", True, 75.0), ("p2", True, 75.0)])
        self.assertEqual({(pid, rated, score) for pid, rated, score in order[2:]},
                         {("p3", False, None), ("p4", False, None)})
        self.assertEqual(c["highlights"]["topScore"]["careerScore"], 75.0)
        self.assertEqual(c["highlights"]["topScore"]["tiedWith"], ["Ben"])

    def test_ranked_by_score_not_by_rounds_played(self):
        # Built by hand so more rounds and a higher score point opposite
        # ways: Xan 10 rounds / 200 points, Yul 12 rounds / 120 points,
        # Zed 3 rounds (unscored). No places or podiums, just the average.
        def standing(pid, name, pts, subs):
            return {"id": pid, "name": name, "points": pts, "roundsWon": 0, "podiums": 0,
                    "submissions": subs, "rank": 9, "tied": False}
        season = {"key": "season1", "label": "Season 1", "rounds": [{"songs": []}], "voters": [],
                  "competitors": [{"id": "x", "name": "Xan"}, {"id": "y", "name": "Yul"}, {"id": "z", "name": "Zed"}],
                  "standings": [standing("y", "Yul", 120, 12), standing("x", "Xan", 200, 10), standing("z", "Zed", 90, 3)]}
        with quiet():
            c = build.build_career([season])
        self.assertEqual([(p["name"], p["careerScore"]) for p in c["players"]],
                         [("Xan", 400.0), ("Yul", 200.0), ("Zed", None)])

    @staticmethod
    def seasons_with_voters(*seasons):
        """Hand-made seasons for the all-time Tastemaker award: each is
        {name: (rounds where their biggest vote won, rounds voted)}."""
        out = []
        for n, voters in enumerate(seasons, 1):
            out.append({"key": f"season{n}", "label": f"Season {n}", "rounds": [{"songs": []}],
                        "competitors": [{"id": v, "name": v} for v in voters],
                        "standings": [{"id": v, "name": v, "points": 1, "roundsWon": 0, "podiums": 0,
                                       "submissions": 1, "rank": 1, "tied": False} for v in voters],
                        "voters": [{"id": v, "name": v, "kingmakerHits": h, "kingmakerRounds": r}
                                   for v, (h, r) in voters.items()]})
        with quiet():
            return build.build_career(out)["highlights"].get("bestTastemaker")

    def test_tastemaker_adds_up_every_season(self):
        best = self.seasons_with_voters({"Ann": (5, 8), "Bo": (3, 3), "Cy": (4, 8), "Di": (6, 10)},
                                        {"Ann": (3, 4), "Cy": (4, 4)})
        # Ann 8 of 12 and Cy 8 of 12 share it; Bo's 3 of 3 is too few rounds
        self.assertEqual((best["name"], best["kingmakerHits"], best["kingmakerRounds"], best["kingmakerRate"]),
                         ("Ann", 8, 12, 0.667))
        self.assertEqual(best["tiedWith"], ["Cy"])

    def test_tastemaker_at_the_same_rate_more_rounds_wins(self):
        best = self.seasons_with_voters({"Ed": (5, 10), "Flo": (10, 20)})
        self.assertEqual((best["name"], best["kingmakerHits"]), ("Flo", 10))
        self.assertNotIn("tiedWith", best)

    def test_tastemaker_needs_ten_rounds(self):
        self.assertIsNone(self.seasons_with_voters({"Gus": (3, 4), "Hal": (9, 9)}))

    def test_default_minimum_is_ten_rounds(self):
        c = self.career()
        self.assertFalse(any(p["rated"] for p in c["players"]), "nobody here has 10 rounds")
        self.assertNotIn("topScore", c["highlights"])
        self.assertEqual(c["careerScoreFormula"],
                         {"perRoundScale": 20, "roundBonus": [3, 2, 1], "seasonBonus": [6, 4, 2], "minRounds": 10})


class QuoteAwards(unittest.TestCase):
    """quote_awards(): single all-time comments that stand out, counted
    from the text alone (no comment_sentiment.json needed)."""

    ROUND = {
        "id": "r1", "name": "Round One", "created": "2025-01-01T00:00:00Z",
        "subs": [("a", "p1"), ("b", "p2"), ("c", "p3"), ("d", "p4")],
        "votes": [("p1", "b", 2, "YES YES YES YES this rules"),
                  ("p1", "c", 1, "wow!!!! ok!"),
                  ("p2", "a", 2, "who? what? why? when?"),
                  ("p2", "c", 1, "\U0001F525\U0001F525\U0001F44F\U0001F3FE nice"),   # 3 emoji: the skin tone isn't a 4th
                  ("p3", "a", 3, "Dank"),
                  ("p3", "d", 1, "Fine"),
                  # longer than Dan's zero-point comment, but it gave a point
                  ("p1", "d", 1, "this one takes me right back to a summer road trip with the windows down and the "
                                 "volume far too loud for anyone else in the car"),
                  ("p4", "c", 0, "I have a lot to say about this one and none of it earns a point")],
    }

    def awards(self):
        with sandbox() as root, quiet():
            d, raw = build.build_season(make_season(root / "data" / "season1", [self.ROUND]), "season1", "Season 1")
        return build.build_career([d], [raw])["commentSummary"]["quoteAwards"]

    def test_each_award_picks_its_comment(self):
        q = self.awards()
        self.assertEqual((q["loudest"]["name"], q["loudest"]["count"]), ("Ann", 4))
        self.assertEqual((q["mostExcited"]["text"], q["mostExcited"]["count"]), ("wow!!!! ok!", 5))
        self.assertEqual((q["mostQuestions"]["name"], q["mostQuestions"]["count"]), ("Ben", 4))
        self.assertEqual(q["mostEmoji"]["count"], 3, "a skin tone rides on its emoji")
        self.assertEqual(q["mostWordsForZero"]["name"], "Dan")

    def test_shortest_breaks_ties_on_the_bigger_vote(self):
        # "Dank" (3 points) and "Fine" (1 point) are both one word
        q = self.awards()
        self.assertEqual((q["shortest"]["text"], q["shortest"]["points"]), ("Dank", 3))

    def test_a_weak_showing_gets_no_award(self):
        quiet_round = dict(self.ROUND, votes=[("p1", "b", 2, "good!"), ("p2", "a", 2, "nice?")])
        with sandbox() as root, quiet():
            d, raw = build.build_season(make_season(root / "data" / "season1", [quiet_round]), "season1", "Season 1")
        q = build.build_career([d], [raw])["commentSummary"]["quoteAwards"]
        self.assertNotIn("mostExcited", q)
        self.assertNotIn("mostQuestions", q)


class SentimentAwards(unittest.TestCase):
    """Awards from data/comment_sentiment.json (written by
    enrich_comments.py). Uses QuoteAwards.ROUND's comments."""

    def cid(self, voter, track):
        return f"r1|spotify:track:{track}|{voter}"

    def build_with(self, labels):
        with sandbox() as root, quiet(), mock.patch.object(build, "MIN_COMMENTS_FOR_RATES", 1):
            if labels is not None:
                (root / "data" / "comment_sentiment.json").write_text(json.dumps({"comments": labels}), encoding="utf-8")
            d, raw = build.build_season(make_season(root / "data" / "season1", [QuoteAwards.ROUND]), "season1", "Season 1")
            return build.build_career([d], [raw])["commentSummary"]

    def test_strongest_comment_wins_and_ties_break_by_length(self):
        s = self.build_with({
            self.cid("p3", "a"): {"labels": ["funny"], "strength": {"funny": 2}},          # "Dank": shortest, but weaker
            self.cid("p1", "b"): {"labels": ["funny"], "strength": {"funny": 3}},          # longer: loses the tie
            self.cid("p2", "a"): {"labels": ["funny"], "strength": {"funny": 3}},          # "who? what? why? when?"
            self.cid("p1", "d"): {"labels": ["heartfelt"], "strength": {"heartfelt": 3}},  # long: wins heartfelt
            self.cid("p3", "d"): {"labels": ["heartfelt"], "strength": {"heartfelt": 3}},  # "Fine"
            self.cid("p4", "c"): {"labels": ["mean"], "strength": {"mean": 1}},
        })["sentimentAwards"]
        q = s["quotes"]
        self.assertEqual((q["funniest"]["text"], q["funniest"]["strength"]), ("who? what? why? when?", 3))
        self.assertEqual(q["mostHeartfelt"]["name"], "Ann", "a heartfelt tie goes to the longer comment")
        self.assertEqual(q["meanest"]["name"], "Dan")
        self.assertNotIn("angriest", q, "no comment labelled angry: no award")
        self.assertEqual(s["labelled"], 6)

    def test_titles_go_to_the_highest_share_of_a_players_comments(self):
        s = self.build_with({
            self.cid("p3", "a"): {"labels": ["funny"], "strength": {"funny": 3}},   # Cat: 1 of 2
            self.cid("p1", "b"): {"labels": ["witty"], "strength": {"witty": 1}},   # Ann: 1 of 3
            self.cid("p4", "c"): {"labels": ["angry"], "strength": {"angry": 2}},   # Dan: 1 of 1
        })["sentimentAwards"]["titles"]
        self.assertEqual((s["classClown"]["name"], s["classClown"]["rate"]), ("Cat", 0.5))
        self.assertEqual((s["grump"]["name"], s["grump"]["rate"]), ("Dan", 1.0))

    def test_first_version_labels_count_as_strength_one_and_unknown_ones_drop(self):
        s = self.build_with({
            self.cid("p3", "a"): {"labels": ["funny", "rude"]},     # no strengths, a retired label
        })["sentimentAwards"]
        self.assertEqual(s["quotes"]["funniest"]["strength"], 1)
        self.assertNotIn("meanest", s["quotes"])

    def test_no_file_means_no_sentiment_awards(self):
        self.assertNotIn("sentimentAwards", self.build_with(None))


class Profiles(unittest.TestCase):
    """build_profiles(): the profile page's per-player extras."""

    def seasons(self):
        with sandbox() as root, quiet():
            s1, _ = build.build_season(make_season(root / "data" / "season1", [TIE_ROUND, SECOND_ROUND]), "season1", "Season 1")
            s2, _ = build.build_season(make_season(root / "data" / "season2", [SECOND_ROUND]), "season2", "Season 2")
        return [s1, s2]

    def test_fans_and_favorites_sum_points_across_seasons(self):
        p = build.build_profiles(self.seasons())["players"]
        # Ann got 2 (Ben, r1) + 1 (Cat, r1); r2 twice: Cat 2+2, Dan 1+1
        self.assertEqual(p["p1"]["fans"], [{"id": "p3", "name": "Cat", "points": 5},
                                           {"id": "p2", "name": "Ben", "points": 2},
                                           {"id": "p4", "name": "Dan", "points": 2}])
        # Dan's 0-point row on c is a comment, not a vote: not a favourite
        self.assertEqual([f["id"] for f in p["p4"]["favorites"]], ["p2", "p1"])
        self.assertEqual(p["p4"]["pointsGiven"], 6)

    def test_points_given_and_received_balance(self):
        p = build.build_profiles(self.seasons())["players"]
        given = sum(x["pointsGiven"] for x in p.values())
        received = sum(t["points"] for x in p.values() for t in x["tracks"])  # every track
        self.assertEqual(given, received)

    def test_best_tracks_highest_first_newest_first_on_a_tie(self):
        p = build.build_profiles(self.seasons())["players"]
        tracks = [(t["spotifyId"], t["points"], t["seasonKey"], t["roundNumber"]) for t in p["p1"]["tracks"]]
        self.assertEqual(tracks, [("e", 3, "season2", 1), ("e", 3, "season1", 2), ("a", 3, "season1", 1)])

    def test_every_track_they_sent_with_what_the_page_sorts_by(self):
        # The profile's track list sorts by points, finish, round, song,
        # artist, album and voters (asked 2026-11-20), so it needs every
        # track, not just the best few, and the fields to sort them by.
        with sandbox() as root, quiet():
            seasons = [build.build_season(make_season(root / "data" / ("season%d" % n), [TIE_ROUND, SECOND_ROUND]),
                                          "season%d" % n, "Season %d" % n)[0] for n in (1, 2, 3)]
        tracks = build.build_profiles(seasons)["players"]["p1"]["tracks"]
        self.assertEqual(len(tracks), 6)
        a = next(t for t in tracks if t["spotifyId"] == "a" and t["seasonKey"] == "season1")
        self.assertEqual((a["backers"], a["field"], a["place"]), (2, 4, 1))
        e = next(t for t in tracks if t["spotifyId"] == "e" and t["seasonKey"] == "season1")
        self.assertEqual((e["backers"], e["field"]), (2, 2))
        self.assertEqual(a["album"], song(seasons[0], "a")["album"])

    def test_every_track_they_gave_points_to_most_first(self):
        # Tracks they backed most (asked 2026-11-30): every vote with points,
        # resolved through givenTracks to the submitter's own track
        seasons = self.seasons()
        built = build.build_profiles(seasons)
        players, refs = built["players"], built["givenTracks"]
        want = sorted((voter, d["key"], r["id"], s["spotifyId"], pts)
                      for d in seasons for r in d["rounds"] for s in r["songs"] for voter, pts in s["votes"] if pts > 0)
        got = []
        for pid, p in players.items():
            for i, pts in p["given"]:
                sub, k = refs[i]
                t = players[sub]["tracks"][k]
                got.append((pid, t["seasonKey"], t["roundId"], t["spotifyId"], pts))
            self.assertEqual(sum(pts for _, pts in p["given"]), p["pointsGiven"])
            # most points first, and newest first on a tie
            order = [(-pts, -i) for i, pts in p["given"]]
            self.assertEqual(order, sorted(order), pid)
        self.assertEqual(sorted(got), want)
        # each backed track written once, and none that nobody backed
        self.assertEqual(len(refs), len({(r[0], r[1]) for r in refs}))
        self.assertEqual(len(refs), len({(x[1], x[2], x[3]) for x in want}))
        # Dan's 0-point row on c is a comment, not a vote
        self.assertNotIn(("p4", "c"), {(x[0], x[3]) for x in got})

    def test_a_downvote_isnt_in_their_votes(self):
        # Season 1 allowed downvotes (35 on the real data): Votes lists the
        # tracks they gave points to, so a downvote stays out
        down = {"id": "r1", "name": "Round One", "created": "2025-01-01T00:00:00Z",
                "subs": [("a", "p1"), ("b", "p2"), ("c", "p3")],
                "votes": [("p1", "b", 3), ("p1", "c", -1), ("p2", "a", 2), ("p3", "a", 1)]}
        with sandbox() as root, quiet():
            s1, _ = build.build_season(make_season(root / "data" / "season1", [down]), "season1", "Season 1")
        built = build.build_profiles([s1])
        self.assertEqual(-1, next(p for v, p in song(s1, "c")["votes"] if v == "p1"))   # in the data
        refs, players = built["givenTracks"], built["players"]
        mine = [(players[refs[i][0]]["tracks"][refs[i][1]]["spotifyId"], pts) for i, pts in players["p1"]["given"]]
        self.assertEqual(mine, [("b", 3)])

    def test_each_season_finish_with_its_field_size(self):
        p = build.build_profiles(self.seasons())["players"]
        s = p["p2"]["seasons"]
        self.assertEqual([(x["key"], x["rank"], x["tied"], x["field"]) for x in s],
                         [("season1", 1, True, 4), ("season2", 1, True, 2)])   # standings list submitters only

    def test_season_without_rounds_adds_nothing(self):
        with sandbox() as root, quiet():
            s1, _ = build.build_season(make_season(root / "data" / "season1", [TIE_ROUND]), "season1", "Season 1")
            s2, _ = build.build_season(make_season(root / "data" / "season2", []), "season2", "Season 2")
        p = build.build_profiles([s1, s2])["players"]
        self.assertEqual([x["key"] for x in p["p1"]["seasons"]], ["season1"])


class Lookup(unittest.TestCase):
    def test_round_resolves_to_season_number_name_and_track_titles(self):
        # The inbox gets only a comment id: "<round>|<spotify uri>|<voter>".
        with sandbox() as root, quiet():
            s1, _ = build.build_season(make_season(root / "data" / "season1", [TIE_ROUND, SECOND_ROUND]), "season1", "Season 1")
        rounds = build.build_lookup([s1])["rounds"]
        r2 = rounds["r2"]
        self.assertEqual((r2["season"], r2["number"], r2["name"]), ("season1", 2, "Round Two"))
        cid = song(s1, "c")["comments"][0]["id"]
        round_id, track_uri, _voter = cid.split("|")
        self.assertEqual(rounds[round_id]["tracks"][track_uri], "Song c")

    def test_main_writes_profiles_and_lookup(self):
        with sandbox() as root, quiet():
            make_season(root / "data" / "season1", [TIE_ROUND])
            build.main()
            out = root / "site" / "data"
            profiles = json.loads((out / "profiles.json").read_text(encoding="utf-8"))
            lookup = json.loads((out / "lookup.json").read_text(encoding="utf-8"))
        self.assertEqual(sorted(profiles["players"]), ["p1", "p2", "p3", "p4"])
        self.assertIn("r1", lookup["rounds"])


# A round with a comment and a submitter note that aren't in English.
FOREIGN_ROUND = {
    "id": "r9", "name": "Nordic", "created": "2025-02-01T00:00:00Z",
    "subs": [("n1", "p1", "Ein gutes Lied"), ("n2", "p2")],
    "votes": [("p3", "n1", 3, "Stutt og gott"), ("p4", "n2", 2, "plain english")],
}
FOREIGN_COMMENT = build.comment_id("r9", uri("n1"), "p3")
FOREIGN_NOTE = "r9|" + uri("n1")


class Translations(unittest.TestCase):
    """English for comments and notes written in another language, from the
    hand-kept data/translations.json (README, Translations)."""

    ENTRIES = {
        "comments": {FOREIGN_COMMENT: {"from": "Icelandic", "original": "Stutt og gott", "text": "Short and sweet"}},
        "notes": {FOREIGN_NOTE: {"from": "German", "original": "Ein gutes Lied", "text": "A good song"}},
    }

    def build_with(self, translations):
        out = io.StringIO()
        with sandbox() as root, contextlib.redirect_stdout(out):
            make_season(root / "data" / "season1", [FOREIGN_ROUND])
            if translations is not None:
                (root / "data" / "translations.json").write_text(
                    translations if isinstance(translations, str) else json.dumps(translations), encoding="utf-8")
            build.main()
            read = lambda n: json.loads((root / "site" / "data" / n).read_text(encoding="utf-8"))
            return read("season1.json"), read("career.json"), out.getvalue()

    def test_comment_and_note_carry_their_english_everywhere_they_show(self):
        season, career, _ = self.build_with(self.ENTRIES)
        english = {"from": "Icelandic", "text": "Short and sweet"}
        n1 = song(season, "n1")
        self.assertEqual(n1["comments"][0]["translation"], english, "round page")
        self.assertEqual(n1["noteTranslation"], {"from": "German", "text": "A good song"})
        cat = next(c for c in season["commenters"] if c["id"] == "p3")
        self.assertEqual(cat["longest"]["translation"], english, "a player's longest comment")
        self.assertEqual(career["commentSummary"]["longestComment"]["translation"], english, "All-Time")
        # nothing for the English comment, and the original text is never shipped twice
        self.assertNotIn("translation", song(season, "n2")["comments"][0])
        self.assertNotIn("original", json.dumps(season))

    def test_a_translation_made_from_other_text_is_not_shown(self):
        changed = json.loads(json.dumps(self.ENTRIES))
        changed["comments"][FOREIGN_COMMENT]["original"] = "Stutt og ekki gott"
        season, _, printed = self.build_with(changed)
        self.assertNotIn("translation", song(season, "n1")["comments"][0])
        self.assertIn("translated from different text", printed)

    def test_an_id_that_matches_nothing_is_named(self):
        typo = {"comments": {"r9|spotify:track:nope|p3": {"from": "Icelandic", "original": "x", "text": "y"}}}
        _, _, printed = self.build_with(typo)
        self.assertIn("r9|spotify:track:nope|p3", printed)

    def test_a_broken_file_or_entry_is_skipped_not_fatal(self):
        season, _, printed = self.build_with("{not json")
        self.assertIn("unreadable", printed)
        self.assertNotIn("translation", song(season, "n1")["comments"][0])
        half = {"comments": {FOREIGN_COMMENT: {"from": "Icelandic", "original": "Stutt og gott"}}}
        season, _, printed = self.build_with(half)
        self.assertIn('needs "from", "original" and "text"', printed)
        self.assertNotIn("translation", song(season, "n1")["comments"][0])

    def test_no_file_means_no_translations(self):
        season, _, printed = self.build_with(None)
        self.assertNotIn("translation", json.dumps(season))
        self.assertNotIn("translations.json", printed)


class WritersPick(unittest.TestCase):
    """Writer's Pick (asked 2026-11-14): who the prompt writer's own ballot
    favoured. A duo's points add up; a tie shares it, each of the tied
    getting an even split of one pick toward the season and all-time
    counts (README, Writer's Pick)."""

    def build_with(self, prompters, seasons=1):
        with sandbox() as root, contextlib.redirect_stdout(io.StringIO()):
            for n in range(1, seasons + 1):
                folder = make_season(root / "data" / f"season{n}", [TIE_ROUND, SECOND_ROUND])
                (folder / "prompters.json").write_text(json.dumps({"rounds": {
                    rid: {"prompters": ids, "commissioner": False, "certainty": "high"}
                    for rid, ids in prompters.items()}}), encoding="utf-8")
            build.main()
            out = root / "site" / "data"
            season = json.loads((out / "season1.json").read_text(encoding="utf-8"))
            career = json.loads((out / "career.json").read_text(encoding="utf-8"))
            return {r["id"]: r["writersPick"] for r in season["rounds"]}, season["highlights"], career["highlights"]

    def test_the_writers_favourite_takes_it(self):
        # Ann wrote Round One and gave Ben 2, Cat 1
        picks, _, _ = self.build_with({"r1": ["p1"]})
        self.assertEqual(picks["r1"], {"points": 2, "share": 1.0, "people": [{"id": "p2", "name": "Ben"}]})

    def test_a_tie_is_shared_and_split(self):
        # Cat gave Ann, Ben and Dan 1 each
        picks, _, _ = self.build_with({"r1": ["p3"]})
        self.assertEqual([p["name"] for p in picks["r1"]["people"]], ["Ann", "Ben", "Dan"])
        self.assertEqual((picks["r1"]["points"], picks["r1"]["share"]), (1, 0.333))

    def test_a_duos_points_add_up(self):
        # Round Two: Cat gave e (Ann) 2 and f (Ben) 1, Dan the reverse.
        # Cat alone picks Ann; together they're level, 3 each.
        picks, _, _ = self.build_with({"r2": ["p3"]})
        self.assertEqual([p["name"] for p in picks["r2"]["people"]], ["Ann"])
        picks, _, _ = self.build_with({"r2": ["p3", "p4"]})
        self.assertEqual(picks["r2"], {"points": 3, "share": 0.5,
                                       "people": [{"id": "p1", "name": "Ann"}, {"id": "p2", "name": "Ben"}]})

    def test_no_writer_or_no_points_from_them_no_pick(self):
        # Dan's only row in Round One is a 0-point comment; Ann didn't vote in Round Two
        picks, highlights, career = self.build_with({"r1": ["p4"], "r2": ["p1"]})
        self.assertEqual(picks, {"r1": None, "r2": None})
        self.assertNotIn("writersPick", highlights)
        self.assertNotIn("writersPick", career)
        picks, _, _ = self.build_with({})
        self.assertEqual(picks, {"r1": None, "r2": None})

    def test_season_and_all_time_count_split_picks(self):
        # Ben: Round One outright (1) + half of Round Two (0.5) = 1.5; Ann 0.5
        _, highlights, career = self.build_with({"r1": ["p1"], "r2": ["p3", "p4"]}, seasons=2)
        self.assertEqual(highlights["writersPick"],
                         {"id": "p2", "name": "Ben", "picks": 1.5, "rounds": 2, "outright": 1})
        self.assertEqual(career["writersPick"],
                         {"id": "p2", "name": "Ben", "picks": 3.0, "rounds": 4, "outright": 2})

    def test_a_tie_for_the_season_names_everyone(self):
        # Round Two split between Ann and Ben, and nothing else
        _, highlights, _ = self.build_with({"r2": ["p3", "p4"]})
        self.assertEqual(highlights["writersPick"]["name"], "Ann")
        self.assertEqual(highlights["writersPick"]["tiedWith"], ["Ben"])

    def test_the_pages_show_it(self):
        js = (ROOT / "site" / "app.js").read_text(encoding="utf-8")
        for fn in ("function renderHighlights(d) {", "function renderCareerHighlights(c) {"):
            start = js.index(fn)
            self.assertIn("if (h.writersPick) g.appendChild(writersPickTile(h.writersPick));",
                          js[start:js.index("\n  }\n", start)], fn)
        rounds = (ROOT / "site" / "rounds.js").read_text(encoding="utf-8")
        start = rounds.index("function recapLines(r, names) {")
        recap = rounds[start:rounds.index("\n  }\n", start)]
        self.assertIn("var wp = r.writersPick;", recap)
        self.assertIn("personLink(p.id, p.name)", recap, "names linked and escaped")


class PromptWriters(unittest.TestCase):
    """Who wrote each round's prompt, from the hand-kept
    data/seasonN/prompters.json (README, Prompt writers)."""

    ENTRIES = {"rounds": {
        "r1": {"prompters": ["p1"], "commissioner": True, "certainty": "confirmed"},
        "r2": {"prompters": ["p2", "p3"], "commissioner": False, "certainty": "medium"},
    }}

    def build_with(self, prompters):
        out = io.StringIO()
        with sandbox() as root, contextlib.redirect_stdout(out):
            folder = make_season(root / "data" / "season1", [TIE_ROUND, SECOND_ROUND])
            if prompters is not None:
                (folder / "prompters.json").write_text(
                    prompters if isinstance(prompters, str) else json.dumps(prompters), encoding="utf-8")
            build.main()
            season = json.loads((root / "site" / "data" / "season1.json").read_text(encoding="utf-8"))
            return {r["id"]: r for r in season["rounds"]}, out.getvalue()

    def test_every_round_says_who_wrote_it(self):
        rounds, _ = self.build_with(self.ENTRIES)
        self.assertEqual(rounds["r1"]["promptBy"], {"people": [{"id": "p1", "name": "Ann"}],
                                                    "commissioner": True, "certainty": "confirmed"})
        self.assertEqual(rounds["r2"]["promptBy"], {"people": [{"id": "p2", "name": "Ben"}, {"id": "p3", "name": "Cat"}],
                                                    "commissioner": False, "certainty": "medium"})

    def test_profiles_count_the_prompts_each_player_wrote_as_commissioner_or_from_a_win(self):
        # asked 2026-11-17: Prompts written on the profile, the commissioner's
        # split from the ones a round win earned; a shared prompt counts for each
        entries = {"rounds": dict(self.ENTRIES["rounds"],
                                  r2={"prompters": ["p1", "p3"], "commissioner": False, "certainty": "medium"})}
        with sandbox() as root, quiet():
            folder = make_season(root / "data" / "season1", [TIE_ROUND, SECOND_ROUND])
            (folder / "prompters.json").write_text(json.dumps(entries), encoding="utf-8")
            build.main()
            players = json.loads((root / "site" / "data" / "profiles.json").read_text(encoding="utf-8"))["players"]
        self.assertEqual(players["p1"]["promptCounts"], {"total": 2, "commissioner": 1, "won": 1})
        self.assertEqual(players["p3"]["promptCounts"], {"total": 1, "commissioner": 0, "won": 1})
        self.assertEqual(players["p2"]["promptCounts"], {"total": 0, "commissioner": 0, "won": 0})
        self.assertEqual(players["p2"]["prompts"], [])
        # newest first, each pointing at its round
        self.assertEqual([(x["roundId"], x["roundNumber"], x["commissioner"], x["with"]) for x in players["p1"]["prompts"]],
                         [("r2", 2, False, [{"id": "p3", "name": "Cat"}]), ("r1", 1, True, [])])
        self.assertEqual(players["p1"]["prompts"][0]["roundName"], "Round Two")
        self.assertEqual(players["p1"]["prompts"][0]["seasonKey"], "season1")

    def test_a_round_nobody_worked_out_has_the_field_empty(self):
        one = {"rounds": {"r1": self.ENTRIES["rounds"]["r1"]}}
        rounds, _ = self.build_with(one)
        self.assertIn("promptBy", rounds["r2"])
        self.assertIsNone(rounds["r2"]["promptBy"])
        rounds, printed = self.build_with(None)
        self.assertEqual([r["promptBy"] for r in rounds.values()], [None, None])
        self.assertNotIn("prompters.json", printed)

    def test_a_writer_must_be_one_of_the_seasons_players(self):
        stranger = {"rounds": {"r1": {"prompters": ["p1", "nobody"], "commissioner": False, "certainty": "high"}}}
        rounds, printed = self.build_with(stranger)
        self.assertIsNone(rounds["r1"]["promptBy"])
        self.assertIn("round r1 needs \"prompters\"", printed)

    def test_a_bad_entry_or_file_is_skipped_not_fatal(self):
        for bad in ({"prompters": ["p1"], "commissioner": False, "certainty": "sure"},
                    {"prompters": ["p1"], "commissioner": "yes", "certainty": "high"},
                    {"prompters": [], "commissioner": False, "certainty": "high"}):
            rounds, printed = self.build_with({"rounds": {"r1": bad, "r2": self.ENTRIES["rounds"]["r2"]}})
            self.assertIsNone(rounds["r1"]["promptBy"], bad)
            self.assertIn("round r1", printed)
            self.assertIsNotNone(rounds["r2"]["promptBy"], "the good entry still counts")
        rounds, printed = self.build_with("{not json")
        self.assertIn("unreadable", printed)
        self.assertIsNone(rounds["r1"]["promptBy"])

    def test_an_id_that_matches_no_round_is_named(self):
        typo = {"rounds": {"r7": {"prompters": ["p1"], "commissioner": False, "certainty": "high"}}}
        _, printed = self.build_with(typo)
        self.assertIn("no round has the id r7", printed)

    def test_the_file_is_backed_up_with_the_exports(self):
        # it's hand-kept and local-only, so the export bucket is its only other copy
        with sandbox() as root:
            folder = make_season(root / "data" / "season1", [TIE_ROUND])
            (folder / "prompters.json").write_text(json.dumps(self.ENTRIES), encoding="utf-8")
            self.assertIn(folder / "prompters.json", publish.backup_files())


class SeasonFolders(unittest.TestCase):
    def test_numeric_order_and_only_season_folders(self):
        # build.py, publish.py and enrich_comments.py all walk seasons with
        # this; a plain sort would put season10 before season2.
        with sandbox() as root:
            for name in ("season10", "season2", "season1", "seasonX", "notes"):
                (root / "data" / name).mkdir()
            (root / "data" / "season3").write_text("a file, not a folder", encoding="utf-8")
            self.assertEqual([p.name for p in build.season_folders()], ["season1", "season2", "season10"])


class PointBudget(unittest.TestCase):
    """The points every voter spends a round, read from the votes: 16 in
    Seasons 1 and 2, 19 in Season 3 (README, Scoring model)."""

    @staticmethod
    def votes(*rows):
        return {(r, f"t{i}", v): pts for i, (r, v, pts) in enumerate(rows)}

    def test_most_common_round_total_wins(self):
        self.assertEqual(build.point_budget(self.votes(
            ("r1", "a", 10), ("r1", "a", 9), ("r1", "b", 19), ("r2", "a", 19), ("r2", "b", 11))), 19)

    def test_comment_only_voters_say_nothing_about_it(self):
        # three voters who only commented total 0; one real voter totals 16
        self.assertEqual(build.point_budget(self.votes(
            ("r1", "a", 0), ("r1", "b", 0), ("r1", "c", 0), ("r1", "d", 16))), 16)

    def test_a_tie_takes_the_larger_number_and_no_votes_is_none(self):
        self.assertEqual(build.point_budget(self.votes(("r1", "a", 11), ("r1", "b", 16))), 16)
        self.assertIsNone(build.point_budget({}))


def rich_season(tag, rounds=12):
    """A made-up season with something in every section: comments from
    everyone on everything (enough for rates, superlatives and distinctive
    words), notes, zero-point rows, shouting, emoji and long comments."""
    players = ["p1", "p2", "p3", "p4"]
    words = ["banger", "groove", "vibes", "anthem", "melody", "tempo"]
    out = []
    for r in range(rounds):
        subs = [(f"{tag}t{r}{p}", p, f"my note, {words[r % 6]}" if r % 2 == 0 else "") for p in players]
        votes = []
        for v in players:
            pts = 3
            for track, submitter, _ in subs:
                if submitter == v:
                    votes.append((v, track, 0, f"my own pick, {words[r % 6]} {words[r % 6]}"))
                    continue
                w = words[(r + int(v[1])) % 6]
                votes.append((v, track, max(pts, 0),
                              f"{w} {w} {w} LOVE THIS GROOVE!!! really??? \U0001F525\U0001F525\U0001F525 " + "word " * (r + 1)))
                pts -= 1
        out.append({"id": f"{tag}r{r}", "name": f"{tag} round {r}", "created": f"2025-01-{10 + r:02d}T00:00:00Z",
                    "subs": subs, "votes": votes})
    return out


class TasteNeedsFourRounds(unittest.TestCase):
    """A pair gets one chance per round, so the taste matrix shows a pair
    after 4 rounds (from 2026-10-11; it was 5). The comment matrix behind
    Silent treatment kept its 5."""

    def season_after(self, rounds):
        with sandbox() as root, quiet():
            folder = make_season(root / "data" / "season1", rich_season("a", rounds))
            data, _ = build.build_season(folder, "season1", "Season 1")
        return data

    def test_three_rounds_show_no_pairs_and_four_do(self):
        self.assertEqual(self.season_after(3)["taste"], [])
        four = self.season_after(4)
        self.assertTrue(four["taste"])
        self.assertTrue(all(t["chances"] == 4 for t in four["taste"]))
        self.assertEqual(four["tasteMinChances"], 4, "the page's note says what the build used")

    def test_silent_treatment_still_waits_for_five(self):
        self.assertNotIn("silentTreatment", self.season_after(4)["commentSummary"])
        self.assertIn("silentTreatment", self.season_after(5)["commentSummary"])


class TasteInPointsARound(unittest.TestCase):
    """Taste is the points a voter gives someone's songs per round they
    could have voted on them, against an even split (2026-10-11; it was a
    ratio, "1.97x", that members found hard to read)."""

    def setUp(self):
        with sandbox() as root, quiet():
            folder = make_season(root / "data" / "season1", rich_season("a", 6))
            self.d, _ = build.build_season(folder, "season1", "Season 1")

    def test_each_pair_is_its_points_over_its_rounds(self):
        self.assertTrue(self.d["taste"])
        for t in self.d["taste"]:
            self.assertEqual(t["perRound"], round(t["points"] / t["chances"], 2))
            self.assertNotIn("index", t, "the old ratio is gone, not shipped alongside")

    def test_even_split_is_all_points_over_all_chances(self):
        # every pair here has played every round, so the shown pairs are all of them
        pts = sum(t["points"] for t in self.d["taste"])
        chances = sum(t["chances"] for t in self.d["taste"])
        self.assertEqual(self.d["tasteEvenSplit"], round(pts / chances, 2))

    def test_biggest_fan_and_coldest_shoulder_are_the_ends_of_that_list(self):
        per = [t["perRound"] for t in self.d["taste"]]
        self.assertEqual(self.d["highlights"]["biggestFan"]["perRound"], max(per))
        self.assertEqual(self.d["highlights"]["coldestShoulder"]["perRound"], min(per))

    def test_biggest_fan_is_the_most_a_round_not_the_most_in_total(self):
        # Cat gives Ann 2 a round for 7 rounds (14 in all); Ben gives Dan,
        # who joined in round 4, 3 a round for 4 (12 in all). Ben is the fan.
        rounds = []
        for r in range(7):
            subs = [(f"x{r}1", "p1"), (f"x{r}2", "p2"), (f"x{r}3", "p3")]
            votes = [("p3", f"x{r}1", 2)]
            if r >= 3:
                subs.append((f"x{r}4", "p4"))
                votes.append(("p2", f"x{r}4", 3))
            rounds.append({"id": f"q{r}", "name": f"R{r}", "created": f"2025-03-{10 + r:02d}T00:00:00Z",
                           "subs": subs, "votes": votes})
        with sandbox() as root, quiet():
            d, _ = build.build_season(make_season(root / "data" / "season1", rounds), "season1", "Season 1")
        fan = d["highlights"]["biggestFan"]
        self.assertEqual((fan["voterName"], fan["submitterName"], fan["perRound"]), ("Ben", "Dan", 3.0))


class EverythingWrittenIsRead(unittest.TestCase):
    """Members download the season files on every season page, so a field
    no page reads is weight for nothing. One did that unnoticed: the full
    comment matrix, about 46 KB in each finished season, with ~20 smaller
    fields. Every key the build writes must be read by the site's scripts,
    or be listed here with why it stays."""

    KEPT = {
        # working values: the build computes with them on the way to
        # something the page shows, and they land in the output with it
        "votePoints": "avgPerSubmission, which leaves a Daily Double bonus out",
        "roundsVoted": "the voting-style averages",
        "tracksBackedTotal": "avgTracksBacked",
        "vocabRichnessSampled": "Widest vocabulary",
        "bestSeasonPoints": "Best single season",
        "bestSeasonKey": "Best single season",
        # the season's Daily Double record, for checking a publish
        # (README, Daily Double); the page reads the per-player and
        # per-track entries instead
        "reviewedRounds": "Daily Double record", "unreviewedRounds": "Daily Double record",
        "playerId": "Daily Double record", "playerName": "Daily Double record",
        "basePoints": "Daily Double record",
        # when Music League's round was set up; the pages show startedAt
        # (2026-11-14), and build.py reads it for the season's startedAt
        "created": "the season's startedAt",
    }

    def test_every_key_in_every_file_is_read_or_kept_on_purpose(self):
        with sandbox() as root, quiet():
            make_season(root / "data" / "season1", rich_season("a"))
            s2 = rich_season("b")
            make_season(root / "data" / "season2", s2, daily_doubles={
                "reviewedRounds": [{"roundId": r["id"]} for r in s2],
                "requests": [dd_request(s2[0]["id"], s2[0]["subs"][0][0], "p1")]})
            # and a translated comment and note, so their fields are checked too
            voter, track, _, text = s2[0]["votes"][1]
            note_track, _, note = s2[0]["subs"][0]
            (root / "data" / "translations.json").write_text(json.dumps({
                "comments": {build.comment_id(s2[0]["id"], uri(track), voter):
                             {"from": "Icelandic", "original": text, "text": "in English"}},
                "notes": {f"{s2[0]['id']}|{uri(note_track)}":
                          {"from": "Swedish", "original": note, "text": "in English"}}}), encoding="utf-8")
            build.main()
            files = {f.name: json.loads(f.read_text(encoding="utf-8"))
                     for f in (root / "site" / "data").glob("*.json")}
        self.assertEqual(sorted(files), ["career.json", "catalog.json", "index.json", "lookup.json", "profiles.json",
                                         "season1.json", "season2.json", "vault.json"])
        js = "".join((ROOT / "site" / f).read_text(encoding="utf-8")
                     for f in ("app.js", "rounds.js", "account.js", "auth.js", "repeats.js"))
        id_like = re.compile(r"p\d|[ab]r\d+|season\d+|spotify:track:\w+")   # keys that are data, not names

        def walk(node, path):
            if isinstance(node, dict):
                for k, v in node.items():
                    yield k, path + "." + k
                    yield from walk(v, path + "." + k)
            elif isinstance(node, list):
                for x in node:
                    yield from walk(x, path + "[]")

        seen = set()
        for name, data in files.items():
            for key, path in walk(data, name):
                if id_like.fullmatch(key) or key in self.KEPT or key in seen:
                    continue
                seen.add(key)
                with self.subTest(path):
                    self.assertRegex(js, r"[.\"']" + re.escape(key) + r"\b", f"{path} is written but never read")
        self.assertGreater(len(seen), 120, "the fixture should exercise most of the output")


class Catalog(unittest.TestCase):
    """catalog.json: every track from every round, for the repeat checker."""

    def build(self):
        with sandbox() as root, quiet():
            make_season(root / "data" / "season1", [TIE_ROUND, SECOND_ROUND])
            make_season(root / "data" / "season2", [TIE_ROUND])
            build.main()
            cat = json.loads((root / "site" / "data" / "catalog.json").read_text(encoding="utf-8"))
            seasons = [json.loads((root / "site" / "data" / f"season{n}.json").read_text(encoding="utf-8")) for n in (1, 2)]
        return cat, seasons

    def test_every_submitted_track_once_with_its_round(self):
        cat, seasons = self.build()
        expected = [(d["label"], n, r["name"], s["spotifyId"], s["title"], s["submitterName"], s["place"])
                    for d in seasons for n, r in enumerate(d["rounds"], 1) for s in r["songs"]]
        got = [(cat["rounds"][t["round"]]["seasonLabel"], cat["rounds"][t["round"]]["number"],
                cat["rounds"][t["round"]]["name"], t["spotifyId"], t["title"], t["submitterName"], t["place"])
               for t in cat["tracks"]]
        self.assertEqual(got, expected)
        self.assertEqual(len(cat["rounds"]), 3)

    def test_rounds_are_oldest_first_and_link_to_their_page(self):
        cat, seasons = self.build()
        self.assertEqual([(r["season"], r["number"]) for r in cat["rounds"]],
                         [("season1", 1), ("season1", 2), ("season2", 1)])
        self.assertEqual([r["id"] for r in cat["rounds"]], [r["id"] for d in seasons for r in d["rounds"]])

    def test_artists_and_album_come_through_as_the_season_file_has_them(self):
        cat, seasons = self.build()
        song = seasons[0]["rounds"][0]["songs"][0]
        first = cat["tracks"][0]
        self.assertEqual((first["artists"], first["album"]), (song["artists"], song["album"]))


class RoundOrder(unittest.TestCase):
    """Rounds go in the order they were played, not the order they were
    made (README, Round order). Seasons 1 and 2 made every round up front
    and moved some later; the real case was Season 2's "Spotify Age", made
    last, played second, and numbered Round 20.

    Here all three orders differ. Made: Opener, Closer, Moved. Listed in
    rounds.csv: Closer, Opener, Moved. Played: Opener, Moved, Closer. Moved
    and Closer are both won by 1, so the closest round is a tie, and Opener
    is won by 5."""

    ROUNDS = [
        {"id": "rc", "name": "Closer", "created": "2025-01-01T00:10:00Z", "played": "2025-01-16T00:00:00Z",
         "subs": [("e", "p1"), ("f", "p2")], "votes": [("p3", "f", 2), ("p4", "e", 1)]},
        {"id": "ro", "name": "Opener", "created": "2025-01-01T00:00:00Z", "played": "2025-01-02T00:00:00Z",
         "subs": [("a", "p1"), ("b", "p2")], "votes": [("p3", "a", 3), ("p4", "a", 2)]},
        {"id": "rm", "name": "Moved", "created": "2025-01-01T00:30:00Z", "played": "2025-01-09T00:00:00Z",
         "subs": [("c", "p1"), ("d", "p2")], "votes": [("p3", "c", 2), ("p4", "d", 1)]},
    ]
    PLAYED = ["Opener", "Moved", "Closer"]

    def build(self, rounds=ROUNDS, **kw):
        with sandbox() as root, quiet():
            make_season(root / "data" / "season1", rounds, **kw)
            build.main()
            out = root / "site" / "data"
            read = lambda name: json.loads((out / name).read_text(encoding="utf-8"))
            return {name: read(name + ".json") for name in ("season1", "index", "lookup", "catalog", "vault", "profiles")}

    def test_season_rounds_are_numbered_in_play_order(self):
        season = self.build()["season1"]
        self.assertEqual([r["name"] for r in season["rounds"]], self.PLAYED)

    def test_the_latest_round_is_the_last_one_played(self):
        live = self.build()["index"]["seasons"][0]["liveRound"]
        self.assertEqual((live["number"], live["name"]), (3, "Closer"))

    def test_every_round_number_follows_play_order(self):
        out = self.build()
        number = {"ro": 1, "rm": 2, "rc": 3}
        self.assertEqual({rid: r["number"] for rid, r in out["lookup"]["rounds"].items()}, number)
        self.assertEqual({r["id"]: r["number"] for r in out["catalog"]["rounds"]}, number)
        self.assertEqual({w["roundId"]: w["roundNumber"] for w in out["vault"]["winners"]}, number)
        ann = out["profiles"]["players"]["p1"]["tracks"]
        self.assertEqual({t["roundId"]: t["roundNumber"] for t in ann}, number)

    def test_a_tied_closest_round_names_the_one_played_first(self):
        closest = self.build()["season1"]["highlights"]["closestRound"]
        self.assertEqual((closest["name"], closest["tiedWith"]), ("Moved", ["Closer"]))

    def test_unreviewed_daily_double_rounds_are_listed_in_play_order(self):
        season = self.build(daily_doubles={"reviewedRounds": [], "requests": []})["season1"]
        self.assertEqual(season["dailyDouble"]["unreviewedRounds"], self.PLAYED)

    def test_a_round_with_no_tracks_goes_by_when_it_was_made(self):
        empty = {"id": "rx", "name": "Nobody Came", "created": "2025-01-12T00:00:00Z", "subs": []}
        season = self.build(self.ROUNDS + [empty])["season1"]
        self.assertEqual([r["name"] for r in season["rounds"]], ["Opener", "Moved", "Nobody Came", "Closer"])
        self.assertEqual(season["rounds"][2]["startedAt"], "2025-01-12T00:00:00Z", "no tracks: when it was made")

    def test_each_round_carries_the_day_it_started(self):
        # asked 2026-11-14: Season 3's tiles all said the day the rounds
        # were set up; a round's date is now its first submission
        rounds = {r["name"]: r for r in self.build()["season1"]["rounds"]}
        for r in self.ROUNDS:
            self.assertEqual(rounds[r["name"]]["startedAt"], r["played"], r["name"])
            self.assertEqual(rounds[r["name"]]["created"], r["created"], "created stays as it was")

    def test_the_tile_and_the_round_page_show_the_start(self):
        js = (ROOT / "site" / "rounds.js").read_text(encoding="utf-8")
        shown = '(r.startedAt ? " &middot; " + esc(dateOf(r.startedAt)) : "")'
        for fn in ("function renderList(host, d, opts) {", "function renderRoundPage(d, roundId) {"):
            start = js.index(fn)
            self.assertIn(shown, js[start:js.index("\n  }\n", start)], fn)
        self.assertNotIn("dateOf(r.created)", js)


class Deterministic(unittest.TestCase):
    def test_same_output_under_different_hash_seeds(self):
        # A set of voter ids once leaked Python's per-process hash order into
        # the taste list, so every build differed. Build the same season in
        # fresh interpreters with different seeds and compare byte for byte.
        runner = textwrap.dedent(f"""
            import json, sys
            sys.path.insert(0, {str(ROOT / 'tests')!r})
            from support import build, make_season, sandbox, quiet
            from test_build import TIE_ROUND, SECOND_ROUND
            with sandbox() as root, quiet():
                folder = make_season(root / "data" / "season1", [TIE_ROUND, SECOND_ROUND])
                data, _ = build.build_season(folder, "season1", "Season 1")
            sys.stdout.write(json.dumps(data, sort_keys=False))
        """)
        outputs = set()
        for seed in ("1", "2", "3", "4", "5", "6"):
            env = dict(os.environ, PYTHONHASHSEED=seed)
            res = subprocess.run([sys.executable, "-c", runner], capture_output=True, text=True, env=env,
                                 cwd=str(ROOT / "tests"))
            self.assertEqual(res.returncode, 0, res.stderr)
            outputs.add(res.stdout)
        self.assertEqual(len(outputs), 1)


if __name__ == "__main__":
    unittest.main()
