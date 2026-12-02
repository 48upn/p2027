# Packaging2027

Ứng dụng tồn kho bao bì cá nhân, Next.js + TypeScript + Supabase. Độc lập với Gift2027.

## Bảo mật
Không có đăng nhập riêng trong ứng dụng. Bắt buộc bật Vercel Authentication cho ALL deployments, kể cả production và preview. Không chia sẻ bypass links, không tắt deployment protection. Server API gọi RPC qua khóa riêng PACKAGING_SERVER_TOKEN; không cấp quyền ghi trực tiếp cho anon. Không commit khóa, không thêm NEXT_PUBLIC_ vào tên khóa.

## Chạy
npm install
npm run dev
Cấu hình biến môi trường theo .env.example (khóa server phải khớp hash trong private.app_access). Database production đã có schema và migration; không chạy lại migration trên production. File supabase/single_user_private_api.sql là migration bổ sung, cần schema lõi hiện hữu.

## Dữ liệu
7 mã cha thực tế đã được nhập. Khai báo biến thể và tồn đầu theo kiểm đếm. Đồng bộ qua API mỗi 15 giây và khi quay lại app. Chưa có đồng bộ Sheets tự động hoặc phục hồi JSON/reset mẫu. PWA online-only. Vị trí kho K1–K4 có thể chỉnh sửa theo từng ô/tầng; mỗi ô chứa nhiều pallet, mỗi pallet chứa nhiều mã hàng. Dữ liệu vị trí được lưu riêng, không thay đổi tồn kho, và được đưa vào bản sao lưu tự động/JSON.
