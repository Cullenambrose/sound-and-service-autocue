"""Markers2 and Markers_ tests. Synthetic tag bytes only. No audio files and no crates."""
import os
import struct
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "engine"))
sys.path.insert(0, str(ROOT / "docs" / "google-handover"))

import read_serato
from serato_io import SeratoTagAndCrateManager
from serato_tags import (
    Cue, Loop, SeratoWriteRefused, assert_write_allowed, build_markers2, build_markers_,
    check_existing_tags, cue_entry_bytes, decode_serato32, encode_serato32, has_user_markers2,
    has_user_markers_, loop_entry_bytes, parse_markers2, parse_markers_,
)
from models_and_rules import SeratoCuePoint, SeratoSavedLoop

_CC0000_CUE = bytes.fromhex("00 00 00 00 00 00 00 cc 00 00 00 00 00")
_EMPTY_LOOP = bytes.fromhex("7f7f7f7f7f7f7f7f7f7f007f7f7f7f7f000000000300")
_SET_CUE0 = bytes.fromhex("00000000007f7f7f7f7f007f7f7f7f7f063000000100")


class Serato32Tests(unittest.TestCase):
    def test_known_colors(self):
        self.assertEqual(encode_serato32(0xCC, 0x00, 0x00), bytes.fromhex("06300000"))
        self.assertEqual(encode_serato32(0xFF, 0xFF, 0xFF), bytes.fromhex("077f7f7f"))
        self.assertEqual(decode_serato32(bytes.fromhex("06300000")), (0xCC, 0x00, 0x00))

    def test_positions_round_trip(self):
        for ms in (0, 1, 127, 128, 255, 256, 1000, 218456, 0xFFFFFF):
            word = encode_serato32((ms >> 16) & 0xFF, (ms >> 8) & 0xFF, ms & 0xFF)
            a, b, c = decode_serato32(word)
            self.assertEqual((a << 16) | (b << 8) | c, ms)


class Markers2Tests(unittest.TestCase):
    def _cues(self):
        return [
            Cue(0, 0, (0xCC, 0x00, 0x00), ""),
            Cue(3, 12500, (0x00, 0xCC, 0x00), "START"),
        ]

    def _loop(self):
        return Loop(0, 0, 2086, (0x27, 0xAA, 0xE1), "", False)

    def test_entry_bytes_match_the_spec(self):
        cue = cue_entry_bytes(self._cues()[0])
        self.assertEqual(cue, b"CUE\x00" + struct.pack(">I", len(_CC0000_CUE)) + _CC0000_CUE)
        loop = loop_entry_bytes(self._loop())
        payload = bytes.fromhex("00000000000000000826ffffffff0027aae10000") + b"\x00"
        self.assertEqual(loop, b"LOOP\x00" + struct.pack(">I", len(payload)) + payload)

    def test_tag_framing_and_round_trip(self):
        data = build_markers2(self._cues(), [self._loop()], track_color=(255, 255, 255), beatgrid_locked=True)
        self.assertGreaterEqual(len(data), 470)
        self.assertEqual(data[:2], b"\x01\x01")
        body = data[2:].split(b"\x00", 1)[0]
        self.assertTrue(all(len(line) <= 72 for line in body.split(b"\n")))
        parsed = parse_markers2(data)
        self.assertEqual(parsed["color"], (255, 255, 255))
        self.assertIs(parsed["beatgrid_locked"], True)
        self.assertEqual(parsed["cues"][0]["position_ms"], 0)
        self.assertEqual(parsed["cues"][0]["color_rgb"], (0xCC, 0, 0))
        self.assertEqual(parsed["cues"][1]["name"], "START")
        self.assertEqual(parsed["cues"][1]["index"], 3)
        self.assertEqual(parsed["loops"][0]["end_ms"], 2086)
        self.assertEqual(parsed["loops"][0]["color_rgb"], (0x27, 0xAA, 0xE1))
        self.assertFalse(parsed["loops"][0]["locked"])
        via_repo = {c["index"]: c for c in read_serato.markers2(data) if c["type"] == "CUE"}
        self.assertEqual(via_repo[3]["ms"], 12500)
        self.assertEqual(via_repo[3]["name"], "START")
        self.assertEqual(via_repo[3]["rgb"], "00CC00")
        loops = [c for c in read_serato.markers2(data) if c["type"] == "LOOP"]
        self.assertEqual(loops[0]["end_ms"], 2086)

    def test_decoded_color_entry_matches_the_published_prefix(self):
        import base64
        data = build_markers2([], [])
        raw = base64.b64decode(data[2:].split(b"\x00", 1)[0])
        self.assertTrue(raw.startswith(bytes.fromhex("0101434f4c4f52000000000400ffffff")))

    def test_long_names_wrap_the_base64(self):
        cues = [Cue(i, i * 1000, (1, 2, 3), "A" * 40) for i in range(8)]
        data = build_markers2(cues, [])
        body = data[2:].split(b"\x00", 1)[0]
        self.assertIn(b"\n", body)
        self.assertEqual(len(parse_markers2(data)["cues"]), 8)

    def test_rejects_bad_cues(self):
        self.assertRaises(ValueError, build_markers2, [Cue(0, -1, (0, 0, 0), "")], [])
        self.assertRaises(ValueError, build_markers2, [Cue(0, 0, (0, 0, 0), ""), Cue(0, 10, (0, 0, 0), "")], [])
        self.assertRaises(ValueError, build_markers2, [Cue(8, 0, (0, 0, 0), "")], [])
        self.assertRaises(ValueError, build_markers2, [], [Loop(0, 10, 10, (0, 0, 0), "")])
        self.assertRaises(ValueError, build_markers2, [Cue(0, 0, (0, 0, 0), "bad\x00name")], [])
        self.assertRaises(ValueError, build_markers2, [Cue(1, 0, (0, 0, 0), "x" * 51)], [])

    def test_flip_counts_as_a_user_marker_and_color_alone_does_not(self):
        bare = build_markers2([], [])
        self.assertFalse(has_user_markers2(bare))
        import base64
        raw = b"\x01\x01" + b"FLIP\x00" + struct.pack(">I", 1) + b"\x00"
        wrapped = b"\x01\x01" + base64.b64encode(raw) + b"\x00"
        self.assertTrue(has_user_markers2(wrapped))


