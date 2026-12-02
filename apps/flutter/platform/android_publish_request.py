"""One approved OTA publication: signed APK readback, protected CAS promotion, public smoke.

The signed/staged bytes are reused. No build, key rotation, database writes, or
manual latest.json writes. A real device UAT comment and distinct owner command
are mandatory; the protected Worker is the only writer on this route.
"""
from contextlib import contextmanager
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import urllib.parse
import urllib.request

from android_stage_request import validate_signed, validate_ci
from resolve_android_release import REPOSITORY, identity, resolve_release
from publish_android_release import (
    OWNER_LOGIN, OWNER_ID, EVIDENCE_URL, UAT_FIELDS,
    parse_owner_evidence, github_issue_comment,
)

API = "https://gh30k50bvsc0o9298w9leivf.sin.prisma.build"
DOWNLOAD = "https://erp-android-download.gustavjung24.workers.dev"
PUBLISH = "https://erp-android-r2-immutable-stage.gustavjung24.workers.dev"
AUDIENCE = "erp-android-r2-publish"
SIGNER = "545d17fc51c8d24de4d73cb84ff7c3953f79c7d14efc7ada29b7075110d0c028"
PACKAGE = "vn.erpdistribution.erp_distribution"
PREFIX = "https://github.com/" + REPOSITORY + "/issues/46#issuecomment-"
SHA40 = re.compile(r"[a-f0-9]{40}")
SHA64 = re.compile(r"[a-f0-9]{64}")
COMMAND = re.compile(r"/erp-android-publish ([1-9][0-9]{0,19}) ([1-9][0-9]{0,19}) ([a-f0-9]{40})")
MAX_APK = 300 * 1024 * 1024
APP_PATHS = ("apps/flutter/lib", "apps/flutter/assets", "apps/flutter/pubspec.yaml",
             "apps/flutter/pubspec.lock", "apps/flutter/platform/prepare_native.py",
             "apps/flutter/platform/android")


def require(ok, code):
    if not ok:
        raise ValueError(code)


def owner(record):
    return record.get("user", {}).get("id") == OWNER_ID and record.get("user", {}).get("login") == OWNER_LOGIN


def parse_command(event, actor, triggering_actor, actor_id):
    issue, comment = event.get("issue", {}), event.get("comment", {})
    require(event.get("action") == "created" and
            event.get("repository", {}).get("full_name") == REPOSITORY and
            issue.get("number") == 46 and "pull_request" not in issue and
            actor == triggering_actor == OWNER_LOGIN and str(actor_id) == str(OWNER_ID) and owner(comment),
            "PUBLISH_OWNER_EVENT_DENIED")
    match = COMMAND.fullmatch(comment.get("body", ""))
    require(match is not None, "PUBLISH_COMMAND_INVALID")
    run_id, uat_id, backend_sha = match.groups()
    approval_id = str(comment.get("id", ""))
    require(re.fullmatch(r"[1-9][0-9]*", approval_id) is not None and
            approval_id != uat_id and comment.get("html_url") == PREFIX + approval_id,
            "PUBLISH_DISTINCT_EVIDENCE_REQUIRED")
    return run_id, uat_id, backend_sha, approval_id


def validate_evidence(event, args, fetch_comment):
    run_id, uat_id, backend_sha, approval_id = args
    approval = fetch_comment(approval_id)
    require(owner(approval) and approval.get("html_url") == PREFIX + approval_id and
            approval.get("body") == event["comment"]["body"],
            "PUBLISH_APPROVAL_CHANGED")
    uat = parse_owner_evidence(PREFIX + uat_id, "ERP_ANDROID_V10_DEVICE_UAT_PASS",
                               UAT_FIELDS, fetch_comment)
    require(SHA40.fullmatch(uat["sourceSha"]) is not None and
            SHA64.fullmatch(uat["apkSha256"]) is not None, "PUBLISH_UAT_IDENTITY_INVALID")
    release = identity(uat["versionCode"], uat["versionName"])
    require(int(release["BUILD_NUMBER"]) >= 11, "PUBLISH_USE_LEGACY_OPERATOR")
    require(3 <= len(uat["deviceModel"]) <= 120 and
            re.fullmatch(r"[0-9]{1,2}(?:\.[0-9]{1,2})?", uat["androidVersion"]) is not None and
            all(uat[field] == "PASS" for field in
                ("inAppUpdate", "apkInstall", "sessionRetained", "draftsRetained")),
            "PUBLISH_REAL_DEVICE_UAT_REQUIRED")
    return uat


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


