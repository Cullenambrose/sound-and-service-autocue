"""Read-only djay Pro interchange files. Never open the native database."""
from __future__ import annotations

import csv
import math
import os
import re
import unicodedata
import xml.etree.ElementTree as ET
from collections import defaultdict
from dataclasses import dataclass, replace
from pathlib import Path
from urllib.parse import unquote, urlsplit

from .base import DJSoftwareAdapter
from .registry import register

AUDIO = {".mp3", ".m4a", ".aac", ".mp4", ".wav", ".aif", ".aiff", ".flac", ".alac", ".ogg"}
PLAYLISTS = {".csv", ".xml", ".m3u", ".m3u8"}


@dataclass(frozen=True)
class Entry:
    path: str
    title: str = ""
    artist: str = ""
    bpm: float | None = None
    key: str = ""
    duration_seconds: float | None = None
    resolved_path: Path | None = None
    strategy: str | None = None
    missing_reason: str | None = None

    @property
    def resolved_url(self):
        return self.resolved_path.as_uri() if self.resolved_path else None


@dataclass(frozen=True)
class Report:
    entries: tuple[Entry, ...]

    @property
    def matched(self):
        return [e for e in self.entries if e.resolved_path]

    @property
    def missing(self):
        return [e for e in self.entries if not e.resolved_path]

    @property
    def matched_count(self):
        return len(self.matched)

    @property
    def missing_count(self):
        return len(self.missing)


def _number(text):
    try:
        value = float(text)
        if math.isfinite(value) and value >= 0:
            return value
    except (TypeError, ValueError):
        pass
    return None


def _duration(text):
    total = 0
    for part in text.split(":"):
        value = _number(part)
        if value is None:
            return None
        total = total * 60 + value
    return _number(total)


def _split(label):
    parts = label.replace("_", " ").strip().split(" - ")
    if len(parts) > 2 and re.fullmatch(r"(?:\d{1,3}\.?|[A-Za-z]\d)", parts[0]):
        parts.pop(0)
    return (parts[0], " - ".join(parts[1:])) if len(parts) > 1 else ("", parts[0])


def _normalize(value):
    return "".join(c for c in unicodedata.normalize("NFD", value.casefold()) if c.isalnum())


def _csv(stream):
    header = stream.readline()
    separator = "\t" if "\t" in header else ";" if ";" in header else ","
    stream.seek(0)
    rows = csv.reader(stream, delimiter=separator, strict=True)
    keys = [_normalize(k) for k in next(rows, [])]
    titles = ("title", "name", "tracktitle", "trackname")
    paths = ("location", "file", "filepath", "path", "filename", "filelocation", "url")
    if not set(keys).intersection(titles + paths):
        raise ValueError("Expected a title or file column")
    for row in rows:
        fields = dict(zip(keys, (v.strip() for v in row)))

        def get(*aliases):
            return next((fields[k] for k in aliases if fields.get(k)), "")

        if get(*paths) or get(*titles):
            yield Entry(get(*paths), get(*titles), get("artist", "artists"),
                        _number(get("bpm", "tempo")), get("key", "musicalkey"),
                        _duration(get("duration", "time", "length")))


def _m3u(stream):
    pending = Entry("")
    for raw in stream:
        line = raw.strip()
        if line.upper().startswith("#EXTINF:"):
            seconds, _, label = line[8:].partition(",")
            artist, title = _split(label)
            pending = Entry("", title, artist, duration_seconds=_duration(seconds))
        elif line and not line.startswith("#"):
            yield replace(pending, path=line)
            pending = Entry("")