class MarkersTests(unittest.TestCase):
    def test_golden_first_cue_and_empty_loop(self):
        data = build_markers_([Cue(0, 0, (0xCC, 0, 0), "ignored")], [], track_color=(255, 255, 255))
        self.assertEqual(len(data), 318)
        self.assertEqual(data[:6], bytes.fromhex("02050000000e"))
        self.assertEqual(data[6:28], _SET_CUE0)
        self.assertEqual(data[6 + 5 * 22:6 + 6 * 22], _EMPTY_LOOP)
        self.assertEqual(data[-4:], bytes.fromhex("077f7f7f"))
        parsed = parse_markers_(data)
        self.assertEqual(parsed["cues"][0]["start_ms"], 0)
        self.assertEqual(parsed["cues"][0]["color_rgb"], (0xCC, 0, 0))
        self.assertIsNone(parsed["cues"][1]["start_ms"])
        self.assertIsNone(parsed["loops"][0]["start_ms"])
        self.assertEqual(parsed["color"], (255, 255, 255))
        self.assertTrue(has_user_markers_(data))
        self.assertFalse(has_user_markers_(build_markers_([], [])))

    def test_loop_slot_and_lock_round_trip(self):
        data = build_markers_([], [Loop(2, 1000, 5000, (0, 204, 0), "no-label", True)])
        loop = parse_markers_(data)["loops"][2]
        self.assertEqual((loop["start_ms"], loop["end_ms"], loop["locked"], loop["color_rgb"]), (1000, 5000, True, (0, 204, 0)))

    def test_refuses_cues_that_would_be_dropped(self):
        self.assertRaises(ValueError, build_markers_, [Cue(5, 0, (0, 0, 0), "")], [])
        self.assertRaises(ValueError, build_markers_, [], [Loop(9, 0, 10, (0, 0, 0), "")])
        self.assertRaises(ValueError, build_markers_, [Cue(0, 0x1000000, (0, 0, 0), "")], [])
        # The same position still fits in Markers2, which is 32-bit.
        self.assertEqual(parse_markers2(build_markers2([Cue(0, 0x01000000, (0, 0, 0), "")], []))["cues"][0]["position_ms"], 0x01000000)


class WriteGuardTests(unittest.TestCase):
    def test_existing_tags(self):
        filled = build_markers2([Cue(0, 0, (1, 2, 3), "A")], [])
        self.assertRaises(SeratoWriteRefused, check_existing_tags, [("Serato Markers2", filled)])
        empty_legacy = build_markers_([], [])
        self.assertRaises(SeratoWriteRefused, check_existing_tags, [("Serato Markers_", empty_legacy)])
        check_existing_tags([("Serato Markers_", empty_legacy)], also_markers_=True)
        check_existing_tags([("Serato Markers2", build_markers2([], []))])

    def test_writer_does_not_create_a_file(self):
        path = "/tmp/autocue-synthetic-not-a-track.mp3"
        self.assertFalse(os.path.exists(path))
        cue = SeratoCuePoint(0, "START", 1000, 0, (255, 255, 0), 0.9)
        with self.assertRaises(SeratoWriteRefused):
            SeratoTagAndCrateManager.write_markers2_cues_and_loops(path, [cue], [])
        self.assertFalse(os.path.exists(path))
        for blocked in ("/tmp/My.crate", "/tmp/database V2", "/tmp/_Serato_/copy.mp3", "/tmp/master.sqlite"):
            with self.assertRaises(SeratoWriteRefused):
                assert_write_allowed(blocked, True)
            self.assertFalse(os.path.exists(blocked))

    def test_partial_markers_legacy_is_rejected_before_any_file_open(self):
        path = "/tmp/autocue-synthetic-not-a-track-either.mp3"
        cues = [SeratoCuePoint(i, "X", 1000, 0, (0, 0, 0), 0.5) for i in range(6)]
        with self.assertRaises(ValueError):
            SeratoTagAndCrateManager.write_markers2_cues_and_loops(path, cues, [], allow_file_write=True, also_markers_=True)
        self.assertFalse(os.path.exists(path))


if __name__ == "__main__":
    unittest.main()
