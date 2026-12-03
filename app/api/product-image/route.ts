import {NextRequest,NextResponse} from 'next/server';
import {createClient} from '@supabase/supabase-js';
export const dynamic='force-dynamic';
export const runtime='nodejs';
export const preferredRegion='sin1';
const headers={'Cache-Control':'private, no-store, max-age=0','X-Content-Type-Options':'nosniff'};
function reply(body:unknown,status=200){return NextResponse.json(body,{status,headers});}
function getDatabase(){return createClient(process.env.SUPABASE_URL||'https://bueobiihsqxievnexonn.supabase.co',process.env.SUPABASE_PUBLISHABLE_KEY||'sb_publishable_8YXRgZTombrUSXAR9nBKgw_D-EZDd7d',{auth:{persistSession:false,autoRefreshToken:false}});}
let db:ReturnType<typeof getDatabase>|undefined;
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
async function dispatch(action:string,productId:string,mimeType:string|null=null,imageBase64:string|null=null){
 const token=process.env.PACKAGING_SERVER_TOKEN;
 if(!token)return {error:reply({error:'Máy chủ chưa được cấu hình'},503)};
 const rpcAction=action==='get'?'image_get':action==='put'?'image_put':'image_delete';
 const result=await (db??=getDatabase()).rpc('packaging_api',{
  p_token:token,p_action:rpcAction,p_data:{product_id:productId,mime_type:mimeType,image_base64:imageBase64}
 });
 if(result.error){
  const message=result.error.message;
  const safe=['Ảnh không tồn tại','Ảnh không hợp lệ hoặc vượt dung lượng cho phép','Ảnh sau nén phải nhỏ hơn 120 KB','Chỉ mã khay định vị đang hoạt động mới được thêm ảnh','Mã sản phẩm không hợp lệ','Thao tác ảnh không hợp lệ'];
  const status=result.error.code==='42501'?403:message==='Ảnh không tồn tại'?404:400;
  return {error:reply({error:safe.includes(message)?message:'Không thể xử lý ảnh'},status)};
 }
 return {data:result.data};
}
export async function GET(req:NextRequest){
 if(req.headers.get('sec-fetch-site')==='cross-site')return reply({error:'Yêu cầu không hợp lệ'},403);
 const id=req.nextUrl.searchParams.get('id')||'';
 if(!uuid.test(id))return reply({error:'Mã sản phẩm không hợp lệ'},400);
 try{
  const result=await dispatch('get',id);
  if('error' in result)return result.error;
  const data=result.data as {mime_type?:string;image_base64?:string};
  if(data.mime_type!=='image/webp'||typeof data.image_base64!=='string')return reply({error:'Ảnh không hợp lệ'},500);
  const bytes=Buffer.from(data.image_base64,'base64');
  if(bytes.length>120000)return reply({error:'Ảnh vượt dung lượng cho phép'},500);
  return new NextResponse(new Uint8Array(bytes),{status:200,headers:{...headers,'Cache-Control':'private, max-age=3600, immutable','Content-Type':'image/webp','Content-Length':String(bytes.length)}});
 }catch{return reply({error:'Không thể tải ảnh'},503);}
}
export async function POST(req:NextRequest){
 const origin=req.headers.get('origin'),host=req.headers.get('host');
 if(!origin||!host||!['https://'+host,'http://'+host].includes(origin)||req.headers.get('sec-fetch-site')==='cross-site')return reply({error:'Yêu cầu không hợp lệ'},403);
 if(!req.headers.get('content-type')?.startsWith('application/json'))return reply({error:'Yêu cầu JSON'},415);
 try{
  const raw=await req.text();
  if(raw.length>180000)return reply({error:'Ảnh vượt dung lượng cho phép'},413);
  const body=JSON.parse(raw);
  if(!body||!['put','delete'].includes(body.action)||!uuid.test(String(body.product_id||'')))return reply({error:'Yêu cầu ảnh không hợp lệ'},400);
  if(body.action==='put'&&(body.mime_type!=='image/webp'||typeof body.image_base64!=='string'||body.image_base64.length>165000||body.image_base64.length===0))return reply({error:'Ảnh không hợp lệ hoặc vượt dung lượng cho phép'},400);
  const result=await dispatch(body.action,body.product_id,body.action==='put'?body.mime_type:null,body.action==='put'?body.image_base64:null);
  return 'error' in result?result.error:reply(result.data);
 }catch{return reply({error:'Dữ liệu ảnh không hợp lệ'},400);}
}
