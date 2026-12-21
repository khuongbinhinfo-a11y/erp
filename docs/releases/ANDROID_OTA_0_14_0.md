# Android OTA v14 (0.14.0) — phát hành Production

- Chủ dự án yêu cầu phát hành bản cập nhật APK sau T6-B4 (POS hoàn hàng từng phần).
- Baseline: Prisma ERP-DB migration 0033; backend và frontend T6-B4 đã được triển khai từ main SHA `4a6d122260b4e80d02bcf9ee3d674d8730823b44`.
- Trước khi phát hành: R2 `releases/latest.json` versionCode 13 / versionName 0.13.0.
- Bản kế tiếp: versionCode 14 / versionName 0.14.0, package `vn.erpdistribution.erp_distribution`, sử dụng đúng signing key ERP hiện hành.
- Quy trình Production only: exact SHA + CI, ký APK/AAB, upload immutable R2, readback hash và signer, kích hoạt latest.json cùng release, smoke authenticated admin + staff.
- Không đưa preview. Kiểm thử cập nhật trên Android thật của admin và nhân viên là bước độc lập; không nhận PASS khi chưa có bằng chứng.

Tài liệu này chỉ ghi nhận ý định phát hành; không phải bằng chứng đã ký hay phát hành.