OPENER = urllib.request.build_opener(NoRedirect())


def request(url, *, method="GET", headers=None, data=None, timeout=30):
    return OPENER.open(urllib.request.Request(url, method=method, data=data,
                      headers={"Cache-Control": "no-cache", **(headers or {})}), timeout=timeout)


def get_json(url, *, headers=None, data=None, method="GET", limit=2 * 1024 * 1024):
    with request(url, method=method, headers=headers, data=data) as response:
        raw = response.read(limit + 1)
    require(len(raw) <= limit, "PUBLISH_RESPONSE_TOO_LARGE")
    return json.loads(raw)


def api(path):
    return get_json("https://api.github.com/repos/" + REPOSITORY + path, headers={
        "Authorization": "Bearer " + os.environ["GH_TOKEN"],
        "Accept": "application/vnd.github+json",
        "User-Agent": "erp-android-publisher",
    })


def assert_main(sha):
    require(SHA40.fullmatch(sha) is not None and api("/git/ref/heads/main")["object"]["sha"] == sha,
            "PUBLISH_MAIN_ADVANCED")


def signed_provenance(run_id, uat, context_sha):
    signed_sha = validate_signed(api("/actions/runs/" + run_id))
    require(signed_sha == uat["sourceSha"], "PUBLISH_SIGNED_RUN_UAT_MISMATCH")
    message = api("/commits/" + signed_sha)["commit"]["message"]
    release = resolve_release("workflow_run", {"repository": {"full_name": REPOSITORY},
        "workflow_run": {"name": "ERP quality gates", "event": "push", "head_branch": "main",
                         "conclusion": "success", "head_repository": {"full_name": REPOSITORY},
                         "head_commit": {"message": message}}})
    require(release == identity(uat["versionCode"], uat["versionName"]),
            "PUBLISH_SIGNED_VERSION_MISMATCH")
    for sha in dict.fromkeys((signed_sha, context_sha)):
        runs = api("/actions/workflows/ci.yml/runs?head_sha=" + sha +
                   "&event=push&status=success")["workflow_runs"]
        require(bool(runs), "PUBLISH_MAIN_CI_REQUIRED")
        ci = runs[0]
        validate_ci(ci, sha, api("/actions/runs/" + str(ci["id"]) + "/jobs?per_page=100")["jobs"])
    subprocess.run(["git", "merge-base", "--is-ancestor", signed_sha, context_sha], check=True)
    subprocess.run(["git", "diff", "--quiet", signed_sha, context_sha, "--", *APP_PATHS], check=True)


def verify_backend(sha):
    release = get_json(API + "/health/release", limit=16384)
    live = get_json(API + "/health/live", limit=16384)
    ready = get_json(API + "/health/ready", limit=16384)
    require(release.get("service") == "erp-api" and release.get("releaseSha") == sha and
            live.get("status") == "live" and live.get("maintenance") is False and
            ready.get("status") == "ready", "PUBLISH_BACKEND_NOT_READY")


def download_apk(url, path, expected_hash):
    digest = hashlib.sha256()
    with request(url, timeout=180) as response, path.open("wb") as output:
        size = int(response.headers["Content-Length"])
        require(response.status == 200 and 1000 < size <= MAX_APK and
                response.headers.get("X-ERP-SHA256") == expected_hash and
                response.headers.get("X-ERP-Signer-SHA256") == SIGNER,
                "PUBLISH_APK_HEADERS_INVALID")
        total = 0
        while True:
            chunk = response.read(1024 * 1024)
            if not chunk:
                break
            total += len(chunk)
            require(total <= size, "PUBLISH_APK_SIZE_MISMATCH")
            digest.update(chunk)
            output.write(chunk)
    require(total == size and digest.hexdigest() == expected_hash, "PUBLISH_APK_HASH_MISMATCH")
    return size


