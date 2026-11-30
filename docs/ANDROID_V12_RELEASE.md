# ERP Android v12 — ORDER-UX release compatibility

## Actual signed artifact and immutable stage (verified 30 November 2026)

Signed source `c96bf9a24a4ddb381a0a8cfd348f40df0e995f04`, auxiliary PR #139 merged; primary PR #102 merged as `5537850845700a0f37004aa3c2fbc0313f154297`, shared tree `6302ef4acc324626fd27929c2e20bf114a4f17bd`.
Protected signing run 46397491540 SUCCESS, artifact 15369785765, archive digest a7911fed6960cd1c38504ddf8fe68b0ae58cdf11d3dfffb81c2abc500af842fe. Signed-build log 10:16:27Z: original signer, package vn.erpdistribution.erp_distribution, code 12, version 0.12.0 verified.
Stage run 46398475944 SUCCESS, job 141778454447: ERP_ANDROID_STAGE_PROVENANCE_PASS and ERP_ANDROID_R2_READBACK_PASS confirm key releases/12/erp-12.apk, size 66523826, SHA256 240fcc5adfe40d4caac50cfeaf1e78b308847785cc10e246d0f73a7c5f7957c7, source c96bf9a24a4ddb381a0a8cfd348f40df0e995f04. Original signer 545d17fc51c8d24de4d73cb84ff7c3953f79c7d14efc7ada29b7075110d0c028. No latest.json mutation.

## Compatibility only

Extend existing exact Worker allowlist to v12 while keeping v1-v11, HEAD/GET/resume, strict identity, and read-only semantics. Keep old v11 regression coverage, update the unknown-version test to 13 and add v12 coverage. The existing authenticated PRIMARY_OWNER canary selects actual v12 when global pointer is 9, 10 or 11; every ordinary valid account retains published release and receives v12 when approved global pointer is v12. No change to RBAC, ticket binding, inventory/AR or schema. No signed APK rebuild: app/native source unchanged.

After exact-head 7/7 CI and Codex CLEAN: merge/sync and manually deploy exact download Worker Production, full GET SHA256/size, HEAD and Range readback, verify old releases/latest unchanged. Deploy backend metadata in existing Codespaces target only, with readback; do not repeat migration 0032. Vercel ORDER-UX deployment is separate; no web rebuild required for this metadata-only slice. Under ANDROID_RELEASE_SOP, do not activate latest.json until real pre-promotion Android device UAT and owner publisher approvals for these exact bytes. Global activation requires protected CAS/readback, then real admin + ordinary-account update UAT. No fabricated approval or UAT. No Preview.
