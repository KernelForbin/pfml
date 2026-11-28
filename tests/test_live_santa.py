"""LIVE TEST: Secret Santa, against the real database and Edge Function.

Skipped unless PFML_LIVE=1, and needs SUPABASE_URL and SUPABASE_SECRET_KEY
in .env, supabase/migrations/2026-11-28_secret_santa.sql run and the santa
Edge Function deployed. Checks the functions are there, that the secret
key (which signs in as nobody, so isn't a member or the admin) gets nothing
from the pages' functions, and that a stranger is turned away by every one
of them, the tables and the Edge Function. Nothing is written, and no pair
is ever read: the function-only calls are asked about a draw that doesn't
exist. The whole flow is rehearsed by
supabase/checks/2026-11-28_secret_santa_rehearsal.sql, which the user runs.

    PFML_LIVE=1 python -m unittest discover -s tests -p test_live_santa.py -v
"""
import json
import os
import re
import unittest
import urllib.error
import urllib.request

import support  # noqa: F401  (puts scripts/ on the path)
import supa  # noqa: E402

LIVE = os.environ.get("PFML_LIVE") == "1"
NOBODY = "00000000-0000-0000-0000-000000000000"

PAGE_CALLS = (("santa_status", {}), ("my_messages", {}), ("santa_draws_list", {}),
              ("santa_reveal", {"p_draw": "no-such-draw"}), ("santa_wipe", {"p_draw": "no-such-draw"}))
FUNCTION_CALLS = (("santa_members", {"p_players": []}), ("santa_emails", {"p_draw": "no-such-draw"}),
                  ("santa_box", {"p_user": NOBODY}), ("santa_boxes", {"p_draw": "no-such-draw"}),
                  ("santa_save", {"p_draw": "x", "p_label": "x", "p_dry": True, "p_by": NOBODY, "p_pairs": []}),
                  ("santa_take_out", {"p_draw": "x", "p_by": NOBODY, "p_gone": NOBODY, "p_giver": NOBODY, "p_box": "x"}))


def has_keys():
    supa._load_env_file()
    return all(os.environ.get(n) for n in ("SUPABASE_URL", "SUPABASE_SECRET_KEY"))


def stranger(path, body=None, functions=False):
    cfg = (support.ROOT / "site" / "config.js").read_text(encoding="utf-8")
    url = re.search(r"https://[a-z0-9]+\.supabase\.co", cfg).group(0)
    key = re.search(r'"(sb_publishable_[^"]+)"', cfg).group(1)
    base = f"{url}/functions/v1/" if functions else f"{url}/rest/v1/"
    req = urllib.request.Request(base + path, data=None if body is None else json.dumps(body).encode(),
                                 method="GET" if body is None else "POST",
                                 headers={"apikey": key, "Content-Type": "application/json"})
    return urllib.request.urlopen(req, timeout=30)


@unittest.skipUnless(LIVE and has_keys(), "live network test; set PFML_LIVE=1, with the keys in .env")
class LiveSanta(unittest.TestCase):
    def test_the_pages_functions_give_nobody_anything(self):
        for name in ("santa_status", "my_messages", "santa_draws_list"):
            with self.subTest(name):
                self.assertEqual(supa.request("POST", f"/rest/v1/rpc/{name}", body={}), [])
        for name, refusal in (("santa_reveal", "Only the admin can reveal a draw."),
                              ("santa_wipe", "Only the admin can throw a draw away.")):
            with self.subTest(name):
                with self.assertRaises(SystemExit) as caught:
                    supa.request("POST", f"/rest/v1/rpc/{name}", body={"p_draw": "no-such-draw"})
                self.assertIn(refusal, str(caught.exception))

    def test_the_functions_own_calls_are_there(self):
        # asked about nothing, so they answer nothing and change nothing
        self.assertEqual(supa.request("POST", "/rest/v1/rpc/santa_box", body={"p_user": NOBODY}), [])
        self.assertEqual(supa.request("POST", "/rest/v1/rpc/santa_boxes", body={"p_draw": "no-such-draw"}), [])
        self.assertEqual(supa.request("POST", "/rest/v1/rpc/santa_emails", body={"p_draw": "no-such-draw"}), [])
        with self.assertRaises(SystemExit) as caught:
            supa.request("POST", "/rest/v1/rpc/santa_save", body=dict(FUNCTION_CALLS[4][1]))
        self.assertIn("Only the admin can draw.", str(caught.exception))

    def test_a_stranger_is_refused(self):
        for name, body in PAGE_CALLS + FUNCTION_CALLS:
            with self.subTest(name):
                with self.assertRaises(urllib.error.HTTPError) as caught:
                    stranger(f"rpc/{name}", body)
                self.assertIn(caught.exception.code, (401, 403, 404))

    def test_a_stranger_cant_read_the_tables(self):
        for table in ("santa_draws", "santa_pairs", "member_messages"):
            with self.subTest(table):
                with self.assertRaises(urllib.error.HTTPError) as caught:
                    stranger(f"{table}?select=*")
                self.assertIn(caught.exception.code, (401, 403, 404))

    def test_the_edge_function_is_there_and_turns_a_stranger_away(self):
        # 401, not 404: it's deployed, and wants a member
        for action in ("mine", "reveal", "draw"):
            with self.subTest(action):
                with self.assertRaises(urllib.error.HTTPError) as caught:
                    stranger("santa", {"action": action}, functions=True)
                self.assertIn(caught.exception.code, (401, 403))


if __name__ == "__main__":
    unittest.main()
