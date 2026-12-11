# Packaging2027

Ứng dụng tồn kho bao bì cá nhân, Next.js + TypeScript + Supabase. Độc lập với Gift2027.

## Bảo mật
Ứng dụng không có đăng nhập. Chỉ khởi chạy riêng trong môi trường của người dùng. API Next.js dùng Supabase publishable key, không lưu khóa server bí mật hoặc PACKAGING_SERVER_TOKEN. Các RPC nghiệp vụ là điểm ghi duy nhất; trigger private.adjust_balance() chặn ghi số dư trực tiếp và kiểm tra tồn trước khi cập nhật.

## Chạy
npm install
npm run dev
Cấu hình biến môi trường theo .env.example. Ứng dụng không yêu cầu đăng nhập. Database production đã có schema và các migration cũ; chạy `supabase/remove_packaging_server_token.sql` một lần để vô hiệu hóa cơ chế token cũ và mở RPC nghiệp vụ không token. Các file SQL migration cũ chỉ mang tính lịch sử và không chạy lại sau khi migration mới được áp dụng.


## Dữ liệu
40 mã cha thực tế đã được nhập (120 mã con, 3 biến thể logo mỗi mã). Khai báo biến thể và tồn đầu theo kiểm đếm. Đồng bộ qua API mỗi 15 giây và khi quay lại app. Chưa có đồng bộ Sheets tự động hoặc phục hồi JSON/reset mẫu. PWA online-only. Phân loại sản phẩm gồm Hộp & khay, Túi và Khay định vị (đơn vị Khay). Mã khay định vị có thể lưu ảnh tham chiếu WebP nén tối đa 120 KB trong schema private; ảnh được đưa vào sao lưu tự động và JSON. Mỗi bay K1–K4 có ba vị trí tầng cố định (mỗi vị trí chứa tối đa một mã hàng) cùng tối đa năm pallet phía trước; mỗi pallet phía trước có thể gán nhiều mã hàng. Dữ liệu vị trí được lưu riêng, không thay đổi tồn kho, và được đưa vào bản sao lưu tự động/JSON.
