"""Offline contracts for optional grouping and the shared Gemini ledger."""
import datetime
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import Mock, patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import gemini_assist
from setlist.planning import plan_set
from setlist.test_planning import track, policy


def group(label, *ids):
    return {"label": label, "summary": "Fixture", "track_ids": list(ids)}


class MiniSetsTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.cache = Path(temp.name)
        for name, value in (("load_api_key", lambda: "fixture"),
                            ("model_name", lambda: "fixture"),
                            ("PRICES", {"fixture": (2, 12), "other": (2, 12)}),
                            ("PRICING_VALID_UNTIL", datetime.date.max)):
            mock = patch.object(gemini_assist, name, value)
            mock.start()
            self.addCleanup(mock.stop)
        self.tracks = [track(i, bpm=bpm, key="8A" if i < 3 else "2A",
                             energy=.3 if i < 3 else .9, year=1990)
                       for i, bpm in enumerate([100, 108, 104, 125, 120, 130])]
        self.rules = policy(target_minutes=6, max_tracks=6)
        self.caller = Mock(return_value=({"mini_sets": [group("Peak", 5, 4, 3),
                                                       group("Warm", 2, 1, 0)]}, .001))

    def plan(self, **kwargs):
        return plan_set(self.tracks, self.rules, ai_mini_sets=True, cache_dir=self.cache,
                        caller=self.caller, **kwargs)

    def assertFallback(self, status, **kwargs):
        result = self.plan(**kwargs)
        meta = result.pop("mini_sets")
        self.assertTrue(meta["used_fallback"])
        self.assertEqual(meta["status"], "fallback_" + status)
        self.assertEqual(result, plan_set(self.tracks, self.rules))

    def test_order_and_cache(self):
        result = self.plan()
        meta = result["mini_sets"]
        self.assertEqual(meta["status"], "grouped")
        self.assertEqual([g["label"] for g in meta["groups"]], ["Warm", "Peak"])
        self.assertEqual(meta["groups"][0]["handoff_to_next"], "echo_out")
        self.assertIsNone(meta["groups"][1]["handoff_to_next"])
        ids = [i for g in meta["groups"] for i in g["track_ids"]]
        self.assertEqual(sorted(ids), list(range(6)))
        self.assertEqual(ids, [t["id"] for t in result["alternatives"][0]["tracks"]])
        for g in meta["groups"]:
            block = [self.tracks[i] for i in g["track_ids"]]
            expected = plan_set(block, policy(target_minutes=3, max_tracks=3))
            self.assertEqual(block, expected["alternatives"][0]["tracks"])
        self.tracks.reverse()
        again = self.plan()
        self.assertTrue(again["mini_sets"]["cache_hit"])
        self.assertEqual(result["alternatives"], again["alternatives"])
        self.caller.assert_called_once()
        self.assertNotIn("path", self.caller.call_args.args[0]["tracks"][0])
        self.assertEqual(json.loads((self.cache / "spending.ledger").read_text())["spent_usd"], .001)

    def test_cache_identity(self):
        self.plan()
        self.plan(vibe_notes="dance")
        self.rules["must_include"] = [0]
        self.plan()
        self.tracks[0]["id"] = "0"
        self.rules["must_include"] = []
        self.plan()
        with patch.object(gemini_assist, "model_name", return_value="other"):
            self.plan()
        self.assertEqual(self.caller.call_count, 5)

    def test_constraints(self):
        self.rules.update(pinned=[{"position": 1, "file_id": 2}], must_include=[4],
                          clean_only=True, phases=[
                              {"phase": name, "must_include": ids, "target_minutes": 3, "tolerance_minutes": 0}
                              for name, ids in [("dinner", [0, 1, 2]), ("open_dancing", [3, 4, 5])]])
        result = self.plan()
        self.assertFalse(result["mini_sets"]["used_fallback"])
        for alt in result["alternatives"]:
            self.assertEqual(alt["tracks"][1]["id"], 2)
            self.assertIn(4, alt["phases"][1]["file_ids"])
        self.rules.pop("phases")
        self.rules["pinned"].append({"position": 2, "file_id": 4})
        self.assertFallback("constraints")

    def test_repairs_and_invalid(self):
        self.caller.return_value = ({"mini_sets": [group("A", 1, 1, 2, 90)]}, .001)
        meta = self.plan()["mini_sets"]
        self.assertIn("Repaired", meta["note"])
        self.assertEqual({g["label"] for g in meta["groups"]}, {"A", "Other"})
        for index, answer in enumerate(["{", {}, {"mini_sets": [group("A", 99)]},
                                        {"mini_sets": [group("X" * 81, 1)]},
                                        {"mini_sets": [group("A", True)]}]):
            self.caller.return_value = (answer, .001)
            self.assertFallback("invalid_response", vibe_notes=str(index))
        self.caller.side_effect = gemini_assist.ResponseError("invalid JSON", .001)
        self.assertFallback("invalid_response", vibe_notes="truncated")

    def test_provider_failures(self):
        with patch.object(gemini_assist, "load_api_key", return_value=None):
            self.assertFallback("unconfigured")
        with patch.object(gemini_assist, "PRICING_VALID_UNTIL", datetime.date.min):
            self.assertFallback("disabled_provider")
        self.assertFallback("budget", spend_cap=0)
        self.caller.assert_not_called()
        self.caller.side_effect = OSError("offline")
        self.assertFallback("offline")
        self.assertFallback("budget")
        self.caller.assert_called_once()

    def test_disabled_and_validation(self):
        original = plan_set(self.tracks, self.rules)
        self.assertNotIn("mini_sets", original)
        disabled = plan_set(self.tracks, self.rules, ai_mini_sets=False, caller=self.caller)
        self.assertEqual(json.dumps(original), json.dumps(disabled))
        self.caller.assert_not_called()
        for args in ({"ai_mini_sets": 1}, {"vibe_notes": None}, {"vibe_notes": "a" * 501}):
            with self.assertRaises(ValueError):
                plan_set(self.tracks, self.rules, **args)
