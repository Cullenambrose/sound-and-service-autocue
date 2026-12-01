"""Serato Markers2 and Markers_ payloads.

Byte builders and parsers only. Nothing here opens, creates, or writes an audio
file, a Serato crate, or a Serato database. File writes live in
docs/google-handover/serato_io.py and refuse unless the caller opts in.

Formats follow Holzhaus serato-tags (Markers2 base64 body, Markers_ serato32),
which docs/RESEARCH-SPEC.md cites, and the fields engine/read_serato.py already
parses. Markers_ holds 5 cues and 9 loops and Serato prefers it over Markers2,
so this module will not encode a partial legacy tag that would hide later hot cues.
"""
import base64
import os
import shutil
import struct
import time
from pathlib import Path

MARKERS2_MIN_BYTES = 470
MARKERS2_B64_LINE = 72
MARKERS_CUES = 5
MARKERS_LOOPS = 9
MARKERS_ENTRY_LEN = 22
_MARKERS_EMPTY_COLOR = b"\x00\x00\x00\x00"
_MARKERS_UNSET = b"\x7f\x7f\x7f\x7f"
_MARKERS_UNKNOWN = b"\x00\x7f\x7f\x7f\x7f\x7f"
_LIBRARY_NAMES = {"database v2", "master.sqlite"}


class SeratoWriteRefused(RuntimeError):
    """A file write was blocked. Builders still return bytes; they never touch disk."""


class Cue:
    def __init__(self, index, position_ms, color_rgb, name=""):
        self.index = index
        self.position_ms = position_ms
        self.color_rgb = color_rgb
        self.name = name


class Loop:
    def __init__(self, index, start_ms, end_ms, color_rgb, name="", locked=False):
        self.index = index
        self.start_ms = start_ms
        self.end_ms = end_ms
        self.color_rgb = color_rgb
        self.name = name
        self.locked = locked


def _u8(n, what):
    if type(n) is not int or not 0 <= n <= 0xFF:
        raise ValueError(f"{what} must be an integer 0..255")
    return n


def _ms(n, what, limit):
    if type(n) is not int or not 0 <= n <= limit:
        raise ValueError(f"{what} must be an integer 0..{limit}")
    return n


def _rgb(color):
    if len(color) != 3:
        raise ValueError("color must be an RGB triple")
    return tuple(_u8(c, "color channel") for c in color)


def _name(text, limit, what):
    if not isinstance(text, str) or "\x00" in text:
        raise ValueError(f"{what} name must be a string without NUL")
    raw = text.encode("utf-8") + b"\x00"
    if len(raw) > limit:
        raise ValueError(f"{what} name is longer than the Serato field ({limit} bytes including NUL)")
    return raw


def _entry(kind, data):
    return kind.encode("ascii") + b"\x00" + struct.pack(">I", len(data)) + data


def _unique(items, limit, what):
    seen = set()
    out = []
    for item in items:
        idx = _u8(item.index, f"{what} index")
        if idx > limit:
            raise ValueError(f"{what} index {idx} is outside 0..{limit}")
        if idx in seen:
            raise ValueError(f"duplicate {what} index {idx}")
        seen.add(idx)
        out.append(item)
    return out


def encode_serato32(a, b, c):
    """Pack 3 plaintext bytes into Serato's 4-byte serato32 word."""
    a, b, c = _u8(a, "serato32"), _u8(b, "serato32"), _u8(c, "serato32")
    z = c & 0x7F
    y = ((c >> 7) | (b << 1)) & 0x7F
    x = ((b >> 6) | (a << 2)) & 0x7F
    w = a >> 5
    return bytes((w, x, y, z))


def decode_serato32(word):
    if len(word) != 4:
        raise ValueError("serato32 word must be 4 bytes")
    w, x, y, z = word
    c = (z & 0x7F) | ((y & 0x01) << 7)
    b = ((y & 0x7F) >> 1) | ((x & 0x03) << 6)
    a = ((x & 0x7F) >> 2) | ((w & 0x07) << 5)
    return a, b, c


