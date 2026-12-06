import {NextRequest,NextResponse} from 'next/server';
import {createClient} from '@supabase/supabase-js';
export const dynamic='force-dynamic';
export const runtime='nodejs';
export const preferredRegion='sin1';
const headers={'Cache-Control':'private, no-store, max-age=0','X-Content-Type-Options':'nosniff'};
function reply(body:unknown,status=200){return NextResponse.json(body,{status,headers});}
function getDb(){return createClient(process.env.SUPABASE_URL||'https://bueobiihsqxievnexonn.supabase.co',process.env.SUPABASE_PUBLISHABLE_KEY||'sb_publishable_8YXRgZTombrUSXAR9nBKgw_D-EZDd7d',{auth:{persistSession:false,autoRefreshToken:false}});}
let db:ReturnType<typeof getDb>|undefined;
async function dispatch(action:string,data:Record<string,unknown>={}){
 const token=process.env.PACKAGING_SERVER_TOKEN;
 if(!token)return reply({error:'Máy chủ chưa được cấu hình'},503);
 try{
  const started=performance.now();
  const result=await (db??=getDb()).rpc('packaging_warehouse_sheet_api',{p_token:token,p_action:action,p_data:data});
  if(result.error){
   const message=result.error.message;
   const safe=['Vị trí kho vừa thay đổi, hãy tải lại trước khi lưu','Vị trí kho không hợp lệ','Mã bay không hợp lệ','Dữ liệu tầng kệ không hợp lệ','Dãy pallet phía trước không hợp lệ','Danh sách pallet không hợp lệ','Tên pallet từ 1 đến 40 ký tự','Mỗi pallet cần từ 1 đến 50 mã hàng','Mỗi bay tối đa 5 pallet phía trước','Mỗi tầng kệ chỉ chứa 1 pallet','Mỗi tầng chỉ được gán đúng 1 mã hàng','Một pallet không được lặp mã hàng','Mã hàng không hợp lệ','Mã hàng không tồn tại hoặc đã xóa','Ô bảng tính không hợp lệ','Nhãn ô tối đa 100 ký tự'];
   if(result.error.code==='42883'||result.error.code==='PGRST202')return reply({error:'Cần chạy warehouse_sheet_cells.sql và warehouse_rack_floor_types.sql trong Supabase SQL Editor theo thứ tự'},503);
   if(data.kind==='bay'&&(message==='Ô bảng tính không hợp lệ'||message==='Vị trí kho không hợp lệ'))return reply({error:'Cần chạy warehouse_rack_floor_types.sql trong Supabase SQL Editor'},503);
   return reply({error:safe.includes(message)?message:result.error.code==='42501'?'Không có quyền':'Không thể lưu vị trí kho'},result.error.code==='42501'?403:400);
  }
  const response=reply(result.data);
  response.headers.set('Server-Timing','db;dur='+(performance.now()-started).toFixed(1));
  return response;
 }catch{return reply({error:'Không thể kết nối database'},503);}
}
export async function GET(req:NextRequest){
 if(req.headers.get('sec-fetch-site')==='cross-site')return reply({error:'Yêu cầu không hợp lệ'},403);
 return dispatch('list');
}
export async function POST(req:NextRequest){
 const origin=req.headers.get('origin'),host=req.headers.get('host');
 if(!origin||!host||!['https://'+host,'http://'+host].includes(origin)||req.headers.get('sec-fetch-site')==='cross-site')return reply({error:'Yêu cầu không hợp lệ'},403);
 if(!req.headers.get('content-type')?.startsWith('application/json'))return reply({error:'Yêu cầu JSON'},415);
 try{
  const raw=await req.text();
  if(raw.length>65536)return reply({error:'Dữ liệu quá lớn'},413);
  const body=JSON.parse(raw);
  if(!body||body.action!=='save'||!body.data||typeof body.data!=='object'||Array.isArray(body.data))return reply({error:'Thao tác không hợp lệ'},400);
  return dispatch(body.action,body.data);
 }catch{return reply({error:'Dữ liệu không hợp lệ'},400);}
}