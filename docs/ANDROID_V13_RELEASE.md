# Android v13 / T6-A Production release

## Exact baseline and unchanged application

- Auxiliary main: dcf883767b3a3f452af3fb3b7f5f4b7b074d32a6 (T6-A3 PR #143).
- Primary main: 0f8366ec05a43bbdf407ae0f74a4b4f84d2ae557 (sync PR #106).
- Identical source tree: 6a4195381ef0d760e75438ecb53d65724f7a58ca.
- Reviewed T6-A3 head: c3e2051d4e3df9b4d37ae5dcf1e3ed17ec0f9d0b; required CI run 46438365318, seven jobs SUCCESS; Codex summary 7281011033 CLEAN. Auxiliary push CI 46439614930 SUCCESS.
- This release-request change is documentation only. No application, backend, ledger, migration or signing code changes.

## Correct protected build trigger

The previous release intent was placed only in a PR description. The existing signing workflow reads the final main commit message, not PR descriptions. Merge this reviewed request with exactly one marker in its merge commit title: `[erp-apk:13:0.13.0]`.

After final-head CI/Codex and merge approval, normal main push CI must pass before the existing protected `ERP Android signed release` job signs versionCode 13 / versionName 0.13.0. The existing immutable staging workflow follows successful signing. Do not advance auxiliary main until those workflows have verified their exact source/context SHA. Do not bypass environment protections, change signing secrets, fabricate signed artifacts, or dispatch from a feature branch.

Expected package: vn.erpdistribution.erp_distribution. Original signer SHA256: 545d17fc51c8d24de4d73cb84ff7c3953f79c7d14efc7ada29b7075110d0c028. Expected immutable object: releases/13/erp-13.apk. APK hash/size/source are UNKNOWN until the actual signed artifact and full R2 readback exist.

## Separate release gates remain mandatory

Signing and immutable upload do not activate OTA. Read back Production downloader and backend compatibility for exact v13 bytes; if backend allowlist needs changes, review and synchronize them separately and provide the owner exact Codespaces deployment commands. No PostgreSQL migration is expected or authorized here. Never rerun 0032.

The owner previously reported checking v12. That report is not v13 device UAT. Before latest.json promotion, require genuine v13 in-app canary installation evidence and the existing publisher approval. After promotion, both administrator and ordinary authenticated staff must update in app on Android. No new evidence is asserted by this document. Retain existing official manifest until all prerequisites hold.

## Production Web and acceptance

Manual Vercel target remains the existing erp project, Production only, auto-deploy off. GitHub-account deployment currently returns no_github_account_connected; a direct files deployment can fetch the pinned public auxiliary commit, verify the full Git tree equals the synchronized primary tree, and invoke the existing apps/flutter/build-vercel.sh. Preserve existing routing and ERP_PUBLIC_API_URL; never embed credentials or change the backend target. Read back build identity, alias and HTTP assets before calling Web ready.

Acceptance on released T6-A: F2 search, F4 independent basket, F6 refresh, F8 opens but does not submit payment; pre-add price and warehouse availability; scoped customer/price/warehouse changes; scanner FIFO; restored independent offline drafts; no fake payment success; inactive POS surface cannot execute shortcuts. Web smoke, CI, and real-device UAT are distinct evidence.