def _xml(source):
    root = ET.parse(source).getroot()
    if root.tag != "DJ_PLAYLISTS":
        raise ValueError("Expected DJ_PLAYLISTS")
    collection, ids = [], {}
    for node in root.findall("COLLECTION/TRACK"):
        entry = Entry(node.get("Location", ""), node.get("Name", ""), node.get("Artist", ""),
                      _number(node.get("AverageBpm")), node.get("Tonality", ""),
                      _duration(node.get("TotalTime", "")))
        collection.append(entry)
        if "TrackID" in node.attrib:
            ids[node.get("TrackID")] = entry
    refs = root.findall("PLAYLISTS//TRACK")
    if root.find("PRODUCT[@Name='Booth Buddy']") is not None:
        refs = root.findall("PLAYLISTS//NODE[@Name='00 Whole set']/TRACK") or refs
    if not refs:
        yield from collection
    for node in refs:
        key = node.get("Key", "")
        yield ids.get(key, Entry(node.get("Location", key if key.startswith("file:") else "")))


@register
class DjayAdapter(DJSoftwareAdapter):
    name = "djay"

    def __init__(self, master_music=None):
        self.master_music = (Path(master_music) if master_music else Path.home() / "Music/Master Music").absolute()

    def _files(self, extensions):
        if not self.master_music.is_dir():
            raise NotADirectoryError(self.master_music)
        for directory, folders, files in os.walk(self.master_music):
            folders[:] = sorted(f for f in folders if not f.startswith(".") and f not in {"_Serato_", "PIONEER"})
            for name in sorted(files):
                path = Path(directory) / name
                if (not name.startswith(".") and path.suffix.lower() in extensions
                        and not path.is_symlink() and path.is_file() and os.access(path, os.R_OK)):
                    yield path

    def scan(self):
        return list(self._files(AUDIO))

    def read_playlist(self, source):
        source = Path(source).absolute()
        ext = source.suffix.lower()
        if ext not in PLAYLISTS:
            raise ValueError("Choose CSV, M3U, M3U8 or DJ_PLAYLISTS XML")
        if ext == ".xml":
            rows = list(_xml(source))
        else:
            with source.open(encoding="utf-8-sig", newline="") as stream:
                rows = list(_csv(stream) if ext == ".csv" else _m3u(stream))

        paths = set(self.scan())
        names, songs = defaultdict(list), defaultdict(list)
        for path in paths:
            names[_normalize_filename(path.name)].append(path)
            artist, title = _split(path.stem)
            songs[_normalize(artist), _normalize(title)].append(path)

        def verify(row):
            raw = row.path.replace("\\", "/")
            if raw.lower().startswith("file:"):
                raw = unquote(urlsplit(raw).path)
            elif "://" in raw:
                raw = ""
            path = Path(raw)
            artist, title = _split(path.stem)
            row = replace(row, artist=row.artist or artist, title=row.title or title)
            for base in (source.parent, self.master_music):
                candidate = Path(os.path.normpath(base / path))
                if candidate in paths:
                    return replace(row, resolved_path=candidate, strategy="exactPath")
            same_name = names[_normalize_filename(path.name)]
            if len(same_name) == 1:
                return replace(row, resolved_path=same_name[0], strategy="filename")
            title_key = _normalize(row.title)
            same_song = songs[_normalize(row.artist), title_key]
            if same_name:
                same_song = set(same_name).intersection(same_song)
            if title_key and len(same_song) == 1:
                return replace(row, resolved_path=next(iter(same_song)), strategy="artistTitle")
            reason = "Multiple local matches" if max(len(same_name), len(same_song)) > 1 else "Not found in Master Music"
            return replace(row, missing_reason=reason)

        return Report(tuple(map(verify, rows)))

    def list_crates(self):
        return [str(path) for path in self._files(PLAYLISTS)]

    def read_crate(self, name):
        return [str(e.resolved_path) for e in self.read_playlist(self.master_music / name).matched]

    def read_track(self, path):
        artist, title = _split(Path(path).stem)
        return [], None, {"artist": artist, "title": title}, {"source": self.name}

    def detect_running(self):
        raise NotImplementedError("djay Pro imports only use exported files")

    def plan_write(self, track, cues):
        raise PermissionError("djay Pro is read-only")

    def apply_write(self, plan):
        raise PermissionError("djay Pro is read-only")


def _normalize_filename(name):
    return unicodedata.normalize("NFC", name.casefold())
