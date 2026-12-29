"""Local search contracts on synthetic, exact-file plans."""
from pathlib import Path
from random import Random
import sys
from time import perf_counter
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from setlist import planning
from setlist.test_planning import policy, track


def playlist(count):
    rng = Random(42)
    return [track(i, bpm=rng.randrange(90, 140), key=f"{rng.randrange(1, 13)}A",
                  energy=rng.random(), genre=str(i % 4)) for i in range(count)]


def ids(alt):
    return tuple(row["id"] for row in alt["tracks"])


class PolishTests(unittest.TestCase):
    def test_moves(self):
        path = tuple(range(8))
        for move, middle in [("swap", (6, 2, 3, 4, 5, 1)),
                             ("reverse", (6, 5, 4, 3, 2, 1)),
                             (1, (2, 3, 4, 5, 6, 1)), (-1, (6, 1, 2, 3, 4, 5)),
                             (2, (3, 4, 5, 6, 1, 2)), (-2, (5, 6, 1, 2, 3, 4)),
                             (3, (4, 5, 6, 1, 2, 3))]:
            self.assertEqual(planning._move(path, 1, 6, move), (0, *middle, 7))
        self.assertEqual(planning._move(path, 0, 1, "swap"), (1, 0, *path[2:]))

    def test_sixty_track_quality_budget_and_evidence(self):
        real = planning._polish
        measurements = []

        def timed(states, *args):
            start = perf_counter()
            result = real(states, *args)
            measurements.append((perf_counter() - start, [s.score for s in states]))
            return result

        with patch.object(planning, "_polish", timed):
            alts = planning.plan_set(playlist(60), policy(target_minutes=60, max_tracks=60))["alternatives"]
        elapsed, before = measurements[0]
        self.assertLess(elapsed, .100)
        self.assertEqual(len(set(map(ids, alts))), 3)
        self.assertGreater(alts[0]["score"], before[0])
        for alt, score in zip(alts, before):
            self.assertGreaterEqual(alt["score"], score)
            self.assertEqual(alt["duration_s"], 3600)
            self.assertEqual(set(ids(alt)), set(range(60)))
            for field in ("track_score_terms", "track_reasons"):
                self.assertEqual(tuple(item["file_id"] for item in alt[field]), ids(alt))
            self.assertAlmostEqual(alt["score"], sum(term["points"]
                                   for item in alt["track_score_terms"] for term in item["terms"]))
            for left, right, badge, item in zip(alt["tracks"], alt["tracks"][1:],
                                               alt["transitions"], alt["track_score_terms"][1:]):
                self.assertEqual(badge, {"from_id": left["id"], "to_id": right["id"],
                                         **planning.transition_match(left, right)})
                bpm = next(t for t in item["terms"] if t["factor"] == "bpm")
                self.assertEqual(bpm["evidence"]["playing_bpm"], left["bpm"])

    def test_timeout_discards_partial_search(self):
        rows = playlist(20)
        rules = policy(target_minutes=20, max_tracks=20)
        with patch.object(planning, "_polish", lambda states, *args: states):
            baseline = planning.plan_set(rows, rules)
        with patch.object(planning, "perf_counter", side_effect=[0.0] * 400 + [1.0]):
            self.assertEqual(planning.plan_set(rows, rules), baseline)

    def test_deterministic_diverse_ties(self):
        rows = [track(i) for i in range(20)]
        rules = policy(target_minutes=20, max_tracks=20)
        original = planning.plan_set(rows, rules)
        self.assertEqual(original, planning.plan_set(reversed(rows), rules, polish_seed=0))
        paths = set(map(ids, original["alternatives"]))
        self.assertEqual(len(paths), 3)
        other = planning.plan_set(rows, rules, polish_seed=77)
        self.assertNotEqual(paths, set(map(ids, other["alternatives"])))
        with self.assertRaises(ValueError):
            planning.plan_set(rows, rules, polish_seed=True)

    def test_pins_filters_and_phase_membership(self):
        rows = [track(i, bpm=90 if i < 10 else 130) for i in range(22)]
        rows[21]["version"] = "Dirty"
        pins = {0: 5, 7: 2, 19: 12}
        rules = policy(target_minutes=20, max_tracks=20, clean_only=True, exclude=[20],
                       must_include=[11], pinned=[dict(position=i, file_id=k) for i, k in pins.items()],
                       phases=[dict(phase="dinner", target_minutes=10, tolerance_minutes=0, bpm_max=100),
                               dict(phase="open_dancing", target_minutes=10, tolerance_minutes=0,
                                    bpm_min=110, must_include=[18])])
        alts = planning.plan_set(rows, rules)["alternatives"]
        self.assertEqual(len(alts), 3)
        for alt in alts:
            path = ids(alt)
            self.assertEqual({i: path[i] for i in pins}, pins)
            self.assertEqual(set(path[:10]), set(range(10)))
            self.assertEqual(set(path[10:]), set(range(10, 20)))
            self.assertEqual([p["file_ids"] for p in alt["phases"]], [list(path[:10]), list(path[10:])])

    def test_grouped_handoffs_and_membership(self):
        rows = playlist(20)
        rules = policy(target_minutes=20, max_tracks=20)
        groups = [dict(label=str(i), track_ids=list(range(i, i + 5))) for i in range(0, 20, 5)]
        with patch("setlist.mini_sets.cluster", return_value=dict(groups=groups, used_fallback=False)):
            result = planning.plan_set(rows, rules, ai_mini_sets=True)
            with patch.object(planning, "_POLISH_STEPS", 0):
                baseline = planning.plan_set(rows, rules, ai_mini_sets=True)
        blocks = result["mini_sets"]["groups"]
        self.assertEqual(len(blocks), 4)
        self.assertEqual(tuple(i for b in blocks for i in b["track_ids"]), ids(result["alternatives"][0]))
        self.assertEqual(len(set(map(ids, result["alternatives"]))), 3)
        for alt, old in zip(result["alternatives"], baseline["alternatives"]):
            self.assertGreaterEqual(alt["score"], old["score"])
            for i, block in enumerate(blocks):
                self.assertEqual(set(ids(alt)[5*i:5*i+5]), set(block["track_ids"]))
                self.assertEqual(set(ids(alt)[5*i:5*i+5]), set(ids(old)[5*i:5*i+5]))

    def test_sparse_reviewed_playback_cannot_be_rewired(self):
        rows = [track(str(i), content_hash="a" * 64) for i in range(20)]
        playback = dict(windows=[dict(file_id=r["id"], content_hash=r["content_hash"],
                                      entry_s=0, exit_s=60, reviewed=True) for r in rows],
                        overlaps=[dict(from_id=str(i), to_id=str(i+1), seconds=0) for i in range(19)])
        result = planning.plan_set(rows, policy(target_minutes=20, max_tracks=20), playback=playback)
        self.assertEqual(list(map(ids, result["alternatives"])), [tuple(map(str, range(20)))])
        self.assertEqual(result["alternatives"][0]["estimated_elapsed_s"], 1200)