def check_range(url, apk, size, expected_hash):
    offset = size - 10
    with apk.open("rb") as file:
        file.seek(offset)
        tail = file.read(10)
    with request(url, headers={"Range": "bytes=" + str(offset) + "-"}) as response:
        require(response.status == 206 and
                response.headers.get("Content-Range") == f"bytes {offset}-{size - 1}/{size}" and
                response.headers.get("Content-Length") == "10" and
                response.headers.get("X-ERP-SHA256") == expected_hash and
                response.headers.get("X-ERP-Signer-SHA256") == SIGNER and
                response.read(11) == tail, "PUBLISH_APK_RANGE_MISMATCH")



def smoke_credentials(env):
    admin_password = env.get("ERP_BOOTSTRAP_ADMIN_PASSWORD", "")
    staff_login = env.get("ERP_ANDROID_SMOKE_STAFF_LOGIN", "")
    staff_password = env.get("ERP_ANDROID_SMOKE_STAFF_PASSWORD", "")
    require(bool(admin_password.strip()) and bool(staff_password.strip()) and
            3 <= len(staff_login) <= 120 and staff_login.casefold() != "admin",
            "PUBLISH_PROTECTED_SMOKE_CREDENTIALS_REQUIRED")
    return ("admin", admin_password), (staff_login, staff_password)


def json_post(path, data, headers=None):
    return get_json(API + path, method="POST", data=json.dumps(data).encode(),
                    headers={"Content-Type": "application/json", **(headers or {})}, limit=16384)


@contextmanager
def smoke_session(credentials, admin):
    login, password = credentials
    response = json_post("/v1/auth/login", {"loginName": login, "password": password})
    session_token = response.get("token")
    require(isinstance(session_token, str) and
            re.fullmatch(r"[A-Za-z0-9_-]{43}", session_token) is not None,
            "PUBLISH_SMOKE_SESSION_INVALID")
    headers = {"Authorization": "Bearer " + session_token}
    try:
        identity = get_json(API + "/v1/auth/session", headers=headers, limit=65536)
        grants = identity.get("grants")
        require(isinstance(identity.get("actorId"), str) and
                identity["actorId"] == response.get("actorId") and
                isinstance(identity.get("installationId"), str) and
                identity.get("loginName") == login and isinstance(grants, list) and bool(grants) and
                all(isinstance(grant, dict) and isinstance(grant.get("permission"), str) for grant in grants),
                "PUBLISH_SMOKE_IDENTITY_INVALID")
        permissions = {grant["permission"] for grant in grants}
        elevated = {"identity.users.read", "identity.users.manage", "identity.roles.manage"}
        require(("identity.roles.manage" in permissions if admin else not permissions.intersection(elevated)),
                "PUBLISH_SMOKE_ROLE_MISMATCH")
        yield headers, identity["actorId"], identity["installationId"]
    finally:
        # Revoke the exact short-lived smoke session; never print token or response body.
        result = json_post("/v1/auth/logout", {}, headers)
        require(result.get("signedOut") is True, "PUBLISH_SMOKE_LOGOUT_FAILED")


