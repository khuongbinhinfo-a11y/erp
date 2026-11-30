# ERP Android v10 (0.10.0) — protected release gate

> **CHUẨN MỚI 30/11/2026 — áp dụng trước mọi nội dung dưới đây:** [ANDROID_RELEASE_SOP.md](ANDROID_RELEASE_SOP.md) bắt buộc **Production only, không Preview**. Phần kỹ thuật v10 phía dưới ghi lại gate signing/UAT và không chứng minh đã kích hoạt OTA. **Đã có APK v10/R2 hoặc PRIMARY_OWNER thử được chưa phải hoàn tất:** trước khi báo DONE phải có latest.json Production v10 read-back, backend/Worker đồng bộ, tài khoản nhân viên hợp lệ và quản trị đều được cập nhật/cài đè trực tiếp trong app trên máy Android thật, giữ phiên/dữ liệu. Không đẩy việc tải APK, thử bản lỗi, hay nhắc latest.json sang owner. Khi publisher yêu cầu bằng chứng UAT thật và approval, phải tuân thủ, không giả/bypass; nếu không đủ capability thì báo BLOCKED chính xác, không gọi DONE.


## Exact source and signed build
- Source: repo phụ `khuongbinhinfo-a11y/erp` main **after** CI 7/7 + Codex CLEAN and authorized merge. The resulting SHA is selected at release time; never hardcode a guessed SHA.
- Merge commit must contain `[erp-apk-v10]` to let the existing signed workflow auto-build **code 10 / name 0.10.0** from that exact main SHA; manual dispatch remains available.
- Protected `android-release` environment uses the original ERP signer only; validate PKCS12 digest, cert fingerprint, APK package/version, SHA-256 and AAB.
- New `erp-android-v10-stage.yml` accepts only a successful signed `workflow_run` and checks main SHA, seven green CI jobs, artifact checksums, signer, package and version before upload.
- The isolated v10 OIDC Worker accepts protected GitHub identity matching repository, repository IDs, workflow_ref and audience; uses conditional immutable R2 put + full APK readback at `releases/10/erp-10.apk`. Staging **must not** update `releases/latest.json`.

## Activation after staging
- Record signed build run, staging run, exact source SHA, APK bytes/SHA-256, signer and readback in issue #46.
- Update the public `erp-android-download` Worker allowlist **only with actual signed v10 hash, size and source** after immutable R2 artifact readback; include GET/HEAD/Range regression tests and verify live Worker binding.
- Enforce owner release approval and Android device UAT (in-app version check, ticket, SHA, package/signature, install upgrade retaining session and offline drafts). Do **not** claim device PASS without evidence.
- Only after **documented Android device UAT PASS**, owner release approval and signed R2 artifact verification, publish immutable `releases/10/manifest.json` and atomically CAS `releases/latest.json` from v9 to v10 via protected publisher with complete readback. **No owner override or simulated UAT can bypass the device UAT gate; fail closed otherwise.**
- Verify backend release SHA and live /health, then authenticated Android /v1/app/releases/latest, /ticket and /download Range; no backend migration or deploy is needed solely because OTA pointer changes.

## Bằng chứng bắt buộc trước khi bật `latest.json` (v10)

Publisher giờ **fail-closed** với v10+: không chấp nhận URL UAT tự do. Hai URL phải là **hai comment khác nhau** trên [issue #46](https://github.com/khuongbinhinfo-a11y/erp/issues/46), do đúng owner GitHub `gustavjung24-ops` (ID `269748777`) đăng sau khi thực sự kiểm tra trên Android. Workflow đọc lại tác giả/nội dung qua GitHub API; mã kiểm đúng SHA của source, SHA-256 APK, versionCode và versionName. Agent không được tự tạo chữ ký UAT thay owner.

**Comment duyệt phát hành** (thay placeholder bằng giá trị từ signed-run/R2 readback):

```text
ERP_ANDROID_V10_OWNER_APPROVAL
sourceSha=<40-hex-source-sha>
apkSha256=<64-hex-apk-sha256>
versionCode=10
versionName=0.10.0
```

**Comment nghiệm thu trên điện thoại thật** chỉ sau khi người kiểm thử đã chạy đủ các thao tác cài đè, giữ phiên và dữ liệu offline:

```text
ERP_ANDROID_V10_DEVICE_UAT_PASS
sourceSha=<40-hex-source-sha>
apkSha256=<64-hex-apk-sha256>
versionCode=10
versionName=0.10.0
deviceModel=<tên điện thoại thật>
androidVersion=<phiên bản Android>
inAppUpdate=PASS
apkInstall=PASS
sessionRetained=PASS
draftsRetained=PASS
```

Chưa có **UAT thực tế** thì không đăng mẫu PASS, không chuyển `latest.json`. Sau khi có cả hai comment owner, chạy protected publisher với URL cụ thể của từng comment; publisher xác minh tác giả và nội dung trước bất kỳ ghi R2 nào. Signed-build tự động có event `workflow_run`, publisher chấp nhận event này với điều kiện SHA nguồn thuộc lịch sử main và toàn bộ Flutter app/native source trùng commit phát hành.
