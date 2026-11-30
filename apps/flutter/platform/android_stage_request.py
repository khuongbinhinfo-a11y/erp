"""Validate trusted GitHub provenance for immutable staging, not OTA activation."""
import json
import os
from pathlib import Path
import re
import urllib.request
from resolve_android_release import REPOSITORY, resolve_release

JOBS = {"backend-types-and-unit", "postgres-fresh-schema", "prisma-compute-build-only",
        "verify-db-isolation-and-ci-gated-release", "flutter-analyze-widget",
        "flutter-android-native-build", "flutter-windows-native-build"}
OWNERS = {"khuongbinhinfo-a11y": 269412638, "gustavjung24-ops": 269748777}
SHA = re.compile(r"[a-f0-9]{40}")


def request_run(kind, event):
    if event.get("repository", {}).get("full_name") != REPOSITORY:
        raise ValueError("WRONG_REPOSITORY")
    if kind == "workflow_run":
        run = event.get("workflow_run", {})
        if (run.get("name") != "ERP Android signed release" or
                run.get("conclusion") != "success" or run.get("head_branch") != "main" or
                run.get("head_repository", {}).get("full_name") != REPOSITORY):
            raise ValueError("SIGNED_EVENT_DENIED")
        value = str(run.get("id", ""))
    elif kind == "issue_comment":
        comment, issue = event.get("comment", {}), event.get("issue", {})
        user = comment.get("user", {})
        if (event.get("action") != "created" or issue.get("number") != 46 or
                "pull_request" in issue or user.get("login") not in OWNERS or
                user.get("id") != OWNERS[user["login"]]):
            raise ValueError("STAGE_OPERATOR_DENIED")
        match = re.fullmatch(r"/erp-android-stage ([1-9][0-9]{0,19})", comment.get("body", "").strip())
        if not match:
            raise ValueError("INVALID_STAGE_COMMAND")
        value = match[1]
    else:
        raise ValueError("EVENT_DENIED")
    if not re.fullmatch(r"[1-9][0-9]{0,19}", value):
        raise ValueError("INVALID_SIGNED_RUN")
    return value


def validate_signed(run):
    sha = run.get("head_sha", "")
    if (run.get("path") != ".github/workflows/erp-android-release.yml" or
            run.get("head_branch") != "main" or run.get("conclusion") != "success" or
            run.get("event") not in ("workflow_run", "workflow_dispatch") or
            run.get("head_repository", {}).get("full_name") != REPOSITORY or
            not SHA.fullmatch(sha)):
        raise ValueError("SIGNED_RUN_DENIED")
    return sha


def validate_ci(run, sha, jobs):
    if (run.get("head_sha") != sha or run.get("head_branch") != "main" or
            run.get("event") != "push" or run.get("conclusion") != "success" or
            run.get("path") != ".github/workflows/ci.yml"):
        raise ValueError("CI_RUN_DENIED")
    passed = {job.get("name") for job in jobs if job.get("conclusion") == "success"}
    if not JOBS.issubset(passed):
        raise ValueError("CI_JOBS_INCOMPLETE")


def main():
    if (os.environ.get("GITHUB_REPOSITORY") != REPOSITORY or
            os.environ.get("GITHUB_REF") != "refs/heads/main"):
        raise ValueError("MAIN_ONLY")
    event = json.loads(Path(os.environ["GITHUB_EVENT_PATH"]).read_text())
    run_id = request_run(os.environ["GITHUB_EVENT_NAME"], event)
    def api(path):
        request = urllib.request.Request("https://api.github.com/repos/" + REPOSITORY + path,
            headers={"Authorization": "Bearer " + os.environ["GH_TOKEN"],
                     "Accept": "application/vnd.github+json"})
        with urllib.request.urlopen(request, timeout=25) as response:
            return json.load(response)
    run = api("/actions/runs/" + run_id)
    sha = validate_signed(run)
    if api("/git/ref/heads/main")["object"]["sha"] != os.environ["GITHUB_SHA"]:
        raise ValueError("STALE_WORKFLOW_CONTEXT")
    message = api("/commits/" + sha)["commit"]["message"]
    # Generic release intent is read from the signed source's approved merge.
    identity = resolve_release("workflow_run", {"repository": {"full_name": REPOSITORY},
        "workflow_run": {"name": "ERP quality gates", "event": "push", "head_branch": "main",
          "conclusion": "success", "head_repository": {"full_name": REPOSITORY},
          "head_commit": {"message": message}}})
    if int(identity["BUILD_NUMBER"]) < 11:
        raise ValueError("LEGACY_RELEASE_USE_EXISTING_OPERATOR")
    for source in dict.fromkeys([sha, os.environ["GITHUB_SHA"]]):
        runs = api("/actions/workflows/ci.yml/runs?head_sha=" + source + "&event=push&status=success")["workflow_runs"]
        if not runs:
            raise ValueError("SUCCESSFUL_MAIN_CI_MISSING")
        ci = runs[0]
        jobs = api("/actions/runs/" + str(ci["id"]) + "/jobs?per_page=100")["jobs"]
        validate_ci(ci, source, jobs)
    values = {"SIGNED_RUN": run_id, "SIGNED_SHA": sha, **identity}
    with Path(os.environ["GITHUB_ENV"]).open("a") as output:
        for key, value in values.items():
            output.write(f"{key}={value}\n")
    print("ERP_ANDROID_STAGE_PROVENANCE_PASS " + json.dumps(values, sort_keys=True))


if __name__ == "__main__":
    try:
        main()
    except Exception:
        raise SystemExit("ERP_ANDROID_STAGE_PROVENANCE_DENIED") from None
