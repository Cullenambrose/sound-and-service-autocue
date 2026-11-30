"""Opt-in Serato tag writer for the handover engine.

Default behavior is to refuse. Building tag bytes does not open a file.
Passing allow_file_write=True still refuses Serato crates, database V2,
master.sqlite, anything inside a _Serato_ folder, and any file that already
has cue, loop, or flip entries. Tests use the byte builders and never set the flag.
"""
import sys
from pathlib import Path
from typing import List

_ENGINE = Path(__file__).resolve().parents[2] / "engine"
if str(_ENGINE) not in sys.path:
    sys.path.insert(0, str(_ENGINE))

from models_and_rules import SeratoCuePoint, SeratoSavedLoop
from serato_tags import (
    Cue, Loop, assert_write_allowed, build_markers2, build_markers_,
    check_existing_tags, cue_entry_bytes, loop_entry_bytes,
)

class SeratoTagAndCrateManager:
    @staticmethod
    def _build_cue_entry_bytes(cue: SeratoCuePoint) -> bytes:
        return cue_entry_bytes(Cue(cue.slot, cue.position_ms, cue.color_rgb, cue.name))

    @staticmethod
    def _build_loop_entry_bytes(loop: SeratoSavedLoop) -> bytes:
        return loop_entry_bytes(Loop(loop.slot, loop.start_ms, loop.end_ms, loop.color_rgb, loop.name, loop.locked))

    @classmethod
    def markers2_bytes(cls, cues: List[SeratoCuePoint], loops: List[SeratoSavedLoop], track_color=(255, 255, 255), beatgrid_locked=None) -> bytes:
        return build_markers2(
            [Cue(c.slot, c.position_ms, c.color_rgb, c.name) for c in cues],
            [Loop(l.slot, l.start_ms, l.end_ms, l.color_rgb, l.name, l.locked) for l in loops],
            track_color=track_color, beatgrid_locked=beatgrid_locked)

    @classmethod
    def markers__bytes(cls, cues: List[SeratoCuePoint], loops: List[SeratoSavedLoop], track_color=(255, 255, 255)) -> bytes:
        return build_markers_(
            [Cue(c.slot, c.position_ms, c.color_rgb, c.name) for c in cues],
            [Loop(l.slot, l.start_ms, l.end_ms, l.color_rgb, l.name, l.locked) for l in loops],
            track_color=track_color)

    @classmethod
    def write_markers2_cues_and_loops(cls, audio_path: str, cues: List[SeratoCuePoint], loops: List[SeratoSavedLoop], *, allow_file_write=False, also_markers_=False, track_color=(255, 255, 255)):
        assert_write_allowed(audio_path, allow_file_write)
        if also_markers_:
            cls.markers__bytes(cues, loops, track_color)  # reject a partial legacy tag before opening the file
        import mutagen.id3
        from mutagen.mp3 import MP3
        audio = MP3(audio_path)
        frames = []
        if audio.tags is not None:
            frames = [(fr.desc, bytes(fr.data)) for fr in audio.tags.getall("GEOB")]
        check_existing_tags(frames, also_markers_=also_markers_)
        if audio.tags is None:
            audio.add_tags()
        m2 = cls.markers2_bytes(cues, loops, track_color)
        audio.tags.delall("GEOB:Serato Markers2")
        audio.tags.add(mutagen.id3.GEOB(encoding=0, mime="application/octet-stream", desc="Serato Markers2", data=m2))
        if also_markers_:
            m1 = cls.markers__bytes(cues, loops, track_color)
            audio.tags.delall("GEOB:Serato Markers_")
            audio.tags.add(mutagen.id3.GEOB(encoding=0, mime="application/octet-stream", desc="Serato Markers_", data=m1))
        audio.save()
