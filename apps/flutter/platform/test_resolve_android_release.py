"""Pure synthetic request tests: no signing credentials or provider calls."""
import copy
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

from resolve_android_release import REPOSITORY, identity, resolve_release


def event(marker="[erp-apk:11:0.11.0]"):
    return {"repository": {"full_name": REPOSITORY}, "workflow_run": {
        "name": "ERP quality gates", "event": "push", "head_branch": "main",
        "conclusion": "success", "head_repository": {"full_name": REPOSITORY},
        "head_commit": {"message": "release T5-D " + marker}}}


class ReleaseRequestTests(unittest.TestCase):
    def test_generic_and_future_versions(self):
        for code, version in [(11, "0.11.0"), (12, "1.2.3"), (999999999, "20.0.0")]:
            self.assertEqual(resolve_release("workflow_run", event(f"[erp-apk:{code}:{version}]")),
                             {"BUILD_NUMBER": str(code), "VERSION_NAME": version})

    def test_legacy_v10_and_manual_dispatch_are_retained(self):
        self.assertEqual(resolve_release("workflow_run", event("[erp-apk-v10]")), identity(10, "0.10.0"))
        value = {"repository": {"full_name": REPOSITORY},
                 "inputs": {"build_number": "11", "version_name": "0.11.0"}}
        self.assertEqual(resolve_release("workflow_dispatch", value), identity(11, "0.11.0"))

    def test_no_release_from_ordinary_commits_or_ambiguous_markers(self):
        for marker in ["", "[erp-apk-v11]", "[erp-apk:11:0.11.0",
                       "[erp-apk:11:0.11.0]\n[erp-apk:12:0.12.0]",
                       "[erp-apk-v10] [erp-apk:11:0.11.0]",
                       "[erp-apk:11:0.11.0]\n[erp-apk", "[erp-apk:0:0.11.0]",
                       "[erp-apk:011:0.11.0]", "[erp-apk:11:0.11.0\nEVIL=1]",
                       "[erp-apk:11:$(id)]"]:
            with self.subTest(marker=marker), self.assertRaises(ValueError):
                resolve_release("workflow_run", event(marker))

    def test_fork_pr_failed_ci_and_wrong_workflow_denied(self):
        for key, value in [("event", "pull_request"), ("head_branch", "agent/unsafe"),
                           ("conclusion", "failure"), ("name", "Other CI"),
                           ("head_repository", {"full_name": "other/fork"})]:
            modified = copy.deepcopy(event())
            modified["workflow_run"][key] = value
            with self.subTest(key=key), self.assertRaises(ValueError):
                resolve_release("workflow_run", modified)
        modified = event()
        modified["repository"]["full_name"] = "other/fork"
        with self.assertRaises(ValueError):
            resolve_release("workflow_run", modified)
        for kind in ["pull_request", "issue_comment", "push", ""]:
            with self.subTest(kind=kind), self.assertRaises(ValueError):
                resolve_release(kind, event())

    def test_version_validation_rejects_env_injection_and_bad_numbers(self):
        for code in [True, False, 0, -1, 1.5, None, "", "01", "11\nEVIL=1", 1000000000]:
            with self.subTest(code=code), self.assertRaises(ValueError):
                identity(code, "0.11.0")
        for version in [None, True, 11, "", "0.11", "0.11.0\nEVIL=1", "0.11.0+1", "9" * 33 + ".0.0"]:
            with self.subTest(version=version), self.assertRaises(ValueError):
                identity(11, version)

    def test_cli_only_writes_validated_identity_on_main(self):
        script = Path(__file__).with_name("resolve_android_release.py")
        with tempfile.TemporaryDirectory() as directory:
            request, output = Path(directory) / "event.json", Path(directory) / "env"
            request.write_text(json.dumps(event()), encoding="utf-8")
            output.write_text("EXISTING=kept\n", encoding="utf-8")
            env = {**os.environ, "GITHUB_REPOSITORY": REPOSITORY,
                   "GITHUB_REF": "refs/heads/main", "GITHUB_EVENT_NAME": "workflow_run",
                   "GITHUB_EVENT_PATH": str(request), "GITHUB_ENV": str(output)}
            result = subprocess.run([sys.executable, str(script)], env=env, capture_output=True)
            self.assertEqual(result.returncode, 0, result.stderr.decode())
            expected = "EXISTING=kept\nBUILD_NUMBER=11\nVERSION_NAME=0.11.0\n"
            self.assertEqual(output.read_text(), expected)
            env["GITHUB_REF"] = "refs/heads/agent/test"
            result = subprocess.run([sys.executable, str(script)], env=env, capture_output=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertEqual(output.read_text(), expected)
            env["GITHUB_REF"] = "refs/heads/main"
            request.write_text(json.dumps(event("[erp-apk:11:0.11.0\nEVIL=1]")))
            result = subprocess.run([sys.executable, str(script)], env=env, capture_output=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertEqual(output.read_text(), expected)


if __name__ == "__main__":
    unittest.main()
