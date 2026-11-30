# ERP Android immutable staging, versions 11 and later

This follows T5-D signer PR #136. Existing v1-v10 Workers and staged artifacts stay unchanged. The generic operator reuses the existing APK signer and protected GitHub OIDC/R2 design; no second signing key, static publisher credential, or latest.json writer is introduced.

## Production target and gates

New Production uploader `erp-android-r2-immutable-stage`, existing account/bucket `erp-android-releases`, binding `ERP_ANDROID_RELEASES`. Deploy reviewed Worker code only after exact-head CI and Codex PASS/CLEAN; keep workers.dev previews disabled. No database/backend/frontend deployment is required by these infrastructure-only files.

A successful signed-run with a generic approved merge marker automatically requests immutable staging. Recovery of a missed event is an authenticated operator comment `/erp-android-stage SIGNED_RUN_ID` on auxiliary issue #46, accepted only from the two named ERP owner accounts with matching stable GitHub IDs. This is a retry of the same authorized release, not a new approval requirement. The job uses the existing protected `android-r2-publish` environment. Body text is parsed as data, never shell code.

Before upload: validate source run path/main/conclusion/event/repository, actual source and current workflow context CI with all seven successful jobs, source ancestry and unchanged application/native identity paths, signed artifact checksums, original signer/package/version. The source marker supplies numeric versionCode and semantic version only. Old releases use their existing operators. No fork or PR event can stage.

The Worker accepts only two authenticated versioned routes, only code >=11, an exact protected workflow OIDC identity and the original signer. R2 checks the streamed SHA256 before committing, writes are create-only and immutable, and replay must match source/version/size/hash/certificate. Every upload is followed by a full authenticated readback and exact hash/size comparison. A concurrent conflicting write fails closed. No listing, deletion, arbitrary-key access, or latest.json mutation is possible.

Staging receipt is recorded in issue #46 only after actual full readback. It is not OTA DONE: preserve the Production downloader/backend compatibility, device canary, approved CAS publisher and admin+staff in-app installation gates from ANDROID_RELEASE_SOP.md. Do not invent real-device evidence or promote a nonexistent artifact. The existing uploader/downloader remains live during this additive rollout.

Local validation: six synthetic Worker tests and three provenance/operator test methods, in addition to the six signing-trigger tests; YAML and embedded Bash syntax checked. Remote CI/Codex and live upload/readback must be recorded separately.
