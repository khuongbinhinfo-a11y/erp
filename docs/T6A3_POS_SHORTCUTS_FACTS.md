# T6-A3 — Phím tắt, giá và tồn trước khi thêm hàng

Baseline 30/11/2026: phụ `5649c9e187331a7381fd235ea118a55bd56bab40`, chính `7526d4705c2f6e5b68f4ca48ddb06a5e9aead21d`, tree `b2f865d88ef0bbd3f1100a9da58b26312f776a1d`. T6-A2 #142 / #105 đã merge. Trạng thái triển khai không suy từ mã nguồn.

## Ma trận audit → thay đổi

| Nguồn baseline | Quyết định / lý do | Kiểm tra hồi quy |
|---|---|---|
| `retail_pos_workspace.dart:938–1017` chỉ hiện giá sau khi thêm vào giỏ, không có tồn khả dụng trước khi chọn | CONSOLIDATE: `PosSkuFacts` trong grid và kết quả tìm mobile. Giữ ảnh desktop lớn, mobile không tải ảnh. | Test trước khi thêm hàng, desktop/mobile 320–1100px; giữ test ảnh lớn T6-A2 |
| `identity_client.dart` salesSkuPrice; `r1_catalog_http.ts:471–487`; `r1_pricing.ts` resolveR1Price | KEEP: resolver server với khách/bảng giá/SKU/quantity=1. Không tính giá/khuyến mãi riêng. Kiểm ID, đơn vị, hệ số, tiền tệ; loại bỏ signature khỏi model tham khảo. | Sai customer/SKU/list, số Decimal lớn, lỗi API, cache hết hạn |
| `inventory_http.ts` stock-scopes; `direct_stock_issue.ts` stockScopes; `inventory.ts` balance | KEEP: tồn khả dụng từ ledger, đúng installation/branch/warehouse/product. Không dùng trang balances đầu tiên để suy thiếu sản phẩm = 0. | Quyền sai kho không gửi request; zero thật khác unavailable; chia hệ số bằng BigInt, làm tròn được đánh dấu ≈ |
| POS chưa có phím tắt | MISSING → F2 tìm hàng, F4 giỏ mới, F6 làm mới, F8 mở thanh toán. Callback dùng cùng guard với touch và chỉ chạy trên route hiện hành; không nhận key repeat; không bind Enter. | Enter/quét không thanh toán, route bị che, giỏ trống, xác nhận đang mở, nhấn giữ F4 không tạo nhiều giỏ |
| A1/A2 quote/checkout/recovery/register/ledger | KEEP: nguyên cơ chế xác nhận giá toàn giỏ, Idempotency-Key/body, CAS và recovery. Giá/tồn danh mục không bao giờ cho phép thu tiền hay giữ hàng. | Toàn bộ regression hiện hành; test mới không gọi checkout khi chỉ xem/nhấn phím mở hộp thoại |

## Giới hạn và tính mới của dữ liệu

- Reader chỉ nằm trong RAM, một ngữ cảnh xác thực; tối đa 4 request đồng thời, tối đa 128 mục/yêu cầu chờ. Deduplicate giá theo SKU và tồn theo product. Không lưu token, giá tham khảo hoặc tồn vào database/offline cart/log.
- Snapshot tối đa 30 giây và không vượt thời hạn session; khi hết hạn UI bỏ số cũ và yêu cầu làm mới. Snapshot không hứa giữ tồn hoặc giá tại thời điểm thanh toán.
- Đổi tài khoản/quyền/kho/khách/bảng giá/giỏ hoặc bấm làm mới sẽ hủy reader cũ; callback trả muộn không được ghi vào UI mới. Sau đối soát checkout/hoàn hàng làm mới số liệu.
- Thiếu kết nối/quyền/cấu hình/giá → ghi chưa xác minh, không điền giá 0 hoặc tồn 0. Tồn vẫn có thể hiện theo **ĐVT gốc** khi chưa xác minh được hệ số SKU; không gán đơn vị bán cho tồn cơ sở.
- Giá thẻ là cho **1 đơn vị bán** theo resolver; giá bậc thang, tổng/chiết khấu vẫn được server báo lại khi thêm/thay đổi số lượng giỏ.
- Giữ giới hạn duyệt danh mục 100 SKU hiện hành; không tuyên bố hoàn thiện phân trang toàn danh mục/khách hàng trong lô này. Không thêm nghiệp vụ T6-B trả từng phần/đổi hàng.

## Gate và nghiệm thu

Chạy analyze, toàn bộ Flutter tests, Web/Android/Windows builds và 7 CI required; Codex exact HEAD sạch trước merge/sync. Máy thật cần thử F2/F4/F6/F8, đầu đọc barcode Enter liên tiếp, đổi khách/bảng giá/kho, mất mạng, tồn 0/âm, nhiều ĐVT, dữ liệu đang nhập, hai cửa sổ và ca bán. Đây là checklist cần chạy, không phải UAT PASS.

Không thay backend, PostgreSQL migration hay API contract. Không deploy Preview. Vercel/APK Production theo SOP sau gate, không coi CI là UAT. OTA v12 `latest.json` toàn bộ người dùng chưa có read-back hoàn tất ở baseline; lô này không sửa publisher, không bypass approval hoặc giả UAT.
