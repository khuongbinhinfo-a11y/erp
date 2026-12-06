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
5. **Owner duyệt một lệnh duy nhất (quyết định 06/12/2026):** ràng buộc signed run ID, SHA256 APK và exact backend live SHA. Pipeline tự dùng APK đã stage hoặc upload đúng signed artifact còn lưu, kiểm full readback, signer/package/version/source, HTTP Range và authenticated admin/staff pre-smoke. Không cần UAT canary hay comment UAT trước activation; không giả bằng chứng.
6. **Kích hoạt ngay trong cùng job:** khi các gate kỹ thuật và approval PASS, ghi immutable version manifest gồm approval, signedRunId, backendSha, deviceUat=PENDING_POST_RELEASE; CAS releases/latest.json cuối cùng và GET readback. Không tạo thêm yêu cầu duyệt JSON. Thiếu gate kỹ thuật => dừng trước CAS; lỗi sau CAS => RELEASE FAIL, xử lý theo chính sách owner, không tự rollback.
7. **Smoke SAU kích hoạt — gate DONE cuối:** đối soát manifest v mới từ R2, Worker và API Production; versionCode/name, package, signer, SHA-256, size, sourceSha, objectKey phải trùng artifact. **Bắt buộc thử trên Android thật với tài khoản nhân viên hợp lệ và quản trị viên**: cả hai thấy bản mới, xin ticket, tải/cài đè ngay trong ứng dụng qua GET/HEAD/Range, mở lại và còn phiên/dữ liệu. Nếu nhân viên chưa nhận v mới, app cũ báo “đã mới nhất”, không tải/cài được hoặc latest.json vẫn cũ thì **RELEASE FAIL, KHÔNG DONE**; ghi blocker, khoanh phạm vi, sửa và kiểm lại hoặc rollback pointer theo phê duyệt owner (không tự hoàn tác). Việc kiểm staff sau promotion là bắt buộc, không được coi chữ ký/CI/smoke là thay thế.

### Chính sách quyền và xử lý lỗi

- **Bản cập nhật chính thức dành cho tất cả tài khoản đăng nhập hợp lệ của installation**, không khóa ở PRIMARY_OWNER. RBAC bảo vệ tenant/session, không lấy role quản trị làm điều kiện tải bản phát hành. Owner-only canary v10 chỉ là bước tạm thời để thử; **không được xem là DONE và phải loại bỏ cản trở này trước khi phát hành toàn bộ**.
- Không báo “100%” dựa vào PR/CI xanh, Worker deployed, artifact R2, một đường link APK, backend READY hoặc latest.json chỉ sửa trên giấy. Bằng chứng live end-to-end của đúng version là điều kiện cuối.
- Lỗi: dừng promotion, giữ signed version cũ và dữ liệu, không xóa/ghi đè; nếu pointer đã kích hoạt mà lỗi thì rollback manifest theo quyết định owner và đối soát, tuyệt đối không tự thay đổi DB/migrations. Ghi reproduction, root cause ở app/backend/R2/Worker/manifest, fix/regression và smoke lại. Không đẩy thao tác kỹ thuật hoặc trách nhiệm nhắc lại cho owner.

## 3. Báo cáo và handoff bắt buộc

Một dòng có trạng thái thật: TASK | BASELINE SHA | CI/CODEX | PR/MERGE/SYNC | PRODUCTION DEPLOY | APK VERSION/CERT/SHA/SIZE | R2 READBACK | latest.json | IN-APP OTA admin+staff | DEVICE UAT | BLOCKERS. Gắn run/PR/SHA/bằng chứng; mỗi mục ghi ĐÃ XÁC MINH / CHƯA XÁC MINH / BỊ BÁC BỎ. Không viết “DONE”, “đã phát hành”, “cập nhật được” nếu không có chứng cứ từ thiết bị thật trên Production. Không chia release thành các kết quả rời khiến owner phải hỏi lại APK, R2 hay latest.json.

**Tham chiếu:** [QA_MATRIX.md](QA_MATRIX.md), [ANDROID_V10_RELEASE.md](ANDROID_V10_RELEASE.md), [issue #46](https://github.com/khuongbinhinfo-a11y/erp/issues/46).

## 4. Một lệnh phát hành thống nhất APK + manifest (từ v11)

Owner decision 06/12/2026 thay quy định pre-activation device UAT: CI xanh → Codex sạch → merge phụ → đồng bộ main chính → ký APK → upload/readback → kiểm API xác thực → tự chuyển latest.json → smoke → UAT máy thật admin + staff. Không tái sử dụng code, keystore, secrets hoặc dữ liệu Tân Đô.

Agent gửi đúng một lệnh owner-approved `/erp-android-publish SIGNED_RUN_ID APK_SHA256 LIVE_BACKEND_SHA` trên issue #46 repo phụ. Không cần UAT_COMMENT_ID. Workflow protected `android-r2-publish` đọc lại owner command, signed run/source CI, exact APK digest và backend SHA; nếu APK đã có thì không build/upload lại; nếu chưa có thì tải đúng artifact signed của run đó, xác minh và immutable upload bằng cùng OIDC publisher, full readback trước CAS. Stage token cũ không được promote. Worker history ghi pending UAT, không ghi PASS giả. Retry đúng workflow/approval cũ, không gửi lệnh trùng sau timeout chưa readback.

- Hai tài khoản Production riêng admin + nhân viên thường: protected environment `ERP_BOOTSTRAP_ADMIN_PASSWORD`, `ERP_ANDROID_SMOKE_STAFF_LOGIN`, `ERP_ANDROID_SMOKE_STAFF_PASSWORD`. Pre-CAS admin thấy candidate hoặc current hợp lệ, staff phải thấy current; sau CAS cả hai phải thấy đúng candidate, lấy ticket, tải range đối chiếu APK; revoke session, không log credentials/ticket. Thiếu secrets/sai quyền => BLOCK trước CAS. Không hỏi owner gửi bí mật qua chat. Không dùng UAT để thay smoke.
- Chỉ một đường phát hành Production: workflow issue-comment OIDC; CLI/dispatch publisher cũ vẫn disabled. Không sửa tay latest. Sau CAS smoke lỗi: RELEASE FAIL, giữ evidence, không tự rollback.
- Repo phụ merge trước rồi sync main chính đúng tree, fast-forward có khóa SHA cũ; không đồng bộ nhánh/PR đang phát triển sang repo chính. Không force push.
