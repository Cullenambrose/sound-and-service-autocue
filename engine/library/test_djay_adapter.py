"""Synthetic, temporary djay Pro exports and local audio placeholders only."""
import tempfile
import unittest
from pathlib import Path

from .adapters.djay import DjayAdapter
from .adapters.registry import get_adapter, list_adapters


class DjayTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.temp = Path(temp.name)
        self.root = self.temp / "Master Music"
        self.song = self.root / "Pop/Aria - Sunrise #1.mp3"
        self.song.parent.mkdir(parents=True)
        self.song.write_bytes(b"fixture")
        self.adapter = DjayAdapter(self.root)

    def read(self, ext, text):
        playlist = self.temp / ("Crate Hackers." + ext)
        original = text.encode("utf-8")
        playlist.write_bytes(original)
        report = self.adapter.read_playlist(playlist)
        self.assertEqual(playlist.read_bytes(), original)
        self.assertEqual(self.song.read_bytes(), b"fixture")
        return report

    def test_registry_and_read_only(self):
        self.assertIsInstance(get_adapter("djay"), DjayAdapter)
        self.assertTrue({"djay", "serato", "rekordbox"} <= set(list_adapters()))
        self.assertEqual(self.adapter.scan(), [self.song])
        self.assertEqual(self.adapter.read_track(self.song)[2]["artist"], "Aria")
        with self.assertRaises(PermissionError):
            self.adapter.plan_write(None, [])
        with self.assertRaises(PermissionError):
            self.adapter.apply_write(None)

    def test_csv(self):
        report = self.read("CSV", '\ufeffTITLE,aRTist,BPM,Key,Duration,File Location\r\n'
                           f'"Sun, Rise",Aria,120.5,8A,03:14,{self.song.as_uri()}\r\n'
                           'Sunrise 1,Ária,,,,\r\nUnknown,Other,,,,gone.wav')
        self.assertEqual((report.matched_count, report.missing_count), (2, 1))
        first, second = report.matched
        self.assertEqual((first.title, first.artist, first.bpm, first.key, first.duration_seconds),
                         ("Sun, Rise", "Aria", 120.5, "8A", 194))
        self.assertEqual(first.resolved_url, self.song.as_uri())
        self.assertEqual(second.strategy, "artistTitle")
        self.assertIsNone(report.missing[0].resolved_url)
        self.assertTrue(report.missing[0].missing_reason)
        self.assertEqual(self.read("csv", f"File;Title\n{self.song.name};Song").matched_count, 1)

    def test_m3u8_and_crate(self):
        report = self.read("m3u8", f"""#EXTM3U
#EXTINF:183,Aria - Sunrise, Live
{self.song}
{self.song.as_uri().replace('file:///', 'file://localhost/')}
Master Music/Pop/{self.song.name}
Pop/{self.song.name}
{self.song.name}
/Volumes/Crate Hackers/Master Music/{self.song.name}
Missing.mp3""")
        self.assertEqual([e.strategy for e in report.entries], ["exactPath"] * 4 + ["filename"] * 2 + [None])
        self.assertEqual(report.entries[0].duration_seconds, 183)
        self.assertEqual(report.entries[0].title, "Sunrise, Live")
        self.assertEqual({e.resolved_path for e in report.matched}, {self.song})
        playlist = self.root / "Local.m3u"
        playlist.write_text(f"{self.song.name}\n{self.song.name}")
        self.assertEqual(self.adapter.list_crates(), [str(playlist)])
        self.assertEqual(self.adapter.read_crate(playlist.name), [str(self.song)] * 2)

    def test_xml(self):
        collection = f"""<COLLECTION><TRACK TrackID="1" Name="Lost" Location="missing.wav"/>
        <TRACK TrackID="2" Name="A &amp; B" Tonality="4A" AverageBpm="115"
        Location="{self.song.as_uri()}"/></COLLECTION>"""
        plain = self.read("xml", f"<DJ_PLAYLISTS>{collection}</DJ_PLAYLISTS>")
        self.assertEqual([e.strategy for e in plain.entries], [None, "exactPath"])
        playlist = self.read("xml", f"""<DJ_PLAYLISTS>{collection}<PLAYLISTS><NODE Type="1">
        <TRACK Key="2"/><TRACK Key="1"/><TRACK Key="2"/><TRACK Key="999"/>
        </NODE></PLAYLISTS></DJ_PLAYLISTS>""")
        self.assertEqual([e.strategy for e in playlist.entries], ["exactPath", None, "exactPath", None])
        self.assertEqual(playlist.matched[0].title, "A & B")
        self.assertEqual(playlist.matched[0].key, "4A")

    def test_whole_set_does_not_repeat_group_memberships(self):
        report = self.read("xml", f"""<DJ_PLAYLISTS><PRODUCT Name="Booth Buddy"/>
        <COLLECTION><TRACK TrackID="1" Location="{self.song.as_uri()}"/></COLLECTION>
        <PLAYLISTS><NODE Name="00 Whole set"><TRACK Key="1"/></NODE>
        <NODE Name="Dance"><TRACK Key="1"/></NODE></PLAYLISTS></DJ_PLAYLISTS>""")
        self.assertEqual(report.matched_count, 1)

    def test_ambiguity_and_scope(self):
        (self.root / self.song.name).touch()
        outside = self.temp / "Other.mp3"
        outside.touch()
        (self.root / "link.mp3").symlink_to(outside)
        report = self.read("m3u", f"old/{self.song.name}\n{outside}\nlink.mp3")
        self.assertEqual(report.missing_count, 3)
        self.assertEqual(report.entries[0].missing_reason, "Multiple local matches")

    def test_invalid_input(self):
        for ext, text in [("xml", "<test/>"), ("csv", "bad\nwrong"), ("db", "unknown")]:
            with self.subTest(ext=ext), self.assertRaises(ValueError):
                self.read(ext, text)
