import copy
import unittest
from unittest import mock
import android_publish_request as publish

OWNER = {"id": publish.OWNER_ID, "login": publish.OWNER_LOGIN}
SHA = "a" * 40
APK_SHA = "b" * 64
BACKEND_SHA = "c" * 40


class PublishGate(unittest.TestCase):
    def setUp(self):
        self.event = {
            "action": "created", "repository": {"full_name": publish.REPOSITORY},
            "issue": {"number": 46},
            "comment": {"id": 101, "user": OWNER, "html_url": publish.PREFIX + "101",
                        "body": f"/erp-android-publish 900 102 {BACKEND_SHA}"},
        }
        self.uat = {
            "user": OWNER, "html_url": publish.PREFIX + "102",
            "body": "\n".join(["ERP_ANDROID_V10_DEVICE_UAT_PASS",
                "sourceSha=" + SHA, "apkSha256=" + APK_SHA,
                "versionCode=13", "versionName=0.13.0",
                "deviceModel=Android test fixture", "androidVersion=14",
                "inAppUpdate=PASS", "apkInstall=PASS",
                "sessionRetained=PASS", "draftsRetained=PASS"]),
        }

    def command(self, event=None, actor=None, triggering=None, actor_id=None):
        return publish.parse_command(event or self.event, actor or publish.OWNER_LOGIN,
            triggering or publish.OWNER_LOGIN, actor_id or publish.OWNER_ID)

    def records(self):
        return {"101": self.event["comment"], "102": self.uat}

    def test_exact_owner_distinct_uat_and_command(self):
        args = self.command()
        self.assertEqual(args, ("900", "102", BACKEND_SHA, "101"))
        uat = publish.validate_evidence(self.event, args, self.records().__getitem__)
        self.assertEqual(uat["apkSha256"], APK_SHA)
        self.assertEqual(uat["versionCode"], "13")

    def test_deny_wrong_actor_repo_issue_and_same_evidence(self):
        for actor, trigger, actor_id in [("other", None, None), (None, "other", None), (None, None, 1)]:
            with self.assertRaises(ValueError):
                self.command(actor=actor, triggering=trigger, actor_id=actor_id)
        for key, value in [("action","edited"), ("repository",{"full_name":"other/repo"}),
                           ("issue",{"number":45}), ("issue",{"number":46,"pull_request":{}})]:
            event = copy.deepcopy(self.event); event[key] = value
            with self.assertRaises(ValueError):
                self.command(event)
        for body in [f"/erp-android-publish 900 101 {BACKEND_SHA}",
                     f"/erp-android-publish 900 102 {BACKEND_SHA}\nextra",
                     "/erp-android-publish 900 102 latest"]:
            event = copy.deepcopy(self.event); event["comment"]["body"] = body
            with self.assertRaises(ValueError):
                self.command(event)

    def test_deny_changed_approval_wrong_author_and_incomplete_uat(self):
        args = self.command()
        records = copy.deepcopy(self.records())
        records["101"]["body"] += " edited"
        with self.assertRaises(ValueError):
            publish.validate_evidence(self.event, args, records.__getitem__)
        for old,new in [("inAppUpdate=PASS","inAppUpdate=FAIL"), ("androidVersion=14","androidVersion=unknown"),
                        ("versionCode=13","versionCode=9"), ("apkSha256="+APK_SHA,"apkSha256=bad")]:
            records = copy.deepcopy(self.records())
            records["102"]["body"] = records["102"]["body"].replace(old,new)
            with self.assertRaises(ValueError):
                publish.validate_evidence(self.event, args, records.__getitem__)
        records = copy.deepcopy(self.records()); records["102"]["user"]["id"] = 1
        with self.assertRaises(ValueError):
            publish.validate_evidence(self.event, args, records.__getitem__)

    def test_backend_must_match_exact_approved_sha_and_ready_state(self):
        ready = [{"service":"erp-api","releaseSha":BACKEND_SHA},{"status":"live","maintenance":False},{"status":"ready"}]
        with mock.patch.object(publish,"get_json",side_effect=ready):
            publish.verify_backend(BACKEND_SHA)
        for index,value in [(0,{"service":"erp-api","releaseSha":SHA}),(1,{"status":"live","maintenance":True}),(2,{"status":"not_ready"})]:
            responses = copy.deepcopy(ready); responses[index] = value
            with mock.patch.object(publish,"get_json",side_effect=responses), self.assertRaises(ValueError):
                publish.verify_backend(BACKEND_SHA)


if __name__ == "__main__":
    unittest.main()
