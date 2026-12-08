"""Verify bounded retry policy using a disposable fake xcodebuild, never GUI state."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


class NativeUIRunnerTests(unittest.TestCase):
    def run_fixture(self, attempts):
        with tempfile.TemporaryDirectory(prefix="booth-ui-runner-") as temporary:
            root = Path(temporary)
            fake = root / "xcodebuild"
            fake.write_text("#!" + sys.executable + "\n" + '''import json, os
from pathlib import Path
root = Path(os.environ["BOOTH_UI_RUNNER_FIXTURE"])
state = root / "calls.json"
calls = json.loads(state.read_text()) if state.exists() else []
import sys
calls.append(sys.argv[1:]); state.write_text(json.dumps(calls))
attempt = json.loads((root / "attempts.json").read_text())[len(calls)-1]
print(attempt[1]); sys.exit(attempt[0])
''')
            fake.chmod(0o700)
            (root / "attempts.json").write_text(json.dumps(attempts))
            environment = dict(os.environ, PATH=str(root) + os.pathsep + os.environ.get("PATH", ""),
                               BOOTH_UI_RUNNER_FIXTURE=str(root))
            process = subprocess.run(["bash", str(Path(__file__).with_name("verify_native_ui.sh")),
                                      str(root / "project with spaces"), str(root)],
                                     env=environment, capture_output=True, text=True)
            calls = json.loads((root / "calls.json").read_text())
            logs = {p.name: p.read_text() for p in root.glob("*.log")}
            return process, calls, logs

    def test_success_does_not_retry(self):
        result, calls, logs = self.run_fixture([(0, "TEST EXECUTE SUCCEEDED")])
        self.assertEqual(result.returncode, 0)
        self.assertEqual(len(calls), 1)
        self.assertIn("native.log", logs)
        self.assertNotIn("native-retry.log", logs)

    def test_initialization_timeout_retries_once_and_preserves_evidence(self):
        result, calls, logs = self.run_fixture([(65, "Timed out while enabling automation mode."),
                                               (0, "TEST EXECUTE SUCCEEDED")])
        self.assertEqual(result.returncode, 0)
        self.assertEqual(len(calls), 2)
        self.assertIn("Retrying once", result.stdout)
        self.assertIn("Timed out", logs["native.log"])
        self.assertIn("SUCCEEDED", logs["native-retry.log"])
        for call, bundle in zip(calls, ["UI.xcresult", "UI-retry.xcresult"]):
            self.assertTrue(call[call.index("-resultBundlePath") + 1].endswith("/" + bundle))
            self.assertTrue(call[call.index("-project") + 1].endswith("project with spaces/AutoCueStudio.xcodeproj"))
            self.assertIn("test-without-building", call)

    def test_repeated_timeout_is_failure_not_unbounded_retry(self):
        result, calls, _ = self.run_fixture([(65, "Timed out while enabling automation mode.")] * 2)
        self.assertEqual(result.returncode, 65)
        self.assertEqual(len(calls), 2)

    def test_started_case_failure_is_never_retried_even_with_timeout_text(self):
        result, calls, _ = self.run_fixture([(65, "Test Case '-[Tests testSave]' started.\nTimed out while enabling automation mode.")])
        self.assertEqual(result.returncode, 65)
        self.assertEqual(len(calls), 1)

    def test_completed_suite_failure_is_never_retried(self):
        result, calls, _ = self.run_fixture([(65, "Executed 1 test, with 1 failure\nTimed out while enabling automation mode.")])
        self.assertEqual(result.returncode, 65)
        self.assertEqual(len(calls), 1)

    def test_interrupted_launch_is_not_retried(self):
        result, calls, _ = self.run_fixture([(130, "Timed out while enabling automation mode.")])
        self.assertEqual(result.returncode, 130)
        self.assertEqual(len(calls), 1)

    def test_other_launch_failure_is_not_retried(self):
        result, calls, _ = self.run_fixture([(70, "Destination unavailable")])
        self.assertEqual(result.returncode, 70)
        self.assertEqual(len(calls), 1)


if __name__ == "__main__":
    unittest.main()
