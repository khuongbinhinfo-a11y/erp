import copy
import tempfile
from pathlib import Path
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
                        "body": f"/erp-android-publish 900 {APK_SHA} {BACKEND_SHA}"},
        }

    def command(self, event=None, actor=None, triggering=None, actor_id=None):
        return publish.parse_command(event or self.event, actor or publish.OWNER_LOGIN,
            triggering or publish.OWNER_LOGIN, actor_id or publish.OWNER_ID)

    def test_exact_owner_command_no_pre_activation_device_uat(self):
        args = self.command()
        self.assertEqual(args, ("900", APK_SHA, BACKEND_SHA, "101"))
        self.assertEqual(publish.validate_approval(self.event, args, lambda n: self.event["comment"]), "101")

    def test_deny_wrong_actor_repo_issue_and_legacy_uat_command(self):
        for actor, trigger, actor_id in [("other", None, None), (None, "other", None), (None, None, 1)]:
            with self.assertRaises(ValueError):
                self.command(actor=actor, triggering=trigger, actor_id=actor_id)
        for key, value in [("action","edited"), ("repository",{"full_name":"other/repo"}),
                           ("issue",{"number":45}), ("issue",{"number":46,"pull_request":{}})]:
            event = copy.deepcopy(self.event); event[key] = value
            with self.assertRaises(ValueError):
                self.command(event)
        for body in [f"/erp-android-publish 900 102 {BACKEND_SHA}",
                     f"/erp-android-publish 900 {APK_SHA} {BACKEND_SHA}\nextra",
                     f"/erp-android-publish 900 {APK_SHA} latest"]:
            event = copy.deepcopy(self.event); event["comment"]["body"] = body
            with self.assertRaises(ValueError):
                self.command(event)

    def test_deny_changed_approval_or_wrong_author(self):
        args = self.command()
        for patch in [{"body":self.event["comment"]["body"]+" edited"},
                      {"user":{"id":1,"login":"other"}},
                      {"html_url":publish.PREFIX+"999"}]:
            record={**self.event["comment"],**patch}
            with self.assertRaises(ValueError):
                publish.validate_approval(self.event,args,lambda n:record)

    def test_backend_must_match_exact_approved_sha_and_ready_state(self):
        ready = [{"service":"erp-api","releaseSha":BACKEND_SHA},{"status":"live","maintenance":False},{"status":"ready"}]
        with mock.patch.object(publish,"get_json",side_effect=ready):
            publish.verify_backend(BACKEND_SHA)
        for index,value in [(0,{"service":"erp-api","releaseSha":SHA}),(1,{"status":"live","maintenance":True}),(2,{"status":"not_ready"})]:
            responses = copy.deepcopy(ready); responses[index] = value
            with mock.patch.object(publish,"get_json",side_effect=responses), self.assertRaises(ValueError):
                publish.verify_backend(BACKEND_SHA)