def _encode_u24(n):
    n = _ms(n, "position", 0xFFFFFF)
    return encode_serato32((n >> 16) & 0xFF, (n >> 8) & 0xFF, n & 0xFF)


def _decode_u24(word):
    a, b, c = decode_serato32(word)
    return (a << 16) | (b << 8) | c


def _cue_payload(cue):
    r, g, b = _rgb(cue.color_rgb)
    pos = _ms(cue.position_ms, "cue position", 0xFFFFFFFF)
    return struct.pack(">BBIBBBB", 0x00, _u8(cue.index, "cue index"), pos, 0x00, r, g, b) + b"\x00\x00" + _name(cue.name, 0x33, "cue")


def _loop_payload(loop):
    r, g, b = _rgb(loop.color_rgb)
    start = _ms(loop.start_ms, "loop start", 0xFFFFFFFF)
    end = _ms(loop.end_ms, "loop end", 0xFFFFFFFF)
    if end <= start:
        raise ValueError("loop end must be after loop start")
    # 0x0a is the observed 0xFFFFFFFF field; 0x0e is ARGB (alpha 0x00); 0x12 is 0x00; 0x13 is locked.
    body = struct.pack(">BBIII", 0x00, _u8(loop.index, "loop index"), start, end, 0xFFFFFFFF)
    body += bytes((0x00, r, g, b, 0x00, 0x01 if loop.locked else 0x00))
    return body + _name(loop.name, 0x7FEC, "loop")


def _wrap_b64(text):
    return "\n".join(text[i:i + MARKERS2_B64_LINE] for i in range(0, len(text), MARKERS2_B64_LINE))


def cue_entry_bytes(cue):
    return _entry("CUE", _cue_payload(cue))


def loop_entry_bytes(loop):
    return _entry("LOOP", _loop_payload(loop))


def build_markers2(cues, loops, track_color=(255, 255, 255), beatgrid_locked=None):
    """GEOB data for Serato Markers2: 01 01, base64 body, newline every 72, null pad to 470."""
    cues = _unique(cues, 7, "cue")
    loops = _unique(loops, 0xFF, "loop")
    r, g, b = _rgb(track_color)
    parts = [_entry("COLOR", bytes((0x00, r, g, b)))]
    if beatgrid_locked is not None:
        if type(beatgrid_locked) is not bool:
            raise ValueError("beatgrid_locked must be True, False, or None")
        parts.append(_entry("BPMLOCK", b"\x01" if beatgrid_locked else b"\x00"))
    for cue in sorted(cues, key=lambda c: c.index):
        parts.append(_entry("CUE", _cue_payload(cue)))
    for loop in sorted(loops, key=lambda c: c.index):
        parts.append(_entry("LOOP", _loop_payload(loop)))
    raw = b"\x01\x01" + b"".join(parts)
    data = b"\x01\x01" + _wrap_b64(base64.b64encode(raw).decode("ascii")).encode("ascii") + b"\x00"
    if len(data) < MARKERS2_MIN_BYTES:
        data += b"\x00" * (MARKERS2_MIN_BYTES - len(data))
    return data


