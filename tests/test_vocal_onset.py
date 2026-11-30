"""Vocal-onset tests. Synthetic envelopes and word lists only. No audio files."""
import sys
import unittest
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "engine"))
import lyrics
import rules


def _track(samples, bar=2.0, hop=0.05):
    tr = rules.Track.__new__(rules.Track)
    tr.stems = {"vocals": np.asarray(samples, dtype=float)}
    tr.stem_hop = hop
    tr.grid = type("G", (), {"bar": bar})()
    return tr


class VocalOnsetTests(unittest.TestCase):
    def test_sustained_rise_after_silence(self):
        x = np.zeros(400)
        x[80:200] = 1
        self.assertEqual(_track(x).vocal_onset_near(4.0, 2.0), 80 * 0.05)

    def test_onset_at_frame_zero(self):
        x = np.zeros(200)
        x[:80] = 1
        self.assertEqual(_track(x).vocal_onset_near(0.0, 1.0), 0.0)

    def test_window_end_is_inclusive(self):
        x = np.zeros(400)
        x[100:180] = 1
        self.assertEqual(_track(x).vocal_onset_near(4.0, 1.0), 5.0)

    def test_onset_one_hop_past_the_window_is_ignored(self):
        x = np.zeros(400)
        x[101:180] = 1
        self.assertIsNone(_track(x).vocal_onset_near(4.0, 1.0))

    def test_short_blip_is_not_an_onset(self):
        x = np.zeros(400)
        x[100:110] = 1
        self.assertIsNone(_track(x).vocal_onset_near(5.0, 2.0))

    def test_rise_inside_a_still_active_bar_is_ignored(self):
        x = np.zeros(200)
        x[:40] = 1
        x[50:120] = 1
        # Window covers the second rise only. The previous bar is still mostly vocal.
        self.assertIsNone(_track(x).vocal_onset_near(2.5, 0.4))

    def test_no_stems(self):
        tr = _track(np.zeros(10))
        tr.stems = None
        self.assertIsNone(tr.vocal_onset_near(1.0, 1.0))

    def test_draft_moves_start_to_the_vocal_bar(self):
        bar = 2.0
        segs = [("intro", 0, 16), ("verse", 16, 32), ("chorus", 32, 40), ("outro", 40, 48)]
        tr = rules.Track.__new__(rules.Track)
        tr.nn = "T"
        tr.fps = 50
        tr.grid = type("G", (), {})()
        g = tr.grid
        g.bpm, g.spb, g.bar, g.t1 = 120.0, 0.5, bar, 0.0
        g.offset = g.fit = 0.0
        g.fit = 1.0
        g.healthy, g.ratio, g.flags = True, 1, []
        g.bar_of = lambda t: (t - g.t1) / g.bar
        g.tbar = lambda j: g.t1 + j * g.bar
        g.beat_of = lambda t: (t - g.t1) / g.spb
        g.tbeat = lambda k: g.t1 + k * g.spb
        tr.dur = 48 * bar + 4
        n = int(tr.dur * tr.fps)
        tr.db = np.full(n, -6.0)
        tr.ref = 0.0
        tr.peak = np.full(n, 0.5)
        tr.t_on = 0.0
        tr.t_off = 48 * bar
        tr.db[int(tr.t_off * tr.fps):] = -80
        tr.sf = [{"label": lab, "start": a * bar, "end": b * bar} for lab, a, b in segs]
        tr.a1 = None
        tr.acts = None
        tr.stem_hop = 0.05
        m = int(tr.dur / tr.stem_hop) + 1
        v = np.zeros(m)
        v[int(17 * bar / tr.stem_hop):int(tr.t_off / tr.stem_hop)] = 1
        v[0] = 0
        v[-1] = 1
        tr.stems = {"vocals": v, "drums": np.ones(m), "bass": np.ones(m), "other": np.ones(m)}
        got = rules.draft(tr, "songformer")["cues"]["B"]
        self.assertEqual(got["bar"], 17)
        self.assertIn("B refined by vocal onset", got["flags"])


class LyricOnsetTests(unittest.TestCase):
    def test_first_sung_skips_a_lone_adlib(self):
        words = [{"word": "yeah", "start": 1.0, "end": 1.2, "score": 0.9}]
        words += [{"word": w, "start": 10 + i * 0.4, "end": 10.3 + i * 0.4, "score": 0.9} for i, w in enumerate("come on now go".split())]
        self.assertEqual(lyrics.first_sung({"words": words}), 10.0)

    def test_first_sung_uses_time_not_list_order(self):
        late = [{"word": w, "start": 20 + i * 0.3, "end": 20.2 + i * 0.3, "score": 0.9} for i, w in enumerate("one two three four".split())]
        early = [{"word": w, "start": 5 + i * 0.3, "end": 5.2 + i * 0.3, "score": 0.9} for i, w in enumerate("here we go now".split())]
        self.assertEqual(lyrics.first_sung({"words": late + early}), 5.0)

    def test_gap_of_exactly_three_seconds_breaks_the_run(self):
        # 5.0 - 2.0 == 3.0, and the rule is a strict less-than.
        words = [
            {"word": "one", "start": 0.0, "end": 1.0, "score": 0.9},
            {"word": "two", "start": 1.2, "end": 2.0, "score": 0.9},
            {"word": "three", "start": 5.0, "end": 6.0, "score": 0.9},
            {"word": "four", "start": 6.2, "end": 7.0, "score": 0.9},
        ]
        self.assertIsNone(lyrics.first_sung({"words": words}))

    def test_low_score_and_punctuation_are_dropped(self):
        words = [{"word": "...", "start": 0.0, "end": 0.1, "score": 0.9}]
        words += [{"word": "no", "start": 1, "end": 1.2, "score": 0.1}]
        words += [{"word": w, "start": 3 + i * 0.3, "end": 3.2 + i * 0.3, "score": 0.5} for i, w in enumerate("a b c d".split())]
        self.assertEqual(lyrics.first_sung({"words": words}), 3.0)

    def test_pickup_bar_second_half_goes_to_the_next_downbeat(self):
        g = {"t1": 0.0, "bar_s": 2.0}
        self.assertEqual(lyrics.pickup_bar(0.9, g), 0)
        self.assertEqual(lyrics.pickup_bar(1.0, g), 1)
        self.assertEqual(lyrics.pickup_bar(1.9, g), 1)

    def test_vocal_drop_finds_the_quiet_bar(self):
        hop = 0.05
        v = np.ones(400)
        v[int(6 * 2 / hop):] = 0  # quiet from bar 6 on; bar length 2s
        w = {"stems": {"vocals": v, "hop_s": hop}}
        g = {"t1": 0.0, "bar_s": 2.0}
        self.assertEqual(lyrics.vocal_drop_bar(w, g, 6), 6)

    def test_negative_bar_does_not_alias_the_first_sample(self):
        hop = 0.05
        v = np.zeros(200)
        v[0] = 1  # one loud sample; bar 0 as a whole is quiet
        w = {"stems": {"vocals": v, "hop_s": hop}}
        g = {"t1": 0.0, "bar_s": 1.0}
        self.assertIsNone(lyrics.vocal_drop_bar(w, g, 0, win=2))

    def test_no_stem_means_no_drop(self):
        self.assertIsNone(lyrics.vocal_drop_bar({"stems": None}, {"t1": 0.0, "bar_s": 2.0}, 4))


if __name__ == "__main__":
    unittest.main()