class AuthenticatedUpdateSmoke(unittest.TestCase):
    def setUp(self):
        self.release = {"versionCode":13, "versionName":"0.13.0", "packageName":publish.PACKAGE,
                        "sha256":APK_SHA, "signerSha256":publish.SIGNER, "size":2000}
        self.headers = {"Authorization": "Bearer " + "a" * 43}
        self.path = "/v1/app/releases/download?versionCode=13&expires=1234567890&ticket=" + "b" * 64
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.apk = Path(self.temp.name) / "synthetic.apk"
        self.apk.write_bytes(b"x" * 1990 + b"0123456789")

    def download(self, *, status=206, tail=b"0123456789", content_range="bytes 1990-1999/2000"):
        result = mock.MagicMock()
        response = result.__enter__.return_value
        response.status = status
        response.headers = {"Content-Range":content_range, "Content-Length":"10",
                            "Content-Type":"application/vnd.android.package-archive"}
        response.read.return_value = tail
        return result

    def test_auth_latest_ticket_exact_range_and_bytes(self):
        with mock.patch.object(publish,"get_json",return_value={"release":self.release}) as latest, \
             mock.patch.object(publish,"json_post",return_value={"path":self.path}) as ticket, \
             mock.patch.object(publish,"request",return_value=self.download()) as download:
            publish.authenticated_update_smoke(self.headers,self.release,self.apk)
            latest.assert_called_once_with(publish.API+"/v1/app/releases/latest",headers=self.headers,limit=16384)
            ticket.assert_called_once_with("/v1/app/releases/ticket",{"versionCode":13},self.headers)
            download.assert_called_once_with(publish.API+self.path,headers={**self.headers,"Range":"bytes=1990-"})

    def test_reject_wrong_release_and_untrusted_ticket_before_download(self):
        with mock.patch.object(publish,"get_json",return_value={"release":{**self.release,"versionCode":9}}), \
             mock.patch.object(publish,"json_post") as ticket, self.assertRaises(ValueError):
            publish.authenticated_update_smoke(self.headers,self.release,self.apk)
            ticket.assert_not_called()
        for path in ("https://evil.invalid"+self.path, "//evil.invalid"+self.path,
                     self.path+"&ticket="+"b"*64, self.path.replace("versionCode=13","versionCode=9"),
                     self.path.replace("/download","/elsewhere")):
            with mock.patch.object(publish,"get_json",return_value={"release":self.release}), \
                 mock.patch.object(publish,"json_post",return_value={"path":path}), \
                 mock.patch.object(publish,"request") as download:
                with self.assertRaises(ValueError):
                    publish.authenticated_update_smoke(self.headers,self.release,self.apk)
                download.assert_not_called()

    def test_reject_failed_download_wrong_range_or_bytes(self):
        for response in (self.download(status=200),self.download(tail=b"x"*10),
                         self.download(content_range="bytes 0-9/2000")):
            with mock.patch.object(publish,"get_json",return_value={"release":self.release}), \
                 mock.patch.object(publish,"json_post",return_value={"path":self.path}), \
                 mock.patch.object(publish,"request",return_value=response), self.assertRaises(ValueError):
                publish.authenticated_update_smoke(self.headers,self.release,self.apk)

    def test_required_credentials_and_staff_scope(self):
        with self.assertRaises(ValueError):
            publish.smoke_credentials({})
        with self.assertRaises(ValueError):
            publish.smoke_credentials({"ERP_BOOTSTRAP_ADMIN_PASSWORD":"test",
                "ERP_ANDROID_SMOKE_STAFF_LOGIN":"admin","ERP_ANDROID_SMOKE_STAFF_PASSWORD":"test"})
        session = {"token":"a"*43,"actorId":"staff"}
        identity = {"actorId":"staff","installationId":"tenant","loginName":"staff",
                    "grants":[{"permission":"identity.roles.manage"}]}
        with mock.patch.object(publish,"json_post",side_effect=[session,{"signedOut":True}]) as post, \
             mock.patch.object(publish,"get_json",return_value=identity), self.assertRaises(ValueError):
            with publish.smoke_session(("staff","test"),admin=False):
                self.fail("elevated account accepted as staff")
        post.assert_called_with("/v1/auth/logout",{},self.headers)

    def test_sessions_revoke_even_after_smoke_failure(self):
        session = {"token":"a"*43,"actorId":"staff"}
        identity = {"actorId":"staff","installationId":"tenant","loginName":"staff",
                    "grants":[{"permission":"catalog.read"}]}
        with mock.patch.object(publish,"json_post",side_effect=[session,{"signedOut":True}]) as post, \
             mock.patch.object(publish,"get_json",return_value=identity):
            with self.assertRaisesRegex(ValueError,"smoke failed"):
                with publish.smoke_session(("staff","test"),admin=False):
                    raise ValueError("smoke failed")
        post.assert_called_with("/v1/auth/logout",{},self.headers)



