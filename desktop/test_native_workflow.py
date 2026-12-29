"""Exercise the exact Foundation-only native ZIP verifier with independent ZIP fixtures.

The app currently has one Swift source file for both Xcode and standalone builds.
Extract its production models/verifier into a temporary CLI; do not duplicate the
verification logic or require an app session to test malformed archives.
"""
import csv
import base64
import hashlib
import io
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
import zipfile
import xml.etree.ElementTree as ET
from urllib.parse import unquote, urlsplit


@unittest.skipUnless(sys.platform == "darwin" and shutil.which("xcrun"), "Requires macOS Swift")
class NativePlaylistVerificationTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temporary = tempfile.TemporaryDirectory(prefix="booth-native-zip-")
        cls.addClassCleanup(cls.temporary.cleanup)
        cls.root = Path(cls.temporary.name)
        source = Path(__file__).with_name("StudioApp.swift").read_text()
        harmonizer = source[:source.index("#if !HARMONIZER_ONLY")]
        models = source[source.index("// Native models"):source.index("struct CrateSummary:")]
        verifier = source[source.index("enum NativePlaylistZIP {"):source.index("struct NativePlanApprovalView:")]
        harness = '''
let arguments = CommandLine.arguments
if arguments.count > 2 && arguments[1] == "--review-xml" {
    do {
        let review = try NativeDJXMLReview.read(Data(contentsOf: URL(fileURLWithPath: arguments[2])))
        FileHandle.standardOutput.write(try JSONEncoder().encode(review)); exit(0)
    } catch { print(error.localizedDescription); exit(1) }
}
if arguments.count > 2 && arguments[1] == "--xml-manifest" {
    do {
        let decoder = JSONDecoder(); decoder.keyDecodingStrategy = .convertFromSnakeCase
        let manifest = try decoder.decode(NativeExportManifest.self, from: Data(arguments[2].utf8))
        FileHandle.standardOutput.write(try NativeRekordboxXML.data(manifest)); exit(0)
    } catch { print(error.localizedDescription); exit(1) }
}
if arguments.count > 2 && arguments[1] == "--xml-filename" {
    print(NativeRekordboxXML.filename(for: arguments[2])); exit(0)
}
if arguments.count > 3 && arguments[1] == "--reconnect-request" {
    do {
        let decoder = JSONDecoder(); decoder.keyDecodingStrategy = .convertFromSnakeCase
        let request = try decoder.decode(NativeReassociationRequest.self, from: Data(arguments[2].utf8))
        if arguments.count > 4 {
            let receipt = try decoder.decode(NativeReassociationReceipt.self, from: Data(arguments[4].utf8))
            try receipt.validate(request, dataset: arguments[3])
        }
        FileHandle.standardOutput.write(try request.data(dataset: arguments[3])); exit(0)
    } catch { print(error.localizedDescription); exit(1) }
}
if arguments.count > 2 && arguments[1] == "--reconnect-result" {
    do {
        let decoder = JSONDecoder(); decoder.keyDecodingStrategy = .convertFromSnakeCase
        let job = try decoder.decode(ScanJob.self, from: Data(arguments[2].utf8))
        print(job.verifiedReassociation ? "verified publication" : "not verified"); exit(0)
    } catch { print(error.localizedDescription); exit(1) }
}
if arguments.count > 3 && arguments[1] == "--monitor-request" {
    do {
        let decoder = JSONDecoder(); decoder.keyDecodingStrategy = .convertFromSnakeCase
        let request = try decoder.decode(NativeMonitorRequest.self, from: Data(arguments[2].utf8))
        if arguments.count > 4 {
            let receipt = try decoder.decode(NativeMonitorReceipt.self, from: Data(arguments[4].utf8))
            try receipt.validate(request, dataset: arguments[3])
        }
        FileHandle.standardOutput.write(try request.data(dataset: arguments[3])); exit(0)
    } catch { print(error.localizedDescription); exit(1) }
}
if arguments.count > 2 && arguments[1] == "--monitor-state" {
    do {
        let decoder = JSONDecoder(); decoder.keyDecodingStrategy = .convertFromSnakeCase
        let monitor = try decoder.decode(NativeRootMonitor.self, from: Data(arguments[2].utf8))
        try monitor.validate(); print("valid monitor"); exit(0)
    } catch { print(error.localizedDescription); exit(1) }
}
if arguments.count > 3 && arguments[1] == "--inbox-request" {
    do {
        let decoder = JSONDecoder(); decoder.keyDecodingStrategy = .convertFromSnakeCase
        let request = try decoder.decode(NativeInboxReviewRequest.self, from: Data(arguments[2].utf8))
        if arguments.count > 4 {
            let receipt = try decoder.decode(NativeInboxReviewReceipt.self, from: Data(arguments[4].utf8))
            try receipt.validate(request, dataset: arguments[3])
        }
        FileHandle.standardOutput.write(try request.data(dataset: arguments[3])); exit(0)
    } catch { print(error.localizedDescription); exit(1) }
}
if arguments.count > 3 && arguments[1] == "--inbox-journal" {
    do {
        let journal = try JSONDecoder().decode(NativeWorkflowJournal.self, from: Data(arguments[2].utf8))
        try journal.validatePendingOperations(dataset: arguments[3])
        let restored = try JSONDecoder().decode(NativeWorkflowJournal.self, from: JSONEncoder().encode(journal))
        try restored.validatePendingOperations(dataset: arguments[3])
        if let pending = restored.pendingInboxReview { FileHandle.standardOutput.write(try pending.request.data(dataset: arguments[3])) }
        else if let pending = restored.pendingMonitor { FileHandle.standardOutput.write(try pending.request.data(dataset: arguments[3])) }
        else if let pending = restored.pendingReassociation { FileHandle.standardOutput.write(try pending.request.data(dataset: arguments[3])) }
        else { print("no pending inbox status") }; exit(0)
    } catch { print(error.localizedDescription); exit(1) }
}
if arguments.count > 3 && arguments[1] == "--scan-history" {
    do {
        let jobs = try JSONDecoder().decode([ScanJob].self, from: Data(arguments[2].utf8))
        let history = NativeScanHistory(jobs: jobs, expanded: arguments[3] == "expanded")
        FileHandle.standardOutput.write(try JSONSerialization.data(withJSONObject: ["active": history.active.map(\.id), "history": history.visibleHistory.map(\.id), "hidden": history.hiddenCount])); exit(0)
    } catch { print(error.localizedDescription); exit(1) }
}
if arguments.count > 5 && arguments[1] == "--index-view" {
    do {
        let decoder = JSONDecoder(); decoder.keyDecodingStrategy = .convertFromSnakeCase
        let inbox = try decoder.decode(NativeLibraryInbox.self, from: Data(arguments[2].utf8))
        let items = inbox.visibleItems(view: arguments[3], query: arguments[4], rootId: arguments[5])
        FileHandle.standardOutput.write(try JSONSerialization.data(withJSONObject: items.map { ["id": $0.id, "title": $0.title] })); exit(0)
    } catch { print(error.localizedDescription); exit(1) }
}
if arguments.count > 3 && arguments[1] == "--cancel-scan" {
    do {
        let receipt = try JSONDecoder().decode(NativeScanCancellation.self, from: Data(arguments[2].utf8))
        print(try receipt.status(for: arguments[3])); exit(0)
    } catch { print(error.localizedDescription); exit(1) }
}
if arguments.count > 2 && arguments[1] == "--audition" {
    do {
        let spec = try JSONSerialization.jsonObject(with: Data(arguments[2].utf8)) as! [String: Any]
        let hash = spec["hash"] as! String
        let size = try NativeAuditionVerification.size(status: spec["probeStatus"] as! Int, etag: spec["probeTag"] as? String, range: spec["probeRange"] as? String, expectedHash: hash)
        try NativeAuditionVerification.verify(Data(base64Encoded: spec["data"] as! String)!, size: size, status: spec["status"] as! Int, etag: spec["tag"] as? String, range: spec["range"] as? String, expectedHash: hash)
        print("verified audio"); exit(0)
    } catch { print(error.localizedDescription); exit(1) }
}
if arguments.count > 4 && arguments[1] == "--intake" {
    do {
        let input = try JSONDecoder().decode(String.self, from: Data(arguments[2].utf8))
        FileHandle.standardOutput.write(try JSONEncoder().encode(NativeRequestIntake.parse(input, format: arguments[3], category: arguments[4]))); exit(0)
    }
    catch { print(error.localizedDescription); exit(1) }
}
if arguments.count > 3 && arguments[1] == "--append-requests" {
    do {
        let rows = try JSONDecoder().decode([NativeRequestImportRow].self, from: Data(arguments[3].utf8))
        print(try NativeRequestIntake.append(rows, to: arguments[2])); exit(0)
    } catch { print(error.localizedDescription); exit(1) }
}
if arguments.count > 5 && arguments[1] == "--policy" {
    do { print(try NativePlannerDraft.update(arguments[2], fileID: arguments[3], action: arguments[4], position: Int(arguments[5])!)); exit(0) }
    catch { print(error.localizedDescription); exit(1) }
}
if arguments.count > 2 && arguments[1] == "--filename" {
    print(NativeSeratoCrate.filename(for: arguments[2])); exit(0)
}
if arguments.count > 2 && arguments[1] == "--destination" {
    let destination = URL(fileURLWithPath: arguments[2])
    print(NativeSeratoCrate.isSubcratesDestination(destination))
    print(NativeSeratoCrate.completionMessage(for: destination)); exit(0)
}
let bundle = try Data(contentsOf: URL(fileURLWithPath: arguments[1]))
do {
    let expected = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: arguments[3]))) as? [String: Any]
    let checked = try NativePlaylistZIP.verify(bundle, expectedManifest: expected, datasetId: arguments[2])
    if arguments.count > 4 && arguments[4] == "--rekordbox-xml" {
        FileHandle.standardOutput.write(try NativeRekordboxXML.data(checked))
    } else if arguments.count > 4 && arguments[4] == "--serato-crate" {
        FileHandle.standardOutput.write(try NativeSeratoCrate.data(checked))
    } else if arguments.count > 4 && arguments[4] == "--serato" {
        let playlist = try NativeSeratoPlaylist.data(checked)
        FileHandle.standardOutput.write(playlist)
    } else { print("verified") }
} catch { print(error.localizedDescription); exit(1) }
'''
        swift = cls.root / "main.swift"
        swift.write_text(harmonizer + "import CryptoKit\n" + models + verifier + harness)
        cls.binary = cls.root / "verify"
        built = subprocess.run(["xcrun", "swiftc", "-module-cache-path", str(cls.root / "modules"),
                                str(swift), "-o", str(cls.binary)], capture_output=True, text=True, timeout=120)
        if built.returncode:
            raise AssertionError("Production native verifier did not compile:\n" + built.stderr)

    def manifest(self, paths=None):
        paths = paths or ['/Invented/alpha.wav', '/Invented/é, "quoted".wav']
        return {"schema_version": 1, "dataset_id": "synthetic-dataset", "crate": {
            "id": "synthetic-crate", "name": "Generated test crate", "revision": 1},
            "ready": True, "requested": len(paths), "eligible": len(paths), "blocked": 0,
            "included": len(paths), "blockers": [], "entries": [
                {"position": index, "eligible": True, "reason": "", "path": path}
                for index, path in enumerate(paths, 1)]}

    def bundle(self, manifest, playlist=None, csv_paths=None, extra=False):
        paths = [entry["path"] for entry in manifest["entries"]]
        stream = io.StringIO(newline="")
        writer = csv.writer(stream)
        writer.writerow(["position", "path", "title"])
        for index, path in enumerate(paths if csv_paths is None else csv_paths, 1):
            writer.writerow([index, path, 'Generated "title", with\nnewline'])
        result = io.BytesIO()
        with zipfile.ZipFile(result, "w", compression=zipfile.ZIP_STORED) as archive:
            for name, value in {
                "manifest.json": json.dumps(manifest, ensure_ascii=False),
                "playlist.m3u8": playlist if playlist is not None else "#EXTM3U\n" + "".join(path + "\n" for path in paths),
                "playlist.csv": stream.getvalue(),
            }.items():
                archive.writestr(name, value.encode("utf-8"))
            if extra:
                archive.writestr("../not-an-output", "No extraction may occur")
        return result.getvalue()

    def verify(self, bundle, manifest, *, dataset="synthetic-dataset", accepted=False, serato=False):
        with tempfile.TemporaryDirectory(dir=self.root) as directory:
            root = Path(directory)
            (root / "input.zip").write_bytes(bundle)
            (root / "expected.json").write_text(json.dumps(manifest, ensure_ascii=False))
            result = subprocess.run([str(self.binary), str(root / "input.zip"), dataset,
                                     str(root / "expected.json")] + (["--serato"] if serato else []), capture_output=True, text=True, timeout=10)
            self.assertEqual(result.returncode == 0, accepted, result.stdout + result.stderr)
            if accepted and serato:
                self.assertEqual(result.stdout, "#EXTM3U\n" + "".join(entry["path"] + "\n" for entry in manifest["entries"]))
            self.assertEqual({path.name for path in root.iterdir()}, {"input.zip", "expected.json"})

    def review_xml(self, document, accepted=True):
        with tempfile.TemporaryDirectory(prefix="booth-xml-review-") as temporary:
            source = Path(temporary) / "selected.xml"
            data = document.encode("utf-8") if isinstance(document, str) else document
            source.write_bytes(data)
            result = subprocess.run([str(self.binary), "--review-xml", str(source)], capture_output=True, text=True, timeout=10)
            self.assertEqual(source.read_bytes(), data)
            self.assertEqual(result.returncode == 0, accepted, result.stdout + result.stderr)
            return json.loads(result.stdout) if accepted else None

    def review_document(self, tracks=None, tree=None):
        tracks = tracks if tracks is not None else '<TRACK TrackID="7" Name="Café &amp; 🎧" Artist="Declared artist" Location="file://localhost/no-media/Cafe%CC%81%20%23%25.wav"/>'
        tree = tree if tree is not None else '<NODE Type="1" Name="Set" KeyType="0" Entries="2"><TRACK Key="7"/><TRACK Key="7"/></NODE>'
        return f'<DJ_PLAYLISTS Version="1.0.0"><COLLECTION Entries="1">{tracks}</COLLECTION><PLAYLISTS><NODE Type="0" Name="ROOT" Count="1">{tree}</NODE></PLAYLISTS></DJ_PLAYLISTS>'

    def test_xml_review_keeps_declared_unicode_order_repetition_and_unverified_paths(self):
        result = self.review_xml(self.review_document())
        self.assertEqual(result["tracks"], 1)
        self.assertEqual(result["playlists"][0]["name"], "Set")
        entries = result["playlists"][0]["tracks"]
        self.assertEqual([e["id"] for e in entries], ["7", "7"])
        self.assertEqual(entries[0]["name"], "Café & 🎧")
        self.assertEqual(entries[0]["path"], "/no-media/Cafe\u0301 #%.wav")
        self.assertEqual(entries[0]["artist"], "Declared artist")

    def test_xml_review_preserves_nested_folder_provenance_and_empty_playlists(self):
        tree = '<NODE Type="0" Name="Wedding / A" Count="1"><NODE Type="1" Name="Empty" KeyType="0" Entries="0"/></NODE>'
        result = self.review_xml(self.review_document(tree=tree))
        self.assertEqual(result["playlists"][0]["folders"], ["Wedding / A"])
        self.assertEqual(result["playlists"][0]["tracks"], [])

    def test_xml_review_roundtrips_production_export_without_invented_tags(self):
        result = self.review_xml(ET.tostring(self.xml_export(self.manifest()), encoding="utf-8"))
        self.assertEqual(result["tracks"], 2)
        self.assertEqual(result["playlists"][0]["tracks"][0]["artist"], "")

    def test_xml_review_rejects_entities_encoding_and_oversize_files(self):
        document = self.review_document()
        self.review_xml('<!DOCTYPE DJ_PLAYLISTS [<!ENTITY x SYSTEM "file:///tmp/never-read">]>' + document, False)
        self.review_xml(document.encode("utf-16"), False)
        self.review_xml('<?xml version="1.0" encoding="ISO-8859-1"?>' + document, False)
        self.review_xml(b" " * (8 * 1024 * 1024 + 1), False)
        self.review_xml(document[:-12], False)

    def test_xml_review_rejects_ambiguous_or_missing_ids_and_counts(self):
        document = self.review_document()
        for invalid in [document.replace('Key="7"', 'Key="8"'), document.replace('Entries="2"', 'Entries="1"'),
                        document.replace('Count="1"', 'Count="0"'), document.replace('TrackID="7"', 'TrackID="bad"'),
                        document.replace('KeyType="0"', 'KeyType="1"'), document.replace('Version="1.0.0"', 'Version="2"')]:
            self.review_xml(invalid, False)
        self.review_xml(document.replace('</COLLECTION>', '<TRACK TrackID="07" Location="file://localhost/a"/></COLLECTION>').replace('Entries="1"', 'Entries="2"'), False)

    def test_xml_review_rejects_remote_relative_or_control_character_locations(self):
        document = self.review_document()
        for location in ['https://example.com/song', 'file://other-host/song', 'file:relative.wav',
                         'file://localhost/song?token=x', 'file://localhost/song#fragment', 'file://localhost/a%00b',
                         'file://user@localhost/song', 'file://localhost/', 'file://localhost/a%ZZ', 'file://localhost/a b']:
            self.review_xml(document.replace('file://localhost/no-media/Cafe%CC%81%20%23%25.wav', location), False)

    def test_xml_review_rejects_deep_trees_and_duplicate_sibling_names(self):
        leaf = '<NODE Type="1" Name="Set" KeyType="0" Entries="0"/>'
        self.review_xml(self.review_document(tree=leaf + leaf).replace('Count="1"', 'Count="2"'), False)
        tree = leaf
        for _ in range(17):
            tree = '<NODE Type="0" Name="Folder" Count="1">' + tree + '</NODE>'
        self.review_xml(self.review_document(tree=tree), False)

    def xml_export(self, manifest, accepted=True):
        result = subprocess.run([str(self.binary), "--xml-manifest", json.dumps(manifest, ensure_ascii=False)], capture_output=True, text=True)
        self.assertEqual(result.returncode == 0, accepted, result.stdout + result.stderr)
        return ET.fromstring(result.stdout) if accepted else result.stdout

    def test_rekordbox_xml_has_exact_unicode_escaped_names_and_file_uris(self):
        paths = ['/Invented/100% # ? & < > " \' café 🎧.wav', '/Volumes/Test Audio/ユニコード.wav']
        manifest = self.manifest(paths)
        manifest["crate"]["name"] = 'Exact & <mix> "quoted" \' 🎧\tTab\nLine'
        root = self.xml_export(manifest)
        self.assertEqual(root.tag, "DJ_PLAYLISTS")
        self.assertEqual(root.attrib["Version"], "1.0.0")
        tracks = root.findall("COLLECTION/TRACK")
        self.assertEqual(root.find("COLLECTION").attrib["Entries"], "2")
        self.assertEqual([unquote(urlsplit(t.attrib["Location"]).path) for t in tracks], paths)
        self.assertTrue(all(urlsplit(t.attrib["Location"]).scheme == "file" and urlsplit(t.attrib["Location"]).netloc == "localhost" for t in tracks))
        playlist = root.find("PLAYLISTS/NODE/NODE")
        self.assertEqual(playlist.attrib["Name"], manifest["crate"]["name"])
        self.assertEqual([t.attrib["Key"] for t in playlist], ["1", "2"])
        self.assertEqual(tracks[0].attrib["Name"], Path(paths[0]).stem)

    def test_rekordbox_xml_keeps_repeated_memberships_without_duplicate_collection_records(self):
        paths = ["/Invented/a.wav", "/Invented/b.wav", "/Invented/a.wav"]
        root = self.xml_export(self.manifest(paths))
        self.assertEqual(root.find("COLLECTION").attrib["Entries"], "2")
        playlist = root.find("PLAYLISTS/NODE/NODE")
        self.assertEqual(playlist.attrib["Entries"], "3")
        by_id = {t.attrib["TrackID"]: unquote(urlsplit(t.attrib["Location"]).path) for t in root.findall("COLLECTION/TRACK")}
        self.assertEqual([by_id[t.attrib["Key"]] for t in playlist], paths)

    def test_rekordbox_xml_preserves_distinct_utf8_path_spellings(self):
        paths = ["/Invented/café.wav", "/Invented/cafe\u0301.wav"]
        root = self.xml_export(self.manifest(paths))
        tracks = root.findall("COLLECTION/TRACK")
        self.assertEqual(len(tracks), 2)
        self.assertEqual([unquote(urlsplit(t.attrib["Location"]).path) for t in tracks], paths)
        self.assertEqual([t.attrib["Name"] for t in tracks], [Path(p).stem for p in paths])

    def test_rekordbox_xml_does_not_invent_cues_tempo_or_audio_metadata(self):
        root = self.xml_export(self.manifest())
        self.assertIsNone(root.find(".//TEMPO"))
        self.assertIsNone(root.find(".//POSITION_MARK"))
        self.assertEqual(root.find("PRODUCT").attrib["Name"], "BOOTH BUDDY")
        for track in root.findall("COLLECTION/TRACK"):
            self.assertEqual(set(track.attrib), {"TrackID", "Name", "Location"})

    def test_rekordbox_xml_refuses_partial_relative_misordered_or_unsupported_manifest(self):
        manifest = self.manifest()
        for field, wrong in [("ready", False), ("blocked", 1), ("included", 1), ("eligible", 1), ("schema_version", 2), ("dataset_id", "")]:
            self.xml_export({**manifest, field: wrong}, accepted=False)
        for field, wrong in [("id", ""), ("name", " "), ("revision", 0)]:
            self.xml_export({**manifest, "crate": {**manifest["crate"], field: wrong}}, accepted=False)
        for field, wrong in [("position", 2), ("path", "relative.wav"), ("path", "/bad\npath.wav"), ("path", None), ("eligible", False), ("reason", "blocked")]:
            bad = {**manifest, "entries": [{**manifest["entries"][0], field: wrong}, manifest["entries"][1]]}
            self.xml_export(bad, accepted=False)

    def test_rekordbox_xml_rejects_invalid_xml_characters_instead_of_dropping_them(self):
        for bad in ["Bad\x00Name", "Bad\x08Name", "Bad\ufffeName", "Bad\uffffName"]:
            manifest = self.manifest(); manifest["crate"]["name"] = bad
            self.xml_export(manifest, accepted=False)

    def test_rekordbox_xml_respects_existing_thousand_entry_boundary(self):
        self.xml_export(self.manifest(["/Invented/a.wav"] * 1000))
        self.xml_export(self.manifest(["/Invented/a.wav"] * 1001), accepted=False)

    def test_rekordbox_xml_filename_is_bounded_unicode_and_single_component(self):
        for name in ["../unsafe/:name", "🎧" * 200, "", "....", "Café & Mix"]:
            result = subprocess.run([str(self.binary), "--xml-filename", name], capture_output=True, text=True, check=True)
            filename = result.stdout.strip()
            self.assertTrue(filename.endswith(".xml"))
            self.assertEqual(Path(filename).name, filename)
            self.assertNotIn(":", filename)
            self.assertLessEqual(len(filename.encode()), 255)

    def test_xml_handoff_uses_real_backend_source_proof_and_refuses_changed_audio(self):
        backend_python = Path(os.environ.get("AUTOCUE_BUILD_PYTHON", str(Path.home() / "autocue-mac-build/build-env/bin/python")))
        if not backend_python.is_file():
            self.skipTest("Requires the prepared backend Python environment")
        script = r"""
import base64, hashlib, json, sqlite3, subprocess, sys, xml.etree.ElementTree as ET
from contextlib import contextmanager
from pathlib import Path
from urllib.parse import unquote, urlsplit
repo, binary = Path(sys.argv[1]), sys.argv[2]
sys.path[:0] = [str(repo), str(repo / "engine")]
from web.test_studio import StudioTests
from web import catalog, playlist_export
fixture = StudioTests()
fixture.setUp()
try:
    with fixture.db:
        fixture.db.execute("CREATE TABLE IF NOT EXISTS settings(key TEXT PRIMARY KEY,value TEXT)")
        fixture.db.execute("INSERT OR REPLACE INTO settings VALUES('dataset_id',?)", (fixture.dataset,))
    proposal = fixture.preview(file_ids=[fixture.ids["Two"], fixture.ids["One"]])
    receipt = fixture.approve(proposal)
    @contextmanager
    def connect():
        db = sqlite3.connect(fixture.root / "catalog.sqlite3"); db.row_factory = sqlite3.Row
        try:
            with db: yield db
        finally: db.close()
    body = {"dataset_id": fixture.dataset, "crate_id": receipt["crate_id"], "base_revision": 1}
    original = {str(p): hashlib.sha256(p.read_bytes()).hexdigest() for p in fixture.music.iterdir()}
    preview = playlist_export.prepare(connect, fixture.root / "exports", body)
    assert preview["manifest"]["ready"]
    downloaded = playlist_export.prepare(connect, fixture.root / "exports", {**body, "preview_id": preview["preview_id"]}, download=True)
    archive = fixture.root / "proof.zip"; archive.write_bytes(base64.b64decode(downloaded["bundle_base64"]))
    expected = fixture.root / "expected.json"; expected.write_text(json.dumps(preview["manifest"]))
    result = subprocess.run([binary, str(archive), fixture.dataset, str(expected), "--rekordbox-xml"], capture_output=True, check=True)
    root = ET.fromstring(result.stdout)
    tracks = {t.attrib["TrackID"]: unquote(urlsplit(t.attrib["Location"]).path) for t in root.findall("COLLECTION/TRACK")}
    paths = [tracks[t.attrib["Key"]] for t in root.findall("PLAYLISTS/NODE/NODE/TRACK")]
    assert paths == [entry["path"] for entry in preview["manifest"]["entries"]]
    assert paths == [str((fixture.music / "Two.wav").resolve()), str((fixture.music / "One.wav").resolve())]
    assert original == {str(p): hashlib.sha256(p.read_bytes()).hexdigest() for p in fixture.music.iterdir()}
    with (fixture.music / "Two.wav").open("ab") as stream: stream.write(b"changed temporary fixture")
    try:
        playlist_export.prepare(connect, fixture.root / "exports", {**body, "preview_id": preview["preview_id"]}, download=True)
    except catalog.Conflict:
        print(json.dumps({"included": len(paths), "source_bytes_preserved": True, "changed_source_blocked": True}))
    else: raise AssertionError("Changed audio must block a new source-verified export")
finally:
    fixture.tearDown()
"""
        result = subprocess.run([str(backend_python), "-c", script, str(Path(__file__).resolve().parents[1]), str(self.binary)], capture_output=True, text=True, timeout=60, env={**os.environ, "PYTHONDONTWRITEBYTECODE": "1"})
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(json.loads(result.stdout), {"included": 2, "source_bytes_preserved": True, "changed_source_blocked": True})

    def test_rekordbox_xml_conversion_requires_the_same_zip_manifest_proof(self):
        manifest = self.manifest()
        with tempfile.TemporaryDirectory(dir=self.root) as directory:
            root = Path(directory)
            archive = root / "input.zip"; expected = root / "expected.json"
            archive.write_bytes(self.bundle(manifest)); expected.write_text(json.dumps(manifest))
            result = subprocess.run([str(self.binary), str(archive), "synthetic-dataset", str(expected), "--rekordbox-xml"], capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stdout)
            self.assertEqual(ET.fromstring(result.stdout).tag, "DJ_PLAYLISTS")
            archive.write_bytes(self.bundle(manifest, playlist="#EXTM3U\n/Invented/different.wav\n"))
            bad = subprocess.run([str(self.binary), str(archive), "synthetic-dataset", str(expected), "--rekordbox-xml"], capture_output=True, text=True)
            self.assertNotEqual(bad.returncode, 0)

    def test_valid_unicode_quotes_and_multiline_csv(self):
        manifest = self.manifest()
        self.verify(self.bundle(manifest), manifest, accepted=True)

    def test_repeated_memberships_preserve_exact_order(self):
        manifest = self.manifest(["/Invented/a.wav", "/Invented/b.wav", "/Invented/a.wav"])
        self.verify(self.bundle(manifest), manifest, accepted=True)

    def test_wrong_dataset_rejected(self):
        manifest = self.manifest()
        self.verify(self.bundle(manifest), manifest, dataset="other-dataset")

    def test_changed_preview_manifest_rejected(self):
        manifest = self.manifest()
        expected = json.loads(json.dumps(manifest))
        expected["crate"]["revision"] = 2
        self.verify(self.bundle(manifest), expected)

    def test_reversed_playlist_rejected_even_with_valid_zip_crc(self):
        manifest = self.manifest()
        paths = [entry["path"] for entry in manifest["entries"]]
        self.verify(self.bundle(manifest, playlist="#EXTM3U\n" + "".join(path + "\n" for path in reversed(paths))), manifest)

    def test_reversed_csv_rejected_even_with_valid_zip_crc(self):
        manifest = self.manifest()
        self.verify(self.bundle(manifest, csv_paths=[entry["path"] for entry in reversed(manifest["entries"])]), manifest)

    def test_incomplete_export_rejected(self):
        manifest = self.manifest()
        manifest.update(ready=False, blocked=1, included=0)
        self.verify(self.bundle(manifest), manifest)

    def test_corrupt_payload_rejected(self):
        manifest = self.manifest()
        bundle = bytearray(self.bundle(manifest))
        bundle[60] ^= 1
        self.verify(bytes(bundle), manifest)

    def test_extra_member_and_truncation_rejected(self):
        manifest = self.manifest()
        self.verify(self.bundle(manifest, extra=True), manifest)
        self.verify(self.bundle(manifest)[:-3], manifest)

    def test_central_directory_identity_rejected(self):
        manifest = self.manifest()
        bundle = bytearray(self.bundle(manifest))
        start = bundle.index(b"PK\x01\x02")
        bundle[start + 42] ^= 1  # Wrong local-header offset.
        self.verify(bytes(bundle), manifest)

    def test_serato_playlist_preserves_unicode_and_repeated_memberships(self):
        manifest = self.manifest(["/Invented/Café first.mp3", "/Invented/second.m4a", "/Invented/Café first.mp3"])
        self.verify(self.bundle(manifest), manifest, accepted=True, serato=True)

    def test_serato_playlist_rejects_relative_paths(self):
        manifest = self.manifest(["relative/song.mp3"])
        self.verify(self.bundle(manifest), manifest, serato=True)

    def test_serato_playlist_rejects_multiline_path(self):
        manifest = self.manifest(["/Invented/song\nsecond.mp3"])
        self.verify(self.bundle(manifest), manifest, serato=True)

    def test_serato_playlist_rejects_wrong_positions(self):
        manifest = self.manifest()
        manifest["entries"][0]["position"] = 2
        self.verify(self.bundle(manifest), manifest, serato=True)

    def test_serato_crate_decodes_with_independent_backend_parser(self):
        from verify_serato_acceptance import parse_snapshot_bytes
        manifest = self.manifest(["/Invented/Café first.mp3", "/Invented/second.m4a", "/Invented/Café first.mp3"])
        with tempfile.TemporaryDirectory(dir=self.root) as directory:
            root = Path(directory)
            (root / "input.zip").write_bytes(self.bundle(manifest))
            (root / "manifest.json").write_text(json.dumps(manifest, ensure_ascii=False))
            result = subprocess.run([str(self.binary), str(root / "input.zip"), "synthetic-dataset", str(root / "manifest.json"), "--serato-crate"], capture_output=True, timeout=10)
            self.assertEqual(result.returncode, 0, result.stderr)
            decoded = parse_snapshot_bytes(result.stdout, kind="crate")
            self.assertEqual([track["path"] for track in decoded["tracks"]], [entry["path"] for entry in manifest["entries"]])

    def test_serato_filename_preserves_unicode_and_cannot_escape_destination(self):
        for name, expected in [("Café – dinner", "Café – dinner.crate"),
                               ("../Main:/Room\nSet", "Main Room Set.crate"),
                               ("...\n", "BOOTH BUDDY Set.crate"),
                               ("a" * 200, "a" * 100 + ".crate")]:
            result = subprocess.run([str(self.binary), "--filename", name], capture_output=True, text=True, check=True)
            self.assertEqual(result.stdout.strip(), expected)

    def test_large_external_volume_playlist_keeps_order_and_duplicates(self):
        manifest = self.manifest([f"/Volumes/Synthetic DJ Drive/Café/{index % 9999}.m4a" for index in range(10000)])
        self.verify(self.bundle(manifest), manifest, accepted=True, serato=True)

    def test_unicode_filename_fits_filesystem_without_splitting_characters(self):
        for name in ["🎧" * 100, "家" * 100, "👨‍👩‍👧‍👦" * 100, "a" + "\u0301" * 300]:
            result = subprocess.run([str(self.binary), "--filename", name], capture_output=True, text=True, check=True)
            filename = result.stdout.strip()
            self.assertLessEqual(len(filename.encode("utf-8")), 246)
            self.assertTrue(filename.endswith(".crate"))
            with tempfile.TemporaryDirectory(dir=self.root) as directory:
                target = Path(directory) / filename
                target.write_bytes(b"synthetic filename probe")
                self.assertEqual(target.read_bytes(), b"synthetic filename probe")

    def test_subcrates_detection_and_instructions_agree_for_case_variants(self):
        for folder in ["Subcrates", "subcrates", "SUBCRATES"]:
            result = subprocess.check_output([str(self.binary), "--destination", f"/Volumes/Test/_Serato_/{folder}/Dinner.crate"], text=True)
            self.assertTrue(result.startswith("true\n"))
            self.assertIn("Open Serato and select Dinner", result)
        portable = subprocess.check_output([str(self.binary), "--destination", "/tmp/Other/Dinner.crate"], text=True)
        self.assertTrue(portable.startswith("false\n"))
        self.assertIn("quit Serato, move this new file", portable)

    def edit_policy(self, policy, file_id, action, position=1, accepted=True):
        result = subprocess.run([str(self.binary), "--policy", json.dumps(policy), file_id, action, str(position)], capture_output=True, text=True)
        self.assertEqual(result.returncode == 0, accepted, result.stdout)
        return json.loads(result.stdout) if accepted else result.stdout

    def test_visual_constraints_preserve_advanced_fields_and_pin_uses_zero_based_contract(self):
        policy = {"target_minutes": 30, "tolerance_minutes": 3, "max_tracks": 20, "energy_target": .6,
                  "phases": [{"phase": "dinner", "target_minutes": 30, "custom_evidence": "keep"}]}
        required = self.edit_policy(policy, "exact-a", "require")
        pinned = self.edit_policy(required, "exact-a", "pin", 3)
        self.assertEqual(pinned["pinned"], [{"file_id": "exact-a", "position": 2}])
        self.assertEqual(pinned["energy_target"], .6)
        self.assertEqual(pinned["phases"], policy["phases"])
        self.assertEqual(pinned["must_include"], ["exact-a"])

    def test_visual_constraints_refuse_conflicting_actions(self):
        required = self.edit_policy({"max_tracks": 20}, "a", "require")
        self.edit_policy(required, "a", "exclude", accepted=False)
        excluded = self.edit_policy({}, "a", "exclude")
        self.edit_policy(excluded, "a", "require", accepted=False)
        self.edit_policy(excluded, "a", "pin", accepted=False)
        self.edit_policy({"phases": [{"must_include": ["a"]}]}, "a", "exclude", accepted=False)

    def test_visual_pins_refuse_occupied_and_out_of_range_positions(self):
        policy = self.edit_policy({"max_tracks": 2}, "a", "pin", 2)
        self.edit_policy(policy, "b", "pin", 2, accepted=False)
        self.edit_policy(policy, "a", "pin", 3, accepted=False)
        moved = self.edit_policy(policy, "a", "pin", 1)
        self.assertEqual(moved["pinned"], [{"file_id": "a", "position": 0}])

    def test_clear_only_removes_selected_global_constraints(self):
        policy = {"must_include": ["a", "b"], "exclude": ["c"], "pinned": [{"file_id": "a", "position": 0}], "phases": [{"must_include": ["b"]}]}
        cleared = self.edit_policy(policy, "a", "clear")
        self.assertEqual(cleared, {**policy, "must_include": ["b"], "pinned": []})

    def test_visual_constraints_refuse_malformed_existing_arrays(self):
        self.edit_policy({"must_include": "not a list"}, "a", "require", accepted=False)
        self.edit_policy({"pinned": "not a list"}, "a", "pin", accepted=False)

    def intake(self, text, format="csv", category="must_play", accepted=True):
        result = subprocess.run([str(self.binary), "--intake", json.dumps(text), format, category], capture_output=True, text=True)
        self.assertEqual(result.returncode == 0, accepted, result.stdout)
        return json.loads(result.stdout) if accepted else result.stdout

    def append_requests(self, event, rows, accepted=True):
        result = subprocess.run([str(self.binary), "--append-requests", json.dumps(event), json.dumps(rows)], capture_output=True, text=True)
        self.assertEqual(result.returncode == 0, accepted, result.stdout)
        return json.loads(result.stdout) if accepted else result.stdout

    def test_intake_csv_matches_independent_parser_with_unicode_quotes_and_multiline_fields(self):
        text = 'title,artist,version,category\r\n"Café, first","The ""Quoted"" Artist","Live\r\nedit",must_play\r\nSecond,Other,,do_not_play\r\n'
        rows = self.intake(text)
        reference = list(csv.DictReader(io.StringIO(text.replace("\r\n", "\n"))))
        self.assertEqual([{key: row[key] for key in reference[0]} for row in rows], reference)

    def test_intake_title_lines_do_not_guess_artist_or_drop_repeats(self):
        rows = self.intake("Artist - Title\n\nArtist - Title\n", "lines", "play_if_possible")
        self.assertEqual([row["title"] for row in rows], ["Artist - Title"] * 2)
        self.assertTrue(all(row["artist"] == "" and row["category"] == "play_if_possible" for row in rows))

    def test_intake_tsv_and_utf8_bom(self):
        rows = self.intake('\ufefftitle\tartist\nUnicode 🎧\tSynthetic\n', "tsv")
        self.assertEqual(rows[0]["title"], "Unicode 🎧")
        self.assertEqual(rows[0]["artist"], "Synthetic")

    def test_intake_rejects_unknown_duplicate_and_missing_title_headers(self):
        for text in ["title,notes\na,private", "title,title\na,b", "artist\na"]:
            self.intake(text, accepted=False)

    def test_intake_rejects_malformed_quoting_and_row_width(self):
        for text in ['title\n"open', 'title\n"closed"suffix', 'title\nstray"quote', 'title,artist\na,b,c']:
            self.intake(text, accepted=False)

    def test_intake_rejects_unknown_category_and_blank_title(self):
        for text in ["title,category\na,mustplay", "title,artist\n,artist"]:
            self.intake(text, accepted=False)

    def test_intake_bounds_and_control_characters(self):
        self.intake("a" * 65537, "lines", accepted=False)
        self.intake("\n".join(["a"] * 201), "lines", accepted=False)
        self.intake("a" * 1025, "lines", accepted=False)
        self.intake("bad\x00title", "lines", accepted=False)
        self.intake("\n\n", "lines", accepted=False)

    def test_intake_append_preserves_existing_event_metadata_categories_and_repeats(self):
        event = {"event_name": "Synthetic event", "custom": {"keep": True}, "music_lists": {
            "must_play": [{"title": "Existing", "artist": "Original", "metadata": {"keep": True}}],
            "special_moments": [{"moment": "first_dance", "title": "Keep"}], "client_playlists": [{"title": "Keep list"}]}}
        rows = self.intake("title,artist,version,category\nNew,Artist,Radio,must_play\nNew,Artist,Radio,must_play\nNo,Artist,,do_not_play")
        result = self.append_requests(event, rows)
        self.assertEqual(result["custom"], event["custom"])
        self.assertEqual(result["music_lists"]["special_moments"], event["music_lists"]["special_moments"])
        self.assertEqual(result["music_lists"]["client_playlists"], event["music_lists"]["client_playlists"])
        self.assertEqual(result["music_lists"]["must_play"][0], event["music_lists"]["must_play"][0])
        self.assertEqual(result["music_lists"]["must_play"][1:], [{"title": "New", "artist": "Artist", "version": "Radio"}] * 2)
        self.assertEqual(result["music_lists"]["do_not_play"], [{"title": "No", "artist": "Artist"}])

    def test_intake_append_refuses_malformed_existing_lists_and_edited_rows(self):
        rows = self.intake("Valid", "lines")
        self.append_requests({"music_lists": {"do_not_play": "invalid"}}, rows, accepted=False)
        self.append_requests({"music_lists": []}, rows, accepted=False)
        rows[0]["title"] = ""
        self.append_requests({}, rows, accepted=False)

    def audition_spec(self, **changes):
        data = b"Synthetic verified audition bytes"
        digest = hashlib.sha256(data).hexdigest()
        return {"hash": digest, "probeStatus": 206, "probeTag": f'"{digest}"', "probeRange": f"bytes 0-0/{len(data)}",
                "data": base64.b64encode(data).decode(), "status": 206, "tag": f'"{digest}"', "range": f"bytes 0-{len(data)-1}/{len(data)}", **changes}

    def check_audition(self, spec, accepted=False):
        result = subprocess.run([str(self.binary), "--audition", json.dumps(spec)], capture_output=True, text=True)
        self.assertEqual(result.returncode == 0, accepted, result.stdout)

    def test_audition_accepts_exact_hash_bound_complete_range(self):
        self.check_audition(self.audition_spec(), accepted=True)

    def test_audition_refuses_changed_or_partial_bytes(self):
        self.check_audition(self.audition_spec(data=base64.b64encode(b"different").decode()))
        self.check_audition(self.audition_spec(range="bytes 1-32/33"))
        self.check_audition(self.audition_spec(status=200))

    def test_audition_refuses_stale_hash_and_unbounded_sizes(self):
        self.check_audition(self.audition_spec(probeTag='"' + "0" * 64 + '"'))
        self.check_audition(self.audition_spec(probeRange="bytes 0-0/67108865"))
        self.check_audition(self.audition_spec(probeRange="bytes 0-0/0"))
        self.check_audition(self.audition_spec(probeStatus=200))

    def index_fixture(self):
        items = []
        for id, root, metadata, missing, available, group in [
                ("tagged", "root-a", {"title": "_Intro", "artist": "Artist"}, ["bpm"], 1, 1),
                ("untagged", "root-a", {}, ["title", "artist"], 1, 1),
                ("other", "root-b", {"title": "Other", "artist": "Another"}, [], 0, 2)]:
            items.append({"file_id": id, "root_id": root, "relative_path": id + ".wav", "status": "new", "revision": 1,
                          "metadata": metadata, "missing_metadata": missing, "available": available, "error": "", "exact_hash_group_count": group})
        return {"items": items, "counts": {"new": 30}, "limit": 100, "monitors": []}

    def index_view(self, fixture, view="all", query="", root=""):
        result = subprocess.run([str(self.binary), "--index-view", json.dumps(fixture), view, query, root], capture_output=True, text=True, check=True)
        return json.loads(result.stdout)

    def test_index_view_exposes_missing_tags_without_inventing_titles(self):
        fixture = self.index_fixture()
        self.assertEqual(self.index_view(fixture, "search-tags"), [{"id": "untagged", "title": "untagged.wav"}])
        self.assertEqual(self.index_view(fixture, query="intro"), [{"id": "tagged", "title": "_Intro"}])
        self.assertEqual(len(self.index_view(fixture, "metadata")), 2)

    def test_index_filters_apply_only_to_loaded_scope_and_preserve_order(self):
        fixture = self.index_fixture()
        self.assertEqual([row["id"] for row in self.index_view(fixture)], ["tagged", "untagged", "other"])
        self.assertEqual([row["id"] for row in self.index_view(fixture, root="root-a")], ["tagged", "untagged"])
        self.assertEqual(self.index_view(fixture, root="absent"), [])
        self.assertEqual(self.index_view(fixture, "unsupported"), [])

    def test_index_unavailable_and_hash_groups_are_independent_metadata_filters(self):
        fixture = self.index_fixture()
        fixture["items"][2]["error"] = "Synthetic indexed decode error"
        for view in ["unavailable", "duplicates", "errors"]:
            self.assertEqual(self.index_view(fixture, view), [{"id": "other", "title": "Other"}])
        self.assertEqual(self.index_view(fixture, query="untagged.wav"), [{"id": "untagged", "title": "untagged.wav"}])

    def reconnect_request(self):
        return {"request_id": "retained-reconnect", "dataset_id": "dataset", "root_id": "exact-root", "base_revision": 1, "path": "/temporary/new-music"}

    def run_reconnect_request(self, request, receipt=None):
        args = [str(self.binary), "--reconnect-request", json.dumps(request), "dataset"]
        if receipt is not None:
            args.append(json.dumps(receipt))
        return subprocess.run(args, capture_output=True, text=True)

    def test_reconnection_admission_matches_exact_request_and_job_identity(self):
        request = self.reconnect_request()
        receipt = {**request, "ok": True, "job_id": "admitted-job"}
        result = self.run_reconnect_request(request, receipt)
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertEqual(json.loads(result.stdout), request)
        for field, wrong in [("ok", False), ("request_id", "other"), ("dataset_id", "other"), ("root_id", "other"), ("base_revision", 2), ("path", "/temporary/different"), ("job_id", "")]:
            self.assertNotEqual(self.run_reconnect_request(request, {**receipt, field: wrong}).returncode, 0)

    def test_reconnection_requires_absolute_path_and_valid_revision_identity(self):
        request = self.reconnect_request()
        for field, wrong in [("request_id", ""), ("dataset_id", "other"), ("root_id", ""), ("base_revision", -1), ("base_revision", True), ("base_revision", 9223372036854775807), ("path", "relative/music"), ("path", "~/Music"), ("path", "/temporary/a\0b")]:
            self.assertNotEqual(self.run_reconnect_request({**request, field: wrong}).returncode, 0)
        self.assertEqual(self.run_reconnect_request({**request, "path": "/temporary/ユニコード music", "base_revision": 0}).returncode, 0)

    def test_reconnection_journal_preserves_exact_pending_admission_on_restart(self):
        request = {"requestId": "retained-reconnect", "datasetId": "dataset", "rootId": "exact-root", "baseRevision": 1, "path": "/temporary/new-music"}
        journal = {"schemaVersion": 1, "datasetId": "dataset", "saved": [], "pendingReassociation": {"request": request, "originalPath": "/temporary/old-music", "rejected": False}}
        result = subprocess.run([str(self.binary), "--inbox-journal", json.dumps(journal), "dataset"], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertEqual(json.loads(result.stdout), self.reconnect_request())
        monitor = {"request": {"requestId": "monitor", "datasetId": "dataset", "rootId": "exact-root", "baseRevision": 0, "enabled": False, "intervalS": 300}, "path": "/temporary/old-music", "rejected": False}
        bad = subprocess.run([str(self.binary), "--inbox-journal", json.dumps({**journal, "pendingMonitor": monitor}), "dataset"], capture_output=True, text=True)
        self.assertNotEqual(bad.returncode, 0)
        self.assertIn("overlapping", bad.stdout)

    def test_reconnection_retained_admission_requires_job_identity(self):
        request = {"requestId": "retained-reconnect", "datasetId": "dataset", "rootId": "exact-root", "baseRevision": 1, "path": "/temporary/new-music"}
        for job, success in [("job", True), ("", False)]:
            journal = {"schemaVersion": 1, "datasetId": "dataset", "saved": [], "lastReassociation": {"request": request, "jobId": job}}
            result = subprocess.run([str(self.binary), "--inbox-journal", json.dumps(journal), "dataset"], capture_output=True, text=True)
            self.assertEqual(result.returncode == 0, success, result.stdout)

    def test_reconnection_completed_job_requires_matching_published_proof(self):
        job = {"id": "job", "path": "/temporary/new-music", "status": "completed", "scanned": 1, "errors": 0, "operation": "reassociate", "root_id": "root", "result": {"root_id": "root", "reassociated": True, "verified_files": 1}}
        def verified(value):
            result = subprocess.run([str(self.binary), "--reconnect-result", json.dumps(value)], capture_output=True, text=True, check=True)
            return result.stdout.strip() == "verified publication"
        self.assertTrue(verified(job))
        for field, wrong in [("status", "queued"), ("status", "running"), ("status", "failed"), ("status", "cancelled"), ("operation", "scan"), ("root_id", "other"), ("root_id", ""), ("result", None)]:
            self.assertFalse(verified({**job, field: wrong}))
        for field, wrong in [("root_id", "other"), ("reassociated", False), ("verified_files", 0), ("verified_files", -1), ("verified_files", None)]:
            self.assertFalse(verified({**job, "result": {**job["result"], field: wrong}}))

    def monitor_request(self):
        return {"request_id": "retained-monitor", "dataset_id": "dataset", "root_id": "exact-root", "base_revision": 0, "enabled": True, "interval_s": 60}

    def run_monitor_request(self, request, receipt=None):
        args = [str(self.binary), "--monitor-request", json.dumps(request), "dataset"]
        if receipt is not None:
            args.append(json.dumps(receipt))
        return subprocess.run(args, capture_output=True, text=True)

    def test_monitor_request_exact_contract_and_receipt(self):
        request = self.monitor_request()
        receipt = {"ok": True, "request_id": "retained-monitor", "dataset_id": "dataset", "root_id": "exact-root", "enabled": True, "revision": 1}
        result = self.run_monitor_request(request, receipt)
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertEqual(json.loads(result.stdout), request)
        for field, wrong in [("ok", False), ("request_id", "other"), ("dataset_id", "other"), ("root_id", "other"), ("enabled", False), ("revision", 0), ("revision", 2)]:
            self.assertNotEqual(self.run_monitor_request(request, {**receipt, field: wrong}).returncode, 0)

    def test_monitor_interval_and_explicit_boolean_boundaries(self):
        request = self.monitor_request()
        for interval in [60, 61, 300, 86400]:
            for enabled in [True, False]:
                result = self.run_monitor_request({**request, "interval_s": interval, "enabled": enabled})
                self.assertEqual(result.returncode, 0, result.stdout)
        for field, wrong in [("interval_s", 59), ("interval_s", 86401), ("interval_s", True), ("interval_s", "60"), ("interval_s", 60.5), ("enabled", 1), ("enabled", "true")]:
            self.assertNotEqual(self.run_monitor_request({**request, field: wrong}).returncode, 0)

    def test_monitor_request_requires_root_dataset_and_valid_base_revision(self):
        request = self.monitor_request()
        for field, wrong in [("request_id", ""), ("dataset_id", "other"), ("root_id", ""), ("base_revision", -1), ("base_revision", 9223372036854775807), ("base_revision", True)]:
            self.assertNotEqual(self.run_monitor_request({**request, field: wrong}).returncode, 0)
        self.assertEqual(self.run_monitor_request({**request, "base_revision": 8}).returncode, 0)

    def test_monitor_journal_restart_keeps_exact_request_and_rejects_overlap(self):
        request = {"requestId": "retained-monitor", "datasetId": "dataset", "rootId": "exact-root", "baseRevision": 0, "enabled": True, "intervalS": 60}
        journal = {"schemaVersion": 1, "datasetId": "dataset", "saved": [], "pendingMonitor": {"request": request, "path": "/temporary/music", "rejected": False}}
        result = subprocess.run([str(self.binary), "--inbox-journal", json.dumps(journal), "dataset"], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertEqual(json.loads(result.stdout), self.monitor_request())
        inbox = {"request": {"requestId": "inbox", "datasetId": "dataset", "fileId": "file", "baseRevision": 1, "status": "new"}, "title": "Title", "relativePath": "test.wav", "rejected": False}
        bad = subprocess.run([str(self.binary), "--inbox-journal", json.dumps({**journal, "pendingInboxReview": inbox}), "dataset"], capture_output=True, text=True)
        self.assertNotEqual(bad.returncode, 0)
        self.assertIn("overlapping", bad.stdout)

    def test_monitor_snapshot_validates_indexed_configuration(self):
        monitor = {"root_id": "root", "enabled": 1, "interval_s": 300, "revision": 1, "next_scan": 12345, "last_job": None, "error": "Synthetic disconnected volume"}
        def check(value):
            return subprocess.run([str(self.binary), "--monitor-state", json.dumps(value)], capture_output=True, text=True)
        self.assertEqual(check(monitor).returncode, 0)
        self.assertEqual(check({**monitor, "enabled": 0, "last_job": "retained-job"}).returncode, 0)
        for field, wrong in [("root_id", ""), ("enabled", 2), ("interval_s", 59), ("interval_s", 86401), ("revision", 0), ("revision", 9223372036854775807), ("next_scan", -1)]:
            self.assertNotEqual(check({**monitor, field: wrong}).returncode, 0)

    def test_monitor_missing_snapshot_does_not_imply_disabled(self):
        fixture = self.index_fixture()
        del fixture["monitors"]
        result = subprocess.run([str(self.binary), "--index-view", json.dumps(fixture), "all", "", ""], capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)

    def inbox_request(self):
        return {"request_id": "retained-identity", "dataset_id": "dataset", "file_id": "exact-file", "base_revision": 7, "status": "reviewed"}

    def run_inbox_request(self, request, receipt=None, dataset="dataset"):
        args = [str(self.binary), "--inbox-request", json.dumps(request), dataset]
        if receipt is not None:
            args.append(json.dumps(receipt))
        return subprocess.run(args, capture_output=True, text=True)

    def test_inbox_review_wire_contract_and_exact_receipt_fields(self):
        request = self.inbox_request()
        receipt = {"ok": True, "request_id": request["request_id"], "dataset_id": "dataset", "file_id": "exact-file", "status": "reviewed", "revision": 8}
        result = self.run_inbox_request(request, receipt)
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertEqual(json.loads(result.stdout), request)
        for key, wrong in [("ok", False), ("request_id", "different"), ("dataset_id", "different"), ("file_id", "different"), ("status", "ignored"), ("revision", 7), ("revision", 9)]:
            self.assertNotEqual(self.run_inbox_request(request, {**receipt, key: wrong}).returncode, 0)

    def test_inbox_review_rejects_invalid_identity_status_and_revision(self):
        request = self.inbox_request()
        for key, wrong in [("request_id", ""), ("dataset_id", "other"), ("file_id", ""), ("base_revision", 0), ("base_revision", -1), ("base_revision", 9223372036854775807), ("base_revision", True), ("status", "approved")]:
            self.assertNotEqual(self.run_inbox_request({**request, key: wrong}).returncode, 0)
        for status in ["new", "reviewed", "ignored"]:
            self.assertEqual(self.run_inbox_request({**request, "status": status}).returncode, 0)

    def test_inbox_review_journal_preserves_exact_request_on_restart(self):
        request = self.inbox_request()
        retained = {"requestId": request["request_id"], "datasetId": "dataset", "fileId": "exact-file", "baseRevision": 7, "status": "reviewed"}
        journal = {"schemaVersion": 1, "datasetId": "dataset", "saved": [], "pendingInboxReview": {"request": retained, "title": "_Exact Title", "relativePath": "temporary.wav", "rejected": False}}
        result = subprocess.run([str(self.binary), "--inbox-journal", json.dumps(journal), "dataset"], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertEqual(json.loads(result.stdout), request)
        for field, wrong in [("datasetId", "other"), ("schemaVersion", 2)]:
            bad = subprocess.run([str(self.binary), "--inbox-journal", json.dumps({**journal, field: wrong}), "dataset"], capture_output=True, text=True)
            self.assertNotEqual(bad.returncode, 0)

    def test_inbox_review_journal_rejects_overlapping_durable_mutations(self):
        request = {"requestId": "review", "datasetId": "dataset", "fileId": "exact-file", "baseRevision": 1, "status": "reviewed"}
        approval = {"proposal": {"proposalId": "proposal", "datasetId": "dataset", "name": "Draft", "libraryRevision": "revision", "tracks": [], "expiresAt": 0}, "requestId": "approval", "requestData": "e30=", "rejected": False}
        journal = {"schemaVersion": 1, "datasetId": "dataset", "saved": [], "pending": approval, "pendingInboxReview": {"request": request, "title": "Title", "relativePath": "test.wav", "rejected": False}}
        result = subprocess.run([str(self.binary), "--inbox-journal", json.dumps(journal), "dataset"], capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("overlapping", result.stdout)

    def test_inbox_review_reads_existing_journal_without_new_optional_field(self):
        journal = {"schemaVersion": 1, "datasetId": "dataset", "saved": []}
        result = subprocess.run([str(self.binary), "--inbox-journal", json.dumps(journal), "dataset"], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn("no pending inbox status", result.stdout)

    def scan_history(self, statuses, expanded=False):
        rows = [{"id": str(i), "path": "/temporary/fixture", "status": state, "scanned": 0, "errors": 0} for i, state in enumerate(statuses)]
        result = subprocess.run([str(self.binary), "--scan-history", json.dumps(rows), "expanded" if expanded else "collapsed"], capture_output=True, text=True, check=True)
        return json.loads(result.stdout)

    def test_scan_history_keeps_older_active_jobs_outside_five_record_history_limit(self):
        result = self.scan_history(["completed"] * 6 + ["queued", "running", "cancelling"])
        self.assertEqual(result, {"active": ["6", "7", "8"], "history": ["0", "1", "2", "3", "4"], "hidden": 1})

    def test_scan_history_expands_all_returned_inactive_states_without_reordering(self):
        states = ["completed", "running", "failed", "cancelled", "interrupted", "completed", "unknown", "queued"]
        self.assertEqual(self.scan_history(states, True), {"active": ["1", "7"], "history": ["0", "2", "3", "4", "5", "6"], "hidden": 0})
        self.assertEqual(self.scan_history([]), {"active": [], "history": [], "hidden": 0})

    def test_scan_cancel_receipts_require_exact_job_and_terminal_or_pending_cancellation(self):
        for state in ["cancelled", "cancelling", "completed", "failed", "interrupted", "running"]:
            for job in ["selected", "different"]:
                result = subprocess.run([str(self.binary), "--cancel-scan", json.dumps({"ok": True, "job": {"id": job, "status": state}}), "selected"], capture_output=True, text=True)
                self.assertEqual(result.returncode == 0, job == "selected" and state != "running", result.stdout)


if __name__ == "__main__":
    unittest.main()
