"""Cue-layout tests. Synthetic grids and section lists only. No audio files."""
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "engine"))
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "docs" / "google-handover"))
import rules_v2
import test_rules_v2
from models_and_rules import (
    BarStemEnergy, ClassifiedSegment, DJCueProfile, ParametricCueEngine, TrackBlueprint,
)


class ApprovedLayoutTests(unittest.TestCase):
    def setUp(self):
        self.profile = dict(rules_v2.PROFILE)
        self.bar_energy = rules_v2.bar_energy
        self.stems = rules_v2._stems
        rules_v2.PROFILE["use_lyrics"] = False
        rules_v2.bar_energy = lambda nn, g: (lambda j: -5.0, 300.0)
        rules_v2._stems = lambda nn: None

    def tearDown(self):
        rules_v2.PROFILE.clear()
        rules_v2.PROFILE.update(self.profile)
        rules_v2.bar_energy = self.bar_energy
        rules_v2._stems = self.stems

    def test_existing_layout_cases(self):
        test_rules_v2.test_layout()
        test_rules_v2.test_a_rule()
        test_rules_v2.test_cd_never_auto()
        test_rules_v2.test_first_chorus_not_on_start()
        test_rules_v2.test_no_intro()
        test_rules_v2.test_exit_tail_bar()
        test_rules_v2.test_go_16_option()
        test_rules_v2.test_loops_suggest_only()
        test_rules_v2.test_a_fits_on_a_negative_bar_index()
        test_rules_v2.test_last_chorus_label_is_flagged()

    def test_slots_and_empty_ef(self):
        c = test_rules_v2.run(test_rules_v2.mk(B=12))
        self.assertEqual([c["A"]["name"], c["B"]["name"], c["G"]["name"], c["H"]["name"]], ["8BS", "START", "GO", "EXIT"])
        self.assertEqual(c["E"]["status"], "empty")
        self.assertEqual(c["F"]["status"], "empty")
        self.assertEqual(c["C"]["status"], "suggest")
        self.assertEqual(c["D"]["status"], "suggest")

    def test_low_confidence_stays_in_review(self):
        c = test_rules_v2.run(test_rules_v2.mk(conf=0.5))
        self.assertEqual(c["B"]["status"], "review")
        self.assertEqual(c["H"]["status"], "review")
        self.assertNotEqual(c["C"]["status"], "set")


def _energy(idx, voc=-10, drm=-10, bas=-10, oth=-10):
    return BarStemEnergy(idx, voc, drm, bas, oth)


def _seg(role, start, end, conf=0.9):
    return ClassifiedSegment(0, role, start, end, 0.0, conf, "")


class HandoverLayoutTests(unittest.TestCase):
    def test_vocal_start_and_choruses_follow_the_segments(self):
        downbeats = [i * 2.0 for i in range(40)]
        bp = TrackBlueprint(
            "h", "synthetic", "A", "T", 120.0, downbeats,
            [_energy(i) for i in range(40)],
            [_seg("INTRO", 0, 8), _seg("VERSE", 8, 16), _seg("CHORUS_FULL", 16, 24, 0.8), _seg("CHORUS_FULL", 32, 36, 0.85)],
            [], 0.9)
        cues, loops, outro = ParametricCueEngine.generate_cues_and_loops(bp, DJCueProfile())
        by = {c.slot: c for c in cues}
        self.assertEqual(by[2].name, "VOCAL START")
        self.assertEqual(by[2].position_ms, 16000)
        self.assertEqual(by[2].downbeat_idx, 8)
        self.assertEqual(by[3].name, "CHORUS 1")
        self.assertEqual(by[3].downbeat_idx, 16)
        self.assertEqual(by[4].name, "LAST CHORUS")
        self.assertEqual(by[4].downbeat_idx, 32)
        self.assertEqual(by[1].downbeat_idx, 4)
        self.assertEqual(outro, "VOC+BEAT")
        self.assertEqual([l.slot for l in loops], [0, 1])

    def test_negative_mix_out_index_does_not_read_the_end(self):
        loud = [_energy(0, voc=-10, drm=-10, bas=-10, oth=-10)]
        self.assertEqual(ParametricCueEngine.classify_mix_out_character(-1, loud)[0], "COLD END")
        self.assertEqual(ParametricCueEngine.classify_mix_out_character(0, [])[0], "COLD END")

    def test_no_downbeats(self):
        bp = TrackBlueprint("h", "synthetic", "A", "T", 120.0, [], [], [], [], 0.0)
        self.assertEqual(ParametricCueEngine.generate_cues_and_loops(bp, DJCueProfile()), ([], [], "UNKNOWN"))


if __name__ == "__main__":
    unittest.main()
