# ERP — SOP phát hành Production và cập nhật Android OTA (bắt buộc)

**Hiệu lực:** Quyết định owner 30/11/2026. Áp dụng mọi lô và chat tiếp theo. [MASTER_PLAN.md](MASTER_PLAN.md) mục 7 là nguồn điều hành; SOP này khóa điều kiện hoàn thành triển khai/OTA, không thay thế bất biến an toàn dữ liệu.

## 1. Production ONLY — tuyệt đối không Preview

- CẤM tạo/deploy/phát hành/gửi owner bản Preview, preview URL, preview deployment, demo build hoặc preview environment trên Vercel, Prisma Compute, Cloudflare Worker/R2, Android, Windows, PWA. Mọi thay đổi được phép phát hành đều dùng đúng **Production project/installation/domain** đã read-back. Không tự lập preview DB, preview environment hay auto deploy. Môi trường Production chỉ được thay đổi theo đúng thẩm quyền, không vượt quyền phê duyệt.
- Branch/PR, Codex review, CI và test build là **kiểm thử mã**, không phải deploy Preview: vẫn bắt buộc. Lưu immutable APK vào bucket Production chưa phải phát hành OTA nếu con trỏ latest.json chưa chuyển. Không biến bước lưu artifact thành preview app cho owner.
- Web: agent deploy Vercel thủ công target Production khi có thay đổi web; auto deploy OFF. Backend/migration: Codespaces đúng SHA/target theo quyết định owner; migration Production luôn cần backup/restore rehearsal và phê duyệt riêng. Worker/R2: dùng đúng bucket/Worker Production đã xác minh. Docs-only không deploy/migrate.
- Quy trình không đổi: repo phụ khuongbinhinfo-a11y/erp branch agent/task → PR → required CI PASS và Codex CLEAN trên SHA cuối → owner cho phép merge → merge/read-back → sync scope và đối chiếu Git blob/tree sang repo chính gustavjung24-ops/ERP. Repo chính thiếu quota không được bịa CI PASS.

## 2. Mỗi yêu cầu phát hành Android là MỘT release hoàn chỉnh

**DONE = mã nguồn đúng + signed APK + R2 immutable + backend/Worker Production tương thích + latest.json đã kích hoạt + người dùng cập nhật/cài thành công ngay trong ứng dụng trên Android thật.** Không tách “APK đã lên R2” và “latest.json” thành hai việc để owner phải nhắc. Mỗi bước do agent thực hiện/điều phối đến kết quả, không bắt owner đi lấy APK, mở GitHub hay tự debug lỗi phân phối.

### Checklist bắt buộc theo thứ tự

