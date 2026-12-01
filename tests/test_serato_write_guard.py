"""Write guard, backup, and Markers2 colour/BPMLOCK tests. Synthetic temp files only."""
import glob
import os
import shutil
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "engine"))
sys.path.insert(0, str(ROOT / "docs" / "google-handover"))

from serato_io import SeratoTagAndCrateManager
from serato_tags import (
    Cue, SeratoWriteRefused, assert_write_allowed, build_markers2, has_user_markers2,
    make_verified_backup, parse_markers2,
)
from models_and_rules import SeratoCuePoint

try:
    import mutagen.id3
    from mutagen.mp3 import MP3
except ImportError:
    MP3 = None

_FRAME = b"\xff\xfb\x90\x00" + b"\x00" * 413


def _write_mp3(path, geobs=()):
    with open(path, "wb") as f:
        f.write(_FRAME * 8)
    if geobs:
        audio = MP3(path)
        audio.add_tags()
        for desc, data in geobs:
            audio.tags.add(mutagen.id3.GEOB(encoding=0, mime="application/octet-stream", desc=desc, data=data))
        audio.save()


def _markers2_of(path):
    return parse_markers2(bytes(MP3(path).tags.getall("GEOB:Serato Markers2")[0].data))


class TmpCase(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp(prefix="autocue-synth-")
        self.addCleanup(shutil.rmtree, self.dir, True)


class SymlinkGuard(TmpCase):
    def test_symlink_into_serato_folder_refused(self):
        lib = os.path.join(self.dir, "_Serato_")
        os.mkdir(lib)
        real = os.path.join(lib, "t.mp3")
        Path(real).write_bytes(b"x")
        link = os.path.join(self.dir, "innocent.mp3")
        os.symlink(real, link)
        with self.assertRaises(SeratoWriteRefused):
            assert_write_allowed(link, True)
        with self.assertRaises(SeratoWriteRefused):
            SeratoTagAndCrateManager.write_markers2_cues_and_loops(link, [], [], allow_file_write=True)

    def test_symlink_to_library_file_refused(self):
        real = os.path.join(self.dir, "database V2")
        Path(real).write_bytes(b"x")
        link = os.path.join(self.dir, "a.mp3")
        os.symlink(real, link)
        with self.assertRaises(SeratoWriteRefused):
            assert_write_allowed(link, True)

    def test_default_still_refuses(self):
        p = os.path.join(self.dir, "a.mp3")
        Path(p).write_bytes(b"x")
        with self.assertRaises(SeratoWriteRefused):
            assert_write_allowed(p, False)


class Backup(TmpCase):
    def test_verified_backup_is_identical(self):
        p = os.path.join(self.dir, "a.mp3")
        Path(p).write_bytes(b"synthetic" * 1000)
        b = make_verified_backup(p)
        self.assertEqual(Path(b).read_bytes(), Path(p).read_bytes())

    def test_backup_failure_blocks_write(self):
        p = os.path.join(self.dir, "a.mp3")
        Path(p).write_bytes(b"x")
        import serato_tags
        orig = serato_tags.shutil.copy2
        serato_tags.shutil.copy2 = lambda *a, **k: (_ for _ in ()).throw(OSError("disk full"))
        try:
            with self.assertRaises(OSError):
                make_verified_backup(p)
        finally:
            serato_tags.shutil.copy2 = orig


class PureStateRules(unittest.TestCase):
    def test_color_or_lock_only_is_user_data(self):
        self.assertFalse(has_user_markers2(build_markers2([], [])))
        self.assertTrue(has_user_markers2(build_markers2([], [], track_color=(1, 2, 3))))
        self.assertTrue(has_user_markers2(build_markers2([], [], beatgrid_locked=True)))


@unittest.skipIf(MP3 is None, "mutagen not installed")
class RealWrite(TmpCase):
    cue = SeratoCuePoint(0, "START", 1000, 0, (255, 255, 0), 0.9)

    def test_write_backs_up_and_preserves_color_and_bpmlock(self):
        p = os.path.join(self.dir, "t.mp3")
        _write_mp3(p, [("Serato Markers2", build_markers2([], [], track_color=(10, 20, 30), beatgrid_locked=True))])
        before = Path(p).read_bytes()
        SeratoTagAndCrateManager.write_markers2_cues_and_loops(p, [self.cue], [], allow_file_write=True)
        m2 = _markers2_of(p)
        self.assertEqual(m2["color"], (10, 20, 30))
        self.assertTrue(m2["beatgrid_locked"])
        self.assertEqual(len(m2["cues"]), 1)
        backups = glob.glob(p + ".autocue-backup-*")
        self.assertEqual(len(backups), 1)
        self.assertEqual(Path(backups[0]).read_bytes(), before)
        self.assertEqual(glob.glob(p + ".autocue-tmp-*"), [])

    def test_write_through_safe_symlink_edits_target(self):
        real = os.path.join(self.dir, "t.mp3")
        _write_mp3(real)
        link = os.path.join(self.dir, "link.mp3")
        os.symlink(real, link)
        SeratoTagAndCrateManager.write_markers2_cues_and_loops(link, [self.cue], [], allow_file_write=True)
        self.assertTrue(os.path.islink(link))
        self.assertEqual(len(_markers2_of(real)["cues"]), 1)

    def test_existing_cues_still_refused_and_file_untouched(self):
        p = os.path.join(self.dir, "t.mp3")
        _write_mp3(p, [("Serato Markers2", build_markers2([Cue(0, 5, (1, 2, 3), "A")], []))])
        before = Path(p).read_bytes()
        with self.assertRaises(SeratoWriteRefused):
            SeratoTagAndCrateManager.write_markers2_cues_and_loops(p, [self.cue], [], allow_file_write=True)
        self.assertEqual(Path(p).read_bytes(), before)
        self.assertEqual(glob.glob(p + ".autocue-*"), [])


if __name__ == "__main__":
    unittest.main()