def parse_markers2(data):
    if len(data) < 2 or data[:2] != b"\x01\x01":
        raise ValueError("Markers2 is missing the 01 01 tag header")
    b64 = data[2:].replace(b"\n", b"").split(b"\x00", 1)[0]
    b64 += b"=" * (-len(b64) % 4)
    raw = base64.b64decode(b64, validate=False)
    if len(raw) < 2 or raw[:2] != b"\x01\x01":
        raise ValueError("Markers2 base64 body is missing the inner 01 01 header")
    raw = raw[2:]
    out = {"color": None, "beatgrid_locked": None, "cues": [], "loops": [], "other": []}
    off = 0
    while off < len(raw):
        end = raw.find(b"\x00", off)
        if end < 0:
            break
        kind = raw[off:end].decode("latin1")
        if not kind:
            break
        if end + 5 > len(raw):
            raise ValueError("truncated Markers2 entry length")
        ln = struct.unpack(">I", raw[end + 1:end + 5])[0]
        start = end + 5
        if start + ln > len(raw):
            raise ValueError(f"truncated Markers2 {kind} entry")
        blob = raw[start:start + ln]
        off = start + ln
        if kind == "COLOR" and len(blob) >= 4:
            out["color"] = (blob[1], blob[2], blob[3])
        elif kind == "BPMLOCK" and blob:
            out["beatgrid_locked"] = bool(blob[0])
        elif kind == "CUE":
            if len(blob) < 13:
                raise ValueError("truncated CUE entry")
            out["cues"].append({
                "index": blob[1],
                "position_ms": struct.unpack(">I", blob[2:6])[0],
                "color_rgb": (blob[7], blob[8], blob[9]),
                "name": blob[12:].split(b"\x00", 1)[0].decode("utf-8", "replace"),
            })
        elif kind == "LOOP":
            if len(blob) < 21:
                raise ValueError("truncated LOOP entry")
            out["loops"].append({
                "index": blob[1],
                "start_ms": struct.unpack(">I", blob[2:6])[0],
                "end_ms": struct.unpack(">I", blob[6:10])[0],
                "color_rgb": (blob[15], blob[16], blob[17]),
                "locked": bool(blob[19]),
                "name": blob[20:].split(b"\x00", 1)[0].decode("utf-8", "replace"),
            })
        else:
            out["other"].append({"type": kind, "data": blob})
    return out


def _markers_entry(start_ms, end_ms, color_rgb, kind, locked):
    if start_ms is None:
        head = bytes((0x7F,)) + _MARKERS_UNSET
    else:
        head = bytes((0x00,)) + _encode_u24(start_ms)
    if end_ms is None:
        mid = bytes((0x7F,)) + _MARKERS_UNSET
    else:
        mid = bytes((0x00,)) + _encode_u24(end_ms)
    color = _MARKERS_EMPTY_COLOR if color_rgb is None else encode_serato32(*_rgb(color_rgb))
    entry = head + mid + _MARKERS_UNKNOWN + color + bytes((kind, 0x01 if locked else 0x00))
    if len(entry) != MARKERS_ENTRY_LEN:
        raise ValueError("Markers_ entry must be 22 bytes")
    return entry


def build_markers_(cues, loops, track_color=(255, 255, 255)):
    """Raw Serato Markers_ tag. Fixed 5 cue slots then 9 loop slots, then the track color.

    Raises if a cue index is above 4 or a loop index is above 8. Serato prefers this
    tag over Markers2, so dropping those entries on the floor would hide hot cues.
    """
    cues = _unique(cues, MARKERS_CUES - 1, "cue")
    loops = _unique(loops, MARKERS_LOOPS - 1, "loop")
    for cue in cues:
        _ms(cue.position_ms, "Markers_ cue position", 0xFFFFFF)
    by_cue = {c.index: c for c in cues}
    by_loop = {c.index: c for c in loops}
    body = b""
    for i in range(MARKERS_CUES):
        cue = by_cue.get(i)
        if cue is None:
            body += _markers_entry(None, None, None, 1, False)
        else:
            body += _markers_entry(cue.position_ms, None, cue.color_rgb, 1, False)
    for i in range(MARKERS_LOOPS):
        loop = by_loop.get(i)
        if loop is None:
            body += _markers_entry(None, None, None, 3, False)
        else:
            if loop.end_ms <= loop.start_ms:
                raise ValueError("loop end must be after loop start")
            body += _markers_entry(loop.start_ms, loop.end_ms, loop.color_rgb, 3, loop.locked)
    footer = encode_serato32(*_rgb(track_color))
    return b"\x02\x05" + struct.pack(">I", MARKERS_CUES + MARKERS_LOOPS) + body + footer


