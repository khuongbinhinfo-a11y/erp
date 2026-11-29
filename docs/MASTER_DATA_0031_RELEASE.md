# Master Data Lifecycle 0031 — release gate (PR #128)
Baseline: 0030 must already be the latest applied database migration. This is **one** application batch covering Company/branch/warehouse, locations, lot expiry corrections, vehicles and unit conversions.

## Gates (do not conflate with CI)
- Merge only after exact-head 7/7 CI PASS, Codex review CLEAN and owner authorization. Synchronize **reviewed** main to primary repo; verify primary SHA.
- Production `0031_master_data_lifecycle.sql` is additive. No direct SQL. Require approved target `erp-backend / ERP-DB`, current checksum history exactly 30, isolation/row checks, durable encrypted pre-0031 backup, S3 readback, decrypt and isolated PostgreSQL 17 restore, schema and business row reconciliation, separate owner approval.
- Codespaces-only operator: `cd backend && npm run db:migrate:md:codespaces -- --check` is read-only, after main SHA is approved and target attested. `--apply` requires **additional** explicit approval, target env and secure backup/restore credentials. Never paste credentials into chat.
- Exact script: `backend/scripts/md-0031-codespaces-migration.mjs`. It refuses a different GitHub actor, repo, branch, commit or migration set; it refuses any 0032 migration and disallows production writes without an exact approval marker and verified backup/restore.
- Post-apply check: all 31 checksums, 0031 journal table, 11 additive columns, 4 enabled lifecycle triggers; canonical lot journal must preserve old facts, no inventory/AR/AP rewrite.
- Backend deployment from Codespaces and manual Vercel Production release only after migration/deploy approvals, exact SHA and separate smoke checks. Signed Android/R2 latest.json only after release UAT and hash/readback verification.

## Chẩn đoán lỗi `--check` (chỉ đọc)
- `--check` không yêu cầu backend maintenance, không backup, không apply migration.
- Khi lỗi, operator chỉ in `ERP_MD_ERROR_MODE` và `PHASE` và SQLSTATE đã làm sạch, tuyệt đối không in lỗi driver thô, URL, tokens hoặc dữ liệu khách hàng.
- Tài khoản owner phải phê duyệt riêng khi chuyển sang `--apply`; maintenance, backup mã hóa bền vững, restore rehearsal, reconciliation vẫn bắt buộc.

## SQLSTATE 42883 khi `--check` tại READ_ONLY_BUSINESS_SIGNATURE (29/11/2026)
- Đã đối chứng trên ERP-DB bằng một hàng dữ liệu tổng hợp: `to_jsonb(x) - ARRAY['revision']::text` có kiểu `jsonb`, không phù hợp với `hashtextextended(text,bigint)`.
- Sửa operator: bắt buộc `(to_jsonb(x) - ARRAY['revision'])::text` trước khi đưa vào hàm hash; áp dụng cho cả hai phép đối soát XOR/SUM và toàn bộ các bảng có cột metadata mới.
- Chỉ thay đổi toán tử đối soát **read-only**, không sửa SQL migration 0031 và không bỏ bớt chữ ký đối chiếu business rows.