def authenticated_update_smoke(headers, expected, apk=None):
    # Native updater deliberately sends no Origin header. Validate every release
    # identity field exposed by the actual authenticated API, not merely HTTP 200.
    release = get_json(API + "/v1/app/releases/latest", headers=headers, limit=16384).get("release")
    fields = ("versionCode", "versionName", "packageName", "sha256", "signerSha256", "size")
    require(isinstance(release, dict) and all(k in expected and release.get(k) == expected[k] for k in fields)
            and release.get("packageName") == PACKAGE and release.get("signerSha256") == SIGNER and
            type(release.get("versionCode")) is int and type(release.get("size")) is int and
            1000 < release["size"] <= MAX_APK, "PUBLISH_AUTHENTICATED_LATEST_MISMATCH")
    ticket = json_post("/v1/app/releases/ticket", {"versionCode": release["versionCode"]}, headers)
    path = ticket.get("path")
    # Never send a bearer token to an external host, redirect, arbitrary route,
    # duplicate query parameters, or a different release.
    require(isinstance(path, str) and len(path) <= 512, "PUBLISH_AUTHENTICATED_TICKET_INVALID")
    parsed = urllib.parse.urlsplit(path)
    query = urllib.parse.parse_qs(parsed.query, strict_parsing=True)
    require(not parsed.scheme and not parsed.netloc and not parsed.fragment and
            parsed.path == "/v1/app/releases/download" and
            set(query) == {"versionCode", "expires", "ticket"} and
            query["versionCode"] == [str(release["versionCode"])] and
            len(query["expires"]) == 1 and re.fullmatch(r"[0-9]{1,12}", query["expires"][0]) is not None and
            len(query["ticket"]) == 1 and SHA64.fullmatch(query["ticket"][0]) is not None,
            "PUBLISH_AUTHENTICATED_TICKET_INVALID")
    size = release["size"]
    offset = size - 10
    with request(API + path, headers={**headers, "Range": f"bytes={offset}-"}) as response:
        require(response.status == 206 and
                response.headers.get("Content-Range") == f"bytes {offset}-{size - 1}/{size}" and
                response.headers.get("Content-Length") == "10" and
                response.headers.get("Content-Type", "").split(";")[0] == "application/vnd.android.package-archive",
                "PUBLISH_AUTHENTICATED_DOWNLOAD_INVALID")
        tail = response.read(11)
    require(len(tail) == 10, "PUBLISH_AUTHENTICATED_DOWNLOAD_INVALID")
    if apk is not None:
        with apk.open("rb") as source:
            source.seek(offset)
            require(source.read(10) == tail, "PUBLISH_AUTHENTICATED_DOWNLOAD_BYTES_MISMATCH")


def smoke_updaters(credentials, candidate, staff_release, apk):
    # Both accounts are validated before any manifest write. Staff must currently
    # see the public release, not an owner-only canary. After promotion both must
    # see the candidate, obtain their own ticket and read the exact candidate tail.
    with smoke_session(credentials[0], admin=True) as admin:
        with smoke_session(credentials[1], admin=False) as staff:
            require(admin[1] != staff[1] and admin[2] == staff[2],
                    "PUBLISH_SMOKE_ACCOUNTS_NOT_DISTINCT")
            authenticated_update_smoke(admin[0], candidate, apk)
            authenticated_update_smoke(staff[0], staff_release,
                                       apk if staff_release["versionCode"] == candidate["versionCode"] else None)


def token():
    url = os.environ["ACTIONS_ID_TOKEN_REQUEST_URL"]
    query = "&" if "?" in url else "?"
    data = get_json(url + query + urllib.parse.urlencode({"audience": AUDIENCE}),
                    headers={"Authorization": "Bearer " + os.environ["ACTIONS_ID_TOKEN_REQUEST_TOKEN"]},
                    limit=32768)
    value = data.get("value")
    require(isinstance(value, str) and 100 <= len(value) <= 16000, "PUBLISH_OIDC_INVALID")
    return value


