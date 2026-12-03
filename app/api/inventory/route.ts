import {NextRequest,NextResponse} from 'next/server';
import {createClient} from '@supabase/supabase-js';
export const dynamic='force-dynamic';
export const runtime='nodejs';
export const preferredRegion='sin1';
const headers={'Cache-Control':'private, no-store, max-age=0','X-Content-Type-Options':'nosniff'};
function reply(body:unknown,status=200){return NextResponse.json(body,{status,headers})}
function makeDatabase(){return createClient(process.env.SUPABASE_URL||'https://bueobiihsqxievnexonn.supabase.co',process.env.SUPABASE_PUBLISHABLE_KEY||'sb_publishable_8YXRgZTombrUSXAR9nBKgw_D-EZDd7d',{auth:{persistSession:false,autoRefreshToken:false}});}
let dbClient:ReturnType<typeof makeDatabase>|undefined;
function getDatabase(){return dbClient??=makeDatabase();}
async function dispatch(action:string,data:Record<string,unknown>={}){
 const token=process.env.PACKAGING_SERVER_TOKEN;
 if(!token)return reply({error:'Máy chủ chưa được cấu hình'},503);
 const db=getDatabase(); const started=performance.now();
 try{const result=await db.rpc('packaging_api',{p_token:token,p_action:action,p_data:data});
 if(result.error){const message=result.error.message;const safe=['Tồn khả dụng không đủ','Không thể hoàn tác','Giao dịch không hợp lệ','Mã giao dịch đã được sử dụng','Giao dịch không tồn tại hoặc đã hoàn tác','Mã con không hợp lệ','Mã, tên hoặc đơn vị không hợp lệ','Ghi chú tối đa 1000 ký tự','Giao dịch không tồn tại','Không thể sửa giao dịch','Mã sản phẩm không tồn tại','Mã đã xóa hoặc không tồn tại','Khôi phục mã trước khi hoàn tác','Hãy chọn hộp/khay và túi hợp lệ','Tồn hộp/khay không đủ','Tồn túi không đủ','Giao dịch kèm túi không còn đầy đủ','Loại sản phẩm không hợp lệ','Chọn từ 1 đến 100 mã con','Danh sách xuất không hợp lệ hoặc trùng mã','Có mã không đủ tồn kho','Không tìm thấy bản sao lưu','Phiếu nháp không hợp lệ','Số lượng phiếu nháp không hợp lệ hoặc trùng mã','Phiếu đã thay đổi, hãy mở lại','Không đủ tồn sau khi trừ hàng giữ chỗ','Mã đang có phiếu xuất nháp','Phiếu có hàng lỗi, cần hoàn tất đối soát','Xác nhận thu hồi đủ hàng trước khi hủy','Chuyển đổi không hợp lệ','Không tìm thấy lần chuyển đổi','Mã phải có đúng 3 loại logo','Tồn kho đã thay đổi, hãy mở lại','Tổng tồn mã cha phải giữ nguyên','Chưa thay đổi số lượng','Cặp hộp túi không hợp lệ'];return reply({error:safe.includes(message)?message:result.error.code==='23505'?'Mã hoặc biến thể đã tồn tại':'Không thể xử lý dữ liệu kho'},result.error.code==='42501'?503:400)}
 const response=reply(result.data);response.headers.set('Server-Timing','db;dur='+(performance.now()-started).toFixed(1));return response;
 }catch{return reply({error:'Không thể kết nối database'},503)}
}
export async function GET(req:NextRequest){if(req.headers.get('sec-fetch-site')==='cross-site')return reply({error:'Yêu cầu không hợp lệ'},403);const revision=req.nextUrl.searchParams.get('revision');return revision&&/^\d{1,18}$/.test(revision)?dispatch('sync',req.nextUrl.searchParams.get('delta')==='1'?{revision,_delta_revision:revision}:{revision}):dispatch('list')}
export async function POST(req:NextRequest){
 const origin=req.headers.get('origin'),host=req.headers.get('host');
 if(!origin||!host||!['https://'+host,'http://'+host].includes(origin)||req.headers.get('sec-fetch-site')==='cross-site')return reply({error:'Yêu cầu không hợp lệ'},403);
 if(!req.headers.get('content-type')?.startsWith('application/json'))return reply({error:'Yêu cầu JSON'},415);
 try{const raw=await req.text();if(raw.length>24000)return reply({error:'Dữ liệu quá lớn'},413);const body=JSON.parse(raw);if(!body||!['product','product_category','movement','paired_out','bulk_out','convert_logo','undo_conversion','remember_pair','draft_save','draft_finish','draft_cancel','void','note','archive','restore','backup_list','backup_download'].includes(body.action)||!body.data||typeof body.data!=='object'||Array.isArray(body.data))return reply({error:'Thao tác không hợp lệ'},400);if(body.action==='product'&&!((body.data.category==='bag'&&body.data.unit==='Túi')||(body.data.category==='locating_tray'&&body.data.unit==='Khay')||(body.data.category==='box_tray'&&['Hộp','Khay'].includes(body.data.unit))))return reply({error:'Đơn vị không phù hợp loại sản phẩm'},400);if(body.action==='product_category'&&!['box_tray','bag','locating_tray'].includes(String(body.data.category||'')))return reply({error:'Loại sản phẩm không hợp lệ'},400);return dispatch(body.action,body.data)}catch{return reply({error:'Dữ liệu không hợp lệ'},400)}
}