1. **Baseline:** read-back hai repo main SHA, PR/CI/Codex, backend Production health/release/ready, Worker/bucket/domain, manifest latest hiện hành, phiên bản APK đang cài và yêu cầu phiên bản mới. Kiểm tương thích code app cũ ↔ backend/Worker mới trước khi public OTA.
2. **Ký APK:** build release APK (và AAB khi cần) từ exact reviewed SHA, versionCode tăng, versionName đúng; kiểm package ID ERP, original keystore/signer fingerprint, apksigner, checksum SHA-256, size và source SHA. CẤM đổi tên bản cũ thành v mới, debug/unsigned APK, thay signer hoặc chỉ sửa JSON.
3. **R2/Worker Production:** tự upload immutable APK theo version vào bucket riêng; đọc lại **toàn bộ file** từ R2 để kiểm hash/size/signer/package/version/source. Worker production cho phép đúng đường tải, GET/HEAD/Range, Content-Length/Content-Range và metadata chính xác; test HTTP thật từ đường mạng mà Android dùng. **Có object trên dashboard hoặc link APK không có nghĩa là đã tải được hay đã release.**
4. **Backend Production:** chỉ khi backend đổi thì build lại bundle từ đúng SHA và deploy qua Codespaces vào đúng Compute target; đọc lại releaseSha + live/ready. Smoke API có đăng nhập: /v1/app/releases/latest → /ticket → /download bằng GET/Range; kiểm 200/206, quyền installation, ticket, hash/size. Bất kỳ RELEASE_UNAVAILABLE/INVALID, 401/403 ngoài dự kiến, Worker chưa bật hoặc domain sai đều BLOCK, không tiếp tục. Nếu backend không thay đổi thì không deploy lại.
5. **UAT end-to-end không đẩy sang owner:** agent/đơn vị triển khai chủ động bố trí **thiết bị Android thật**, từ app phiên bản cũ đã cài, tối thiểu 2 tài khoản hợp lệ (quản trị và nhân viên), thực hiện **Cập nhật ứng dụng → Kiểm tra → Tải → Kiểm hash/signer → Cài đè → Mở lại**. Test giữ session, đơn đang nhập, dữ liệu offline; mất mạng/resume, cancel/retry, ticket hết hạn, từ chối quyền installer, thiếu dung lượng, sai hash/cert/package và đổi tài khoản. Android vẫn cần người dùng xác nhận cài theo OS, không silent install. **CI, mô phỏng, link R2 không thay thế bằng chứng UAT máy thật.**
6. **Duyệt/kích hoạt manifest:** chỉ khi signed artifact/R2/Worker/backend/UAT thật PASS và **owner duyệt release theo publisher đang có**, ghi immutable version manifest; cập nhật releases/latest.json **sau cùng**, có CAS/ETag hoặc tương đương, đọc lại. Cấm bypass phê duyệt/bằng chứng UAT bằng ghi tay hoặc giả comment PASS. Nếu không có thiết bị/capability/phê duyệt, giữ manifest cũ và báo BLOCKED rõ ràng, không nhận DONE.
7. **Smoke SAU kích hoạt:** đối soát manifest v mới từ R2, Worker và API Production; versionCode/name, package, signer, SHA-256, size, sourceSha, objectKey phải trùng artifact. Kiểm **cả tài khoản quản trị lẫn nhân viên hợp lệ** thấy bản mới và tải/cài qua ngay trong app; GET/HEAD/Range và ticket vẫn chạy, phiên/dữ liệu được giữ. App còn báo “đã mới nhất” trên bản cũ, không tải/cài được hoặc latest.json vẫn phiên bản cũ => **RELEASE FAIL**, phải sửa, kiểm lại, không báo đã hoàn thành.

### Chính sách quyền và xử lý lỗi

- **Bản cập nhật chính thức dành cho tất cả tài khoản đăng nhập hợp lệ của installation**, không khóa ở PRIMARY_OWNER. RBAC bảo vệ tenant/session, không lấy role quản trị làm điều kiện tải bản phát hành. Owner-only canary v10 chỉ là bước tạm thời để thử; **không được xem là DONE và phải loại bỏ cản trở này trước khi phát hành toàn bộ**.
- Không báo “100%” dựa vào PR/CI xanh, Worker deployed, artifact R2, một đường link APK, backend READY hoặc latest.json chỉ sửa trên giấy. Bằng chứng live end-to-end của đúng version là điều kiện cuối.
- Lỗi: dừng promotion, giữ signed version cũ và dữ liệu, không xóa/ghi đè; nếu pointer đã kích hoạt mà lỗi thì rollback manifest theo quyết định owner và đối soát, tuyệt đối không tự thay đổi DB/migrations. Ghi reproduction, root cause ở app/backend/R2/Worker/manifest, fix/regression và smoke lại. Không đẩy thao tác kỹ thuật hoặc trách nhiệm nhắc lại cho owner.

## 3. Báo cáo và handoff bắt buộc

Một dòng có trạng thái thật: TASK | BASELINE SHA | CI/CODEX | PR/MERGE/SYNC | PRODUCTION DEPLOY | APK VERSION/CERT/SHA/SIZE | R2 READBACK | latest.json | IN-APP OTA admin+staff | DEVICE UAT | BLOCKERS. Gắn run/PR/SHA/bằng chứng; mỗi mục ghi ĐÃ XÁC MINH / CHƯA XÁC MINH / BỊ BÁC BỎ. Không viết “DONE”, “đã phát hành”, “cập nhật được” nếu không có chứng cứ từ thiết bị thật trên Production. Không chia release thành các kết quả rời khiến owner phải hỏi lại APK, R2 hay latest.json.

**Tham chiếu:** [QA_MATRIX.md](QA_MATRIX.md), [ANDROID_V10_RELEASE.md](ANDROID_V10_RELEASE.md), [issue #46](https://github.com/khuongbinhinfo-a11y/erp/issues/46).
