# Android signing trigger - T5-D follow-up, 30 November 2026

The auxiliary repository and its signer are operational. The missing new APK was not a repository outage: automatic signing only recognized the fixed v10 marker, and T5-D's merge did not request a signed build.

The existing `ERP Android signed release` workflow now accepts one exact marker in an approved main merge message: `[erp-apk:11:0.11.0]` (versionCode, versionName). For later releases use the next approved, monotonically increasing versionCode and intended versionName. Do not add multiple markers. The legacy v10 marker and manual workflow_dispatch inputs remain compatible.

This is the same protected signing workflow, not a new signing engine. It still requires a successful push-main ERP quality run with all seven jobs, an exact checkout SHA matching current auxiliary main, the original ERP PKCS12 bytes/certificate/package verification, and the protected android-release environment. Fork/PR/failure events, ambiguous markers, malformed versions and environment injection are rejected. Six synthetic regression tests run on PR/push and before identity resolution in the signer.

For this owner-authorized T5-D release, merge only after required CI and Codex are clean. Put the v11 marker exactly once in the merge title. Successful main CI then starts the signed APK/AAB job automatically; verify its actual run and artifacts. No new owner request is needed merely to trigger the authorized build.

Signing is NOT OTA completion. Continue the same release through immutable R2 upload/full readback, compatible Production Worker/backend, real-device canary evidence, approved publisher/CAS latest.json promotion, and admin + ordinary-account in-app install verification under ANDROID_RELEASE_SOP.md. Never forge device evidence or advance latest.json from this trigger. Keep issue #111 open until those gates are evidenced.

No application business logic, schema, backend runtime, Vercel configuration, secrets or R2 objects change in this PR. Do not repeat migration 0032 or backend deployment for these signing-only files. Existing DB/backend/Vercel release cdf9a54 and verified backup remain valid for unchanged application code.