def main(tools):
    e = os.environ
    require(e["GITHUB_REPOSITORY"] == REPOSITORY and e["GITHUB_REF"] == "refs/heads/main" and
            e["GITHUB_EVENT_NAME"] == "issue_comment", "PUBLISH_MAIN_ONLY")
    event = json.loads(Path(e["GITHUB_EVENT_PATH"]).read_text(encoding="utf-8"))
    args = parse_command(event, e["GITHUB_ACTOR"], e["GITHUB_TRIGGERING_ACTOR"], e["GITHUB_ACTOR_ID"])
    run_id, uat_id, backend_sha, approval_id = args
    context_sha = e["GITHUB_SHA"]
    require(subprocess.check_output(["git", "rev-parse", "HEAD"], text=True).strip() == context_sha,
            "PUBLISH_CHECKOUT_MISMATCH")
    assert_main(context_sha)
    uat = validate_evidence(event, args, github_issue_comment)
    signed_provenance(run_id, uat, context_sha)
    code, version = uat["versionCode"], uat["versionName"]
    apk_hash = uat["apkSha256"]
    key = f"releases/{code}/erp-{code}.apk"
    url = DOWNLOAD + "/" + key
    credentials = smoke_credentials(e)
    verify_backend(backend_sha)
    with tempfile.TemporaryDirectory(prefix="erp-verified-release-") as folder:
        apk = Path(folder) / "erp.apk"
        size = download_apk(url, apk, apk_hash)
        subprocess.run(["bash", "apps/flutter/platform/verify_android_signed.sh", str(apk), tools,
                        PACKAGE, code, version, SIGNER], check=True)
        check_range(url, apk, size, apk_hash)
        candidate = {"versionCode": int(code), "versionName": version, "packageName": PACKAGE,
                     "signerSha256": SIGNER, "sha256": apk_hash, "size": size}
        active = get_json(DOWNLOAD + "/releases/latest.json", limit=16384)
        smoke_updaters(credentials, candidate, active, apk)
        print("ERP_ANDROID_AUTHENTICATED_PRE_PROMOTION_PASS", flush=True)
        # Recheck exact main, approval, UAT and live backend immediately before the write.
        assert_main(context_sha)
        require(validate_evidence(event, args, github_issue_comment) == uat, "PUBLISH_UAT_CHANGED")
        verify_backend(backend_sha)
        body = {"sourceSha": uat["sourceSha"], "apkSha256": apk_hash, "size": size,
                "approval": PREFIX + approval_id, "uat": PREFIX + uat_id,
                "notes": "Cập nhật ERP Android " + version}
        payload = json.dumps(body, ensure_ascii=False, separators=(",", ":")).encode()
        print("ERP_ANDROID_APK_READBACK_VERIFIED", flush=True)
        manifest = get_json(PUBLISH + f"/publish/{code}/{version}/promote", method="POST", data=payload,
                            headers={"Authorization": "Bearer " + token(), "Content-Type": "application/json"},
                            limit=16384)
        expected = {"schema": 1, "versionCode": int(code), "versionName": version, "packageName": PACKAGE,
                    "signerSha256": SIGNER, "sha256": apk_hash, "size": size, "objectKey": key,
                    "sourceSha": uat["sourceSha"], "notes": body["notes"]}
        require(all(manifest.get(k) == v for k, v in expected.items()) and
                isinstance(manifest.get("releasedAt"), str), "PUBLISH_MANIFEST_MISMATCH")
        current = get_json(DOWNLOAD + "/releases/latest.json", limit=16384)
        require(current == manifest, "PUBLISH_PUBLIC_LATEST_MISMATCH")
        check_range(url, apk, size, apk_hash)
        verify_backend(backend_sha)
        smoke_updaters(credentials, candidate, candidate, apk)
        print("ERP_ANDROID_AUTHENTICATED_ADMIN_STAFF_UPDATE_PASS", flush=True)
        print("ERP_ANDROID_APK_AND_LATEST_PASS " + json.dumps(expected, ensure_ascii=False), flush=True)
        print("PHYSICAL_ADMIN_AND_STAFF_POST_PROMOTION_UAT_STILL_REQUIRED", flush=True)


if __name__ == "__main__":
    try:
        main(sys.argv[1])
    except Exception as exc:
        # Never print HTTP response bodies, tokens, URLs with credentials or tracebacks.
        if isinstance(exc, ValueError) and re.fullmatch(r"PUBLISH_[A-Z0-9_]+", str(exc)):
            print(str(exc), file=sys.stderr)
        else:
            print("ERP_ANDROID_PUBLISH_BLOCKED " + type(exc).__name__, file=sys.stderr)
        raise SystemExit(1) from None