class ReuseStagedArtifact(unittest.TestCase):
    def test_existing_signed_bytes_no_rebuild_or_upload(self):
        with tempfile.TemporaryDirectory() as tmp, \
             mock.patch.object(publish, "download_apk", return_value=2000) as download, \
             mock.patch.object(publish, "verify_apk", return_value=2000) as verify, \
             mock.patch.object(publish, "check_range") as range_check, \
             mock.patch.object(publish.subprocess, "run") as run:
            apk, size, url = publish.ensure_apk("900", SHA, "13", "0.13.0", APK_SHA, "/tools", Path(tmp))
            self.assertEqual(size, 2000)
            self.assertEqual(url, publish.DOWNLOAD + "/releases/13/erp-13.apk")
            download.assert_called_once_with(url, apk, APK_SHA)
            verify.assert_called_once_with(apk, "/tools", "13", "0.13.0", APK_SHA)
            range_check.assert_called_once_with(url, apk, size, APK_SHA)
            run.assert_not_called()

    def test_non_404_public_failure_does_not_attempt_staging(self):
        import urllib.error
        error = urllib.error.HTTPError(publish.DOWNLOAD, 503, "unavailable", {}, None)
        with tempfile.TemporaryDirectory() as tmp, \
             mock.patch.object(publish, "download_apk", side_effect=error), \
             mock.patch.object(publish.subprocess, "run") as run:
            with self.assertRaises(urllib.error.HTTPError):
                publish.ensure_apk("900", SHA, "13", "0.13.0", APK_SHA, "/tools", Path(tmp))
            run.assert_not_called()

    def test_missing_apk_stages_exact_signed_artifact_then_verifies_readback(self):
        import urllib.error
        error = urllib.error.HTTPError(publish.DOWNLOAD, 404, "missing", {}, None)
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp)
            def process(args, **kwargs):
                if args[0]=="gh":
                    signed=root/"signed"; signed.mkdir()
                    (signed/"commit.txt").write_text(SHA+"\n")
                    (signed/"signer.txt").write_text(publish.SIGNER+"\n")
                else:
                    self.assertEqual(args[0],"curl")
                    self.assertIn("X-ERP-SHA256: "+APK_SHA,args)
                    self.assertNotIn("secret-token"," ".join(args))
                return mock.Mock(returncode=0)
            with mock.patch.object(publish, "download_apk", side_effect=[error,2000]) as download, \
                 mock.patch.object(publish,"verify_apk",return_value=2000) as verify, \
                 mock.patch.object(publish,"check_range"), \
                 mock.patch.object(publish,"token",return_value="secret-token"), \
                 mock.patch.object(publish.subprocess,"run",side_effect=process) as run:
                _,size,_=publish.ensure_apk("900",SHA,"13","0.13.0",APK_SHA,"/tools",root)
                self.assertEqual(size,2000)
                self.assertEqual(download.call_count,2)
                self.assertEqual(verify.call_count,2)
                self.assertEqual(run.call_count,2)
                self.assertFalse((root/"oidc-header").exists())


class SingleProductionPublisher(unittest.TestCase):
    def test_only_owner_comment_oidc_workflow_can_publish(self):
        root = Path(__file__).resolve().parents[3]
        workflow = (root / ".github/workflows/erp-android-publish.yml").read_text()
        self.assertNotIn("workflow_dispatch:", workflow)
        self.assertNotIn("publish_android_release.py", workflow)
        self.assertNotIn("ERP_RELEASE_R2_WRITE", workflow)
        self.assertIn("github.event_name == 'issue_comment'", workflow)
        self.assertIn("environment: android-r2-publish", workflow)
        self.assertIn("id-token: write", workflow)
        self.assertEqual(workflow.count('python3 apps/flutter/platform/android_publish_request.py "$tools"'), 1)

    def test_legacy_command_line_no_longer_publishes(self):
        import subprocess
        import sys
        script = Path(__file__).with_name("publish_android_release.py")
        result = subprocess.run([sys.executable, str(script)], capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("ERP_LEGACY_PUBLISH_DISABLED", result.stderr)


if __name__ == "__main__":
    unittest.main()
