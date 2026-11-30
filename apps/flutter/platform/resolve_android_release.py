"""Resolve an approved signing request; never publish APKs or move latest.json."""
import json
import os
import re
from pathlib import Path

REPOSITORY = "khuongbinhinfo-a11y/erp"


def identity(code, version):
    if isinstance(code, bool) or not isinstance(code, (str, int)):
        raise ValueError("INVALID_ANDROID_VERSION_CODE")
    code = str(code)
    if not re.fullmatch(r"[1-9][0-9]{0,8}", code):
        raise ValueError("INVALID_ANDROID_VERSION_CODE")
    if (not isinstance(version, str) or len(version) > 32
            or not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version)):
        raise ValueError("INVALID_ANDROID_VERSION_NAME")
    return {"BUILD_NUMBER": code, "VERSION_NAME": version}


def resolve_release(event_name, event):
    if not isinstance(event, dict) or event.get("repository", {}).get("full_name") != REPOSITORY:
        raise ValueError("ANDROID_RELEASE_WRONG_REPOSITORY")
    if event_name == "workflow_dispatch":
        inputs = event.get("inputs", {})
        return identity(inputs.get("build_number"), inputs.get("version_name"))
    if event_name != "workflow_run":
        raise ValueError("ANDROID_RELEASE_EVENT_DENIED")
    run = event.get("workflow_run", {})
    if (run.get("name") != "ERP quality gates" or run.get("event") != "push"
            or run.get("head_branch") != "main" or run.get("conclusion") != "success"
            or run.get("head_repository", {}).get("full_name") != REPOSITORY):
        raise ValueError("ANDROID_RELEASE_CI_EVENT_DENIED")
    message = run.get("head_commit", {}).get("message", "")
    if not isinstance(message, str) or message.count("[erp-apk") != 1:
        raise ValueError("ANDROID_RELEASE_MARKER_MISSING_OR_AMBIGUOUS")
    markers = re.findall(r"\[erp-apk[^\]\r\n]*\]", message)
    if len(markers) != 1:
        raise ValueError("ANDROID_RELEASE_MARKER_INVALID")
    if markers[0] == "[erp-apk-v10]":
        return identity(10, "0.10.0")
    match = re.fullmatch(r"\[erp-apk:([1-9][0-9]{0,8}):([0-9]+\.[0-9]+\.[0-9]+)\]", markers[0])
    if not match:
        raise ValueError("ANDROID_RELEASE_MARKER_INVALID")
    return identity(*match.groups())


def main():
    if (os.environ.get("GITHUB_REPOSITORY") != REPOSITORY
            or os.environ.get("GITHUB_REF") != "refs/heads/main"):
        raise ValueError("ANDROID_RELEASE_MAIN_ONLY")
    event = json.loads(Path(os.environ["GITHUB_EVENT_PATH"]).read_text(encoding="utf-8"))
    values = resolve_release(os.environ["GITHUB_EVENT_NAME"], event)
    # Only strictly validated numeric/semver fields can reach GITHUB_ENV.
    with Path(os.environ["GITHUB_ENV"]).open("a", encoding="utf-8") as output:
        for key, value in values.items():
            output.write(f"{key}={value}\n")
    print("ERP_ANDROID_RELEASE_REQUEST " + json.dumps(values, sort_keys=True))


if __name__ == "__main__":
    try:
        main()
    except (ValueError, KeyError, OSError, TypeError, AttributeError):
        raise SystemExit("ERP_ANDROID_RELEASE_REQUEST_DENIED") from None
