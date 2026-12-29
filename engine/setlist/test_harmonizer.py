"""Synthetic harmonizer regression tests and directed bridge contracts."""
import copy
import unittest

from setlist import SetlistContext, SetlistSettings, rank_next_song, solve_bridge, transition_match
from setlist.planning import plan_set, validate_policy
from setlist.test_planning import policy, track


A = track("a", bpm=120, key="8A")
B = track("b", bpm=122, key="9A")
C = track("c", bpm=120, key="3A")
DEFAULTS = dict(bpm_key_balance=.5, harmonic_mode="safe", tempo_direction="any")


def pair(left=A, right=B, **options):
    rules = policy(pinned=[{"position": 0, "file_id": left["id"]}],
                   must_include=[right["id"]], **options)
    return plan_set([left, right], rules)["alternatives"][0]


class HarmonizerTests(unittest.TestCase):
    def test_original_scores_order_and_explicit_defaults(self):
        result = plan_set([A, B, C], policy())
        self.assertEqual(result, plan_set([A, B, C], policy(**DEFAULTS)))
        self.assertEqual([([t["id"] for t in alt["tracks"]], alt["score"])
                          for alt in result["alternatives"]],
                         [(["b", "a"], 15.140983606557377), (["a", "b"], 15.1),
                          (["a", "c"], 12.0)])
        for alt in result["alternatives"]:
            left, right = alt["tracks"]
            self.assertEqual(alt["transitions"], [
                {"from_id": left["id"], "to_id": right["id"], **transition_match(left, right)}])
        self.assertEqual(plan_set([A], policy(target_minutes=1))["alternatives"][0]["transitions"], [])

    def test_sparse_normalization_and_phase_rejection(self):
        self.assertEqual(validate_policy(policy()), policy(clean_only=False, exclude=[],
                                                           must_include=[], pinned=[]))
        phase = dict(phase="dinner", target_minutes=2, tolerance_minutes=0)
        for key, value in dict(DEFAULTS, max_bpm_jump=4).items():
            with self.subTest(key=key):
                normalized = validate_policy(policy(phases=[phase], **{key: value}))
                self.assertEqual(normalized[key], value)
                self.assertNotIn(key, normalized["phases"][0])
                self.assertEqual(validate_policy(normalized), normalized)
                with self.assertRaises(ValueError):
                    validate_policy(policy(phases=[phase | {key: value}]))

    def test_invalid_controls(self):
        invalid = [True, False, -1, "1", [], float("nan"), float("inf"), -float("inf")]
        for name, values in {
            "bpm_key_balance": invalid + [1.01, None],
            "max_bpm_jump": invalid + [0, None],
            "tempo_direction": ["up", None, 1, []],
            "harmonic_mode": ["Bold", None, True, {}],
        }.items():
            for value in values:
                with self.subTest(name=name, value=value):
                    with self.assertRaises(ValueError):
                        validate_policy(policy(**{name: value}))
                    if name != "max_bpm_jump" or value is not None:
                        with self.assertRaises(ValueError):
                            SetlistSettings(**{name: value})

    def test_balance_only_scales_transition_terms(self):
        for balance, score in [(0, 19), (.5, 15.1), (1, 11.2)]:
            self.assertAlmostEqual(pair(bpm_key_balance=balance)["score"], score)
            self.assertAlmostEqual(pair(A | {"genre": "Pop"}, B | {"genre": "Pop"},
                                        bpm_key_balance=balance)["score"], score + 6)
        for balance, expected in [(0, "c"), (1, "b")]:
            result = plan_set([A, B, C], policy(bpm_key_balance=balance,
                              pinned=[{"position": 0, "file_id": "a"}]))
            self.assertEqual(result["alternatives"][0]["tracks"][1]["id"], expected)

    def test_safe_and_bold_wrap_and_forward_only(self):
        left = A | {"key": "12A"}
        for key, label, fit in [("12A", "same", 1), ("12B", "relative", .8),
                                ("1A", "+1", .7), ("11A", "-1", .7),
                                ("2A", "+2 energy boost", .6), ("10A", "clash", 0),
                                ("11B", "diagonal", .5), ("1B", "diagonal", .5)]:
            right = B | {"key": key}
            with self.subTest(key=key):
                bold = SetlistSettings(harmonic_mode="bold")
                self.assertEqual(transition_match(left, right, bold)["camelot_move"], label)
                self.assertAlmostEqual(pair(left, right, harmonic_mode="bold")["score"], 9.5 + fit * 8)
                safe = fit if fit >= .7 else 0
                self.assertAlmostEqual(pair(left, right)["score"], 9.5 + safe * 8)

    def test_soft_cap_equivalent_tempos_and_required_files(self):
        for start, end, delta in [(120, 62, 2), (60, 118, -2), (120, 118, -2)]:
            left, right = A | {"bpm": start}, B | {"bpm": end}
            base = pair(left, right)
            self.assertEqual(pair(left, right, max_bpm_jump=2), base)
            capped = pair(left, right, max_bpm_jump=1)
            self.assertLess(capped["score"], base["score"])
            badge = capped["transitions"][0]
            self.assertEqual((badge["bpm_delta"], badge["tier"]), (delta, "clash"))
            self.assertIn("cap", badge["reason"])

    def test_direction_and_phase_boundaries(self):
        for end, preferred, against in [(62, "ascending", "descending"),
                                        (58, "descending", "ascending")]:
            right = B | {"bpm": end}
            baseline = pair(A, right)["score"]
            self.assertGreater(pair(A, right, tempo_direction=preferred)["score"], baseline)
            self.assertLess(pair(A, right, tempo_direction=against)["score"], baseline)
        self.assertEqual(pair(tempo_direction="phase_arc"), pair())
        for label, direction in [("Warm up", "ascending"), ("Build", "ascending"),
                                 ("Last dance", "descending"), ("Reception", "any")]:
            phases = [dict(phase="dinner", target_minutes=1, tolerance_minutes=0),
                      dict(phase="open_dancing", label=label, target_minutes=1, tolerance_minutes=0)]
            arc = pair(tempo_direction="phase_arc", phases=phases)
            self.assertEqual(arc["score"], pair(tempo_direction=direction)["score"])
            self.assertEqual(arc["transitions"], pair(tempo_direction=direction)["transitions"])
        peak = dict(tempo_direction="phase_arc", phases=[
            dict(phase="open_dancing", label="Peak", target_minutes=2, tolerance_minutes=0)])
        self.assertLess(pair(**peak)["score"], pair()["score"])
        self.assertGreater(pair(A, C, **peak)["score"], pair(A, C)["score"])

    def test_shared_live_settings_follow_explicit_build_stage(self):
        context = SetlistContext(explicit_phase="open_dancing", energy_stage="build")
        settings = SetlistSettings(tempo_direction="phase_arc")
        self.assertEqual(rank_next_song(context, [B], A, settings=settings)[0].score,
                         pair(tempo_direction="ascending")["score"])

    def test_badge_evidence(self):
        match = transition_match(A | {"energy": 40}, B | {"energy": 65})
        self.assertEqual(match, dict(tier="yellow", camelot_move="+1", bpm_delta=2,
                                     reason="8A -> 9A (+1) · +2 BPM · Energy lift"))
        self.assertEqual(transition_match(A, {})["camelot_move"], "unknown")
        self.assertIsNone(transition_match(A, {})["bpm_delta"])
        self.assertEqual(transition_match(A, B | {"key": "8B"})["tier"], "green")
        self.assertEqual(transition_match(A, A | {"bpm": 125})["tier"], "yellow")
        self.assertEqual(transition_match(A, C)["tier"], "clash")
        self.assertEqual(transition_match(A, B, {"tempo_direction": "descending"})["tier"], "clash")
        for key in ("10A", "7B"):
            right = B | {"key": key}
            self.assertEqual(transition_match(A, right)["tier"], "clash")
            self.assertEqual(transition_match(A, right, {"harmonic_mode": "bold"})["tier"], "blue")


