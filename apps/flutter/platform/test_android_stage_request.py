import copy
import unittest
from android_stage_request import JOBS, REPOSITORY, request_run, validate_signed, validate_ci

SOURCE = "a" * 40
SIGNED = {"id": 123, "name": "ERP Android signed release", "head_sha": SOURCE,
          "path": ".github/workflows/erp-android-release.yml", "event": "workflow_run",
          "head_branch": "main", "conclusion": "success", "head_repository": {"full_name": REPOSITORY}}


class StageRequestTests(unittest.TestCase):
    def test_signed_event_and_operator_recovery(self):
        self.assertEqual(request_run("workflow_run", {"repository": {"full_name": REPOSITORY},
                                                      "workflow_run": SIGNED}), "123")
        for login, user_id in [("khuongbinhinfo-a11y", 269412638), ("gustavjung24-ops", 269748777)]:
            event = {"repository": {"full_name": REPOSITORY}, "action": "created", "issue": {"number": 46},
                     "comment": {"body": "/erp-android-stage 123", "user": {"login": login, "id": user_id}}}
            self.assertEqual(request_run("issue_comment", event), "123")
            for patch in [{"login": "attacker", "id": user_id}, {"login": login, "id": 999}]:
                invalid = copy.deepcopy(event)
                invalid["comment"]["user"] = patch
                with self.assertRaises(ValueError):
                    request_run("issue_comment", invalid)
            for body in ["/erp-android-stage 123\nBAD=1", "/erp-android-stage $(id)", "/erp-android-stage 0"]:
                invalid = copy.deepcopy(event)
                invalid["comment"]["body"] = body
                with self.assertRaises(ValueError):
                    request_run("issue_comment", invalid)
            for patch in [{"number": 111}, {"number": 46, "pull_request": {}}]:
                invalid = copy.deepcopy(event)
                invalid["issue"] = patch
                with self.assertRaises(ValueError):
                    request_run("issue_comment", invalid)

    def test_signed_run_identity_is_not_just_an_artifact_name(self):
        self.assertEqual(validate_signed(SIGNED), SOURCE)
        for field, value in [("head_sha", "bad"), ("event", "pull_request"),
                             ("path", ".github/workflows/ci.yml"), ("conclusion", "failure"),
                             ("head_branch", "agent/evil"), ("head_repository", {"full_name": "other/fork"})]:
            with self.subTest(field=field), self.assertRaises(ValueError):
                validate_signed({**SIGNED, field: value})

    def test_ci_requires_all_seven_actual_successes_for_exact_source(self):
        ci = {**SIGNED, "event": "push", "path": ".github/workflows/ci.yml"}
        jobs = [{"name": job, "conclusion": "success"} for job in sorted(JOBS)]
        validate_ci(ci, SOURCE, jobs)
        for bad in [jobs[:-1], [{**job, "conclusion": "skipped"} for job in jobs]]:
            with self.assertRaises(ValueError):
                validate_ci(ci, SOURCE, bad)
        for field, value in [("event", "pull_request"), ("head_sha", "b" * 40), ("conclusion", "failure")]:
            with self.assertRaises(ValueError):
                validate_ci({**ci, field: value}, SOURCE, jobs)


if __name__ == "__main__":
    unittest.main()
