# ERP Android v11 - T5-D actual artifact and updater continuation

## Verified artifact, 30 November 2026

Signed source `5ea80f482613c9a1030a4e5da576e83844826c20`, original protected signing run `46377081383` SUCCESS; artifact `15356579066`.
VersionCode 11, versionName 0.11.0, package `vn.erpdistribution.erp_distribution`.
APK bytes 66523826, SHA256 `6da0163c32a4003fed8628a8747813c952e5b5635d9a6e37d5d65a72caa8e4f4`.
Original certificate `545d17fc51c8d24de4d73cb84ff7c3953f79c7d14efc7ada29b7075110d0c028`.
The artifact ZIP was actually downloaded; its digest `041162de761a35c932ede6f0217d0d0d000426d79e4b307c7ed155401e9e2fe5`, contained APK/AAB checksums, commit and signer identities were checked. This is NOT real-device UAT.

Immutable R2 stage run `46379327166` SUCCESS: provenance, original signer/package/version verification, upload and full remote byte readback passed for `releases/11/erp-11.apk`. Latest.json was NOT changed by that operator.

## This compatibility slice

Extend existing public download allowlist to exact verified v11 (two paths); retain v1-v10 and strict size/hash/source/signer, no arbitrary R2 reads/writes. Permit the exact v11 published manifest only when the separately protected publisher later switches latest.json.

Advance the existing backend PRIMARY_OWNER pre-promotion in-app candidate from v10 to v11 for global pointers 9 or 10. No client-supplied role or candidate, no new ticket engine. All latest/ticket/range calls retain session/grants/installation/role validation and signed-artifact HEAD checks. When the global pointer is 11 or later, the published release is returned unchanged to owner AND ordinary valid accounts; no administrator-only update restriction is introduced.

Remote CI/Codex must pass before merge/sync. Then manually deploy exact reviewed download Worker Production, independently verify full public APK bytes and range/HEAD/legacy behavior. Backend changed only in the candidate metadata and selector: provide one exact-SHA Codespaces deployment command, no migration0032 repeat, no DB write, no Vercel rebuild and no APK rebuild. The existing APK source remains application-identical.

Keep latest.json unchanged until genuine v11 device canary evidence and existing release approval/publisher gates are met. Owner's earlier v10 installation does not count as v11 UAT. Then use the protected publisher/CAS, read back latest from R2/Worker/backend, and verify ordinary employee plus administrator in-app installation. Do not close issue111 or label T5-D complete before these and authenticated business UAT.