class BridgeTests(unittest.TestCase):
    def test_ranking_leg_scores_badges_limit_and_ties(self):
        end = B | {"key": "10A"}
        middle = track("m", bpm=121, key="9A")
        library = [C, middle, middle | {"id": "d"}]
        original = copy.deepcopy(library)
        result = solve_bridge(A, end, library)
        self.assertEqual(result, solve_bridge(A, end, reversed(library)))
        self.assertEqual([r["file_id"] for r in result], ["d", "m", "c"])
        self.assertEqual(result[:1], solve_bridge(A, end, library, limit=1))
        legs = [pair(A, middle), pair(middle, end)]
        self.assertEqual(result[1]["score"], sum(leg["score"] for leg in legs))
        self.assertEqual(result[1]["transitions"], [leg["transitions"][0] for leg in legs])
        self.assertEqual(library, original)

    def test_clean_exclusion_and_endpoint_versions(self):
        good = C | {"title": "Good (Clean)", "version": None}
        rejected = [A, B, A | {"id": "other", "title": "Song a (Clean)"},
                    B | {"id": "edit", "version": "Clean Intro"},
                    C | {"id": "dirty", "title": "Bad (Dirty)"},
                    C | {"id": "explicit", "version": "Explicit"},
                    C | {"id": "unknown", "version": None}, C | {"id": "excluded"}]
        rules = {"clean_only": True, "exclude": ["excluded"]}
        self.assertEqual(solve_bridge(A, B, rejected, rules), [])
        self.assertEqual([r["track"] for r in solve_bridge(A, B, rejected + [good], rules)], [good])

    def test_energy_and_harmonize_preferences(self):
        low, high = C | {"id": "low", "energy": .4}, C | {"id": "high", "energy": .82}
        for rules, expected in [({"phase": "warm_up"}, "low"), ({"phase": "peak"}, "high"),
                                ({"energy_target": .4}, "low"), ({"phase": "dinner"}, "low")]:
            self.assertEqual(solve_bridge(A, B, [low, high], rules)[0]["file_id"], expected)
        boost = C | {"key": "10A"}
        rules = {"bpm_key_balance": 1}
        self.assertEqual(solve_bridge(A, B, [boost], rules), [])
        result = solve_bridge(A, B, [boost], rules | {"harmonic_mode": "bold"})
        self.assertEqual(result[0]["transitions"][0]["tier"], "blue")

    def test_empty_unusable_and_invalid(self):
        for records in ([], [track("missing")], [C | {"bpm": 100}]):
            self.assertEqual(solve_bridge(A, B, records), [])
        for limit in (True, 0, -1, 2.5, "3"):
            with self.assertRaises(ValueError):
                solve_bridge(A, B, [], limit=limit)
        for rules in ([], False, {"clean_only": 1}, {"exclude": [True]}, {"max_bpm_jump": 0}):
            with self.assertRaises(ValueError):
                solve_bridge(A, B, [], rules)
        for library in (None, {}, "tracks", [None], [{}]):
            with self.assertRaises(ValueError):
                solve_bridge(A, B, library)
