# Packaging2027

Ứng dụng tồn kho bao bì cá nhân, Next.js + TypeScript + Supabase. Độc lập với Gift2027.

## Bảo mật
Ứng dụng không có đăng nhập. Chỉ khởi chạy riêng trong môi trường của người dùng. API nghiệp vụ dùng Supabase publishable key; API ảnh dùng `SUPABASE_SERVICE_ROLE_KEY` chỉ ở server để tải lên và đọc bucket riêng tư. Không đặt khóa này trong biến `NEXT_PUBLIC_*` hoặc đưa vào mã frontend. Các RPC nghiệp vụ là điểm ghi duy nhất; trigger private.adjust_balance() chặn ghi số dư trực tiếp và kiểm tra tồn trước khi cập nhật.

## Chạy
npm install
npm run dev
Cấu hình biến môi trường theo .env.example, bao gồm service role key chỉ ở server. Ứng dụng không yêu cầu đăng nhập. Database production đã có schema và các migration cũ; chạy `supabase/remove_packaging_server_token.sql` một lần để vô hiệu hóa cơ chế token cũ và mở RPC nghiệp vụ không token, sau đó chạy `supabase/product_image_storage.sql` để tạo bucket ảnh riêng tư và RPC metadata. Cấu hình `SUPABASE_SERVICE_ROLE_KEY` trong môi trường chạy ứng dụng (ví dụ Vercel Environment Variables). Các file SQL migration cũ chỉ mang tính lịch sử và không chạy lại sau khi migration mới được áp dụng.


## Dữ liệu
40 mã cha thực tế đã được nhập (120 mã con, 3 biến thể logo mỗi mã). Khai báo biến thể và tồn đầu theo kiểm đếm. Đồng bộ qua API mỗi 15 giây và khi quay lại app. Chưa có đồng bộ Sheets tự động hoặc phục hồi JSON/reset mẫu. PWA online-only. Phân loại sản phẩm gồm Hộp & khay, Túi và Khay định vị (đơn vị Khay). Ảnh gốc khay định vị được nén WebP tối đa 4 MB (ảnh đầu vào tối đa 10 MB) và lưu trong Supabase Storage bucket riêng tư; ảnh xem trước WebP tối đa 120 KB vẫn nằm trong schema private để tương thích ảnh cũ và được đưa vào sao lưu tự động/JSON. Ảnh cũ trong database tiếp tục hiển thị cho đến khi được thay bằng ảnh mới. Mỗi bay K1–K4 có ba vị trí tầng cố định (mỗi vị trí chứa tối đa một mã hàng) cùng tối đa năm pallet phía trước; mỗi pallet phía trước có thể gán nhiều mã hàng. Dữ liệu vị trí được lưu riêng, không thay đổi tồn kho, và được đưa vào bản sao lưu tự động/JSON.
