# Packaging2027

Ứng dụng tồn kho bao bì cá nhân, Next.js + TypeScript + Supabase. Độc lập với Gift2027.

## Bảo mật
Không có đăng nhập riêng trong ứng dụng. Bắt buộc bật Vercel Authentication cho ALL deployments, kể cả production và preview. Không chia sẻ bypass links, không tắt deployment protection. Server API gọi RPC qua khóa riêng PACKAGING_SERVER_TOKEN; không cấp quyền ghi trực tiếp cho anon. Không commit khóa, không thêm NEXT_PUBLIC_ vào tên khóa.

## Chạy
npm install
npm run dev
Cấu hình biến môi trường theo .env.example (khóa server phải khớp hash trong private.app_access). Database production đã có schema và các migration cũ; không chạy lại migration đã áp dụng. File supabase/single_user_private_api.sql là migration bổ sung, cần schema lõi hiện hữu.

Để bật quản lý vị trí kho và phân loại kệ/pallet ngoài đất, chạy `supabase/warehouse_sheet_cells.sql` rồi `supabase/warehouse_rack_floor_types.sql` theo thứ tự trong Supabase SQL Editor. Chọn K1–K4, sau đó chọn bay (ví dụ K1-01) để quản lý ba tầng, mỗi tầng có một vị trí pallet cố định và tối đa một mã hàng, cùng tối đa năm pallet phía trước. Migration di chuyển vị trí pallet ngoài đất cũ về bay đầu tiên tương ứng, giữ nguyên các mã hàng. Nếu đã chạy `warehouse_rack_floor_types.sql` trước đây, chạy lại file sau khi cập nhật để áp dụng giới hạn một mã hàng mỗi tầng.

## Dữ liệu
40 mã cha thực tế đã được nhập (120 mã con, 3 biến thể logo mỗi mã). Khai báo biến thể và tồn đầu theo kiểm đếm. Đồng bộ qua API mỗi 15 giây và khi quay lại app. Chưa có đồng bộ Sheets tự động hoặc phục hồi JSON/reset mẫu. PWA online-only. Phân loại sản phẩm gồm Hộp & khay, Túi và Khay định vị (đơn vị Khay). Mã khay định vị có thể lưu ảnh tham chiếu WebP nén tối đa 120 KB trong schema private; ảnh được đưa vào sao lưu tự động và JSON. Mỗi bay K1–K4 có ba vị trí tầng cố định (mỗi vị trí chứa tối đa một mã hàng) cùng tối đa năm pallet phía trước; mỗi pallet phía trước có thể gán nhiều mã hàng. Dữ liệu vị trí được lưu riêng, không thay đổi tồn kho, và được đưa vào bản sao lưu tự động/JSON.