def parse_markers_(data):
    need = 6 + (MARKERS_CUES + MARKERS_LOOPS) * MARKERS_ENTRY_LEN + 4
    if len(data) != need or data[:2] != b"\x02\x05":
        raise ValueError("Markers_ header is not 02 05 plus 14 fixed entries")
    count = struct.unpack(">I", data[2:6])[0]
    if count != MARKERS_CUES + MARKERS_LOOPS:
        raise ValueError("Markers_ entry count is not 14")
    cues, loops = [], []
    off = 6
    for n in range(count):
        ent = data[off:off + MARKERS_ENTRY_LEN]
        off += MARKERS_ENTRY_LEN
        start_set = ent[0] == 0x00
        end_set = ent[5] == 0x00
        kind = ent[20]
        item = {
            "index": n if n < MARKERS_CUES else n - MARKERS_CUES,
            "start_ms": _decode_u24(ent[1:5]) if start_set else None,
            "end_ms": _decode_u24(ent[6:10]) if end_set else None,
            "color_rgb": decode_serato32(ent[16:20]) if start_set else None,
            "locked": bool(ent[21]),
        }
        if kind == 1:
            cues.append(item)
        elif kind == 3:
            loops.append(item)
        else:
            raise ValueError(f"unknown Markers_ entry type {kind}")
    return {"cues": cues, "loops": loops, "color": decode_serato32(data[off:off + 4])}


def has_user_cues_markers2(data):
    parsed = parse_markers2(data)
    return bool(parsed["cues"] or parsed["loops"] or any(x["type"] == "FLIP" for x in parsed["other"]))


def has_user_markers2(data):
    """True for cues, loops, flips, a non-default track colour, or a set BPMLOCK."""
    parsed = parse_markers2(data)
    if parsed["color"] not in (None, (255, 255, 255)) or parsed["beatgrid_locked"]:
        return True
    return has_user_cues_markers2(data)


def preserved_markers2_state(data):
    """Track colour and BPMLOCK from an existing Markers2 tag, for a rewrite to carry over."""
    parsed = parse_markers2(data)
    return parsed["color"], parsed["beatgrid_locked"]


def has_user_markers_(data):
    parsed = parse_markers_(data)
    return any(c["start_ms"] is not None for c in parsed["cues"] + parsed["loops"])


def check_existing_tags(frames, also_markers_=False):
    """Refuse a write that would overwrite cues or leave a legacy tag hiding the new ones.

    `frames` is a list of (description, data) pairs from GEOB frames. No file access.
    """
    found = {}
    for desc, blob in frames:
        found[desc] = blob
    m2 = found.get("Serato Markers2")
    m1 = found.get("Serato Markers_")
    if m2 is not None and has_user_cues_markers2(m2):
        raise SeratoWriteRefused("Serato Markers2 already has cue, loop, or flip entries")
    if m1 is not None and has_user_markers_(m1):
        raise SeratoWriteRefused("Serato Markers_ already has cue or loop entries")
    if m1 is not None and not also_markers_:
        raise SeratoWriteRefused("Serato Markers_ is present and Serato prefers it over Markers2")


def assert_write_allowed(path, allow_file_write):
    """Reject library paths (symlinks resolved), then any write that was not opted into."""
    path = os.fspath(path)
    for candidate in (path, os.path.realpath(path)):
        name = os.path.basename(candidate).lower()
        parts = {p.lower() for p in Path(candidate).parts}
        if name.endswith(".crate") or name in _LIBRARY_NAMES or "_serato_" in parts:
            raise SeratoWriteRefused(f"refusing to touch a Serato library path: {path}")
    if not allow_file_write:
        raise SeratoWriteRefused("refusing to write Serato tags into an audio file")


def make_verified_backup(path):
    """Copy `path` beside itself and confirm the copy is byte-identical and readable."""
    real = os.path.realpath(os.fspath(path))
    backup = f"{real}.autocue-backup-{time.strftime('%Y%m%d-%H%M%S')}-{os.getpid()}"
    if os.path.exists(backup):
        raise SeratoWriteRefused(f"backup already exists: {backup}")
    shutil.copy2(real, backup)
    try:
        with open(real, "rb") as a, open(backup, "rb") as b:
            while True:
                ca, cb = a.read(1 << 20), b.read(1 << 20)
                if ca != cb:
                    raise SeratoWriteRefused("backup does not match the original")
                if not ca:
                    break
    except OSError as exc:
        raise SeratoWriteRefused(f"backup unreadable: {exc}") from exc
    return backup
