import {randomUUID} from 'node:crypto';
import {NextRequest,NextResponse} from 'next/server';
import {createClient} from '@supabase/supabase-js';
export const dynamic='force-dynamic';
export const runtime='nodejs';
export const preferredRegion='sin1';
const bucket='product-images';
const maxImageBytes=4*1024*1024;
const maxRequestBytes=4500000;
const maxPreviewBytes=120000;
const headers={'Cache-Control':'private, no-store, max-age=0','X-Content-Type-Options':'nosniff'};
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
function reply(body:unknown,status=200){return NextResponse.json(body,{status,headers});}
function getDatabase(){
 const key=process.env.SUPABASE_SERVICE_ROLE_KEY;
 if(!key)return null;
 return createClient(process.env.SUPABASE_URL||'https://bueobiihsqxievnexonn.supabase.co',key,{auth:{persistSession:false,autoRefreshToken:false,detectSessionInUrl:false}});
}
function getPublicDatabase(){
 return createClient(process.env.SUPABASE_URL||'https://bueobiihsqxievnexonn.supabase.co',process.env.SUPABASE_PUBLISHABLE_KEY||'sb_publishable_8YXRgZTombrUSXAR9nBKgw_D-EZDd7d',{auth:{persistSession:false,autoRefreshToken:false,detectSessionInUrl:false}});
}
function validOrigin(req:NextRequest){
 const origin=req.headers.get('origin'),host=req.headers.get('host');
 return !!origin&&!!host&&['https://'+host,'http://'+host].includes(origin)&&req.headers.get('sec-fetch-site')!=='cross-site';
}
function isWebp(bytes:Buffer){return bytes.length>=12&&bytes.toString('ascii',0,4)==='RIFF'&&bytes.toString('ascii',8,12)==='WEBP';}
function isNotFound(error:{message:string;statusCode?:string}){return error.statusCode==='404'||/not found/i.test(error.message);}
async function removeObject(db:NonNullable<ReturnType<typeof getDatabase>>,path:string){
 return db.storage.from(bucket).remove([path]);
}
async function readLegacyImage(id:string){
 const result=await getPublicDatabase().rpc('packaging_api',{p_action:'image_get',p_data:{product_id:id}});
 if(result.error){
  if(result.error.message==='Ảnh không tồn tại')return reply({error:'Ảnh không tồn tại'},404);
  console.error('Legacy product image read failed:',result.error.message);
  return reply({error:'Không thể tải ảnh'},503);
 }
 const data=result.data as {mime_type?:string;image_base64?:string};
 if(data.mime_type!=='image/webp'||typeof data.image_base64!=='string')return reply({error:'Ảnh không hợp lệ'},500);
 const bytes=Buffer.from(data.image_base64,'base64');
 if(bytes.length>maxPreviewBytes||!isWebp(bytes))return reply({error:'Ảnh không hợp lệ'},500);
 return new NextResponse(new Uint8Array(bytes),{status:200,headers:{...headers,'Cache-Control':'private, max-age=3600, immutable','Content-Type':'image/webp','Content-Length':String(bytes.length)}});
}
export async function GET(req:NextRequest){
 if(req.headers.get('sec-fetch-site')==='cross-site')return reply({error:'Yêu cầu không hợp lệ'},403);
 const id=req.nextUrl.searchParams.get('id')||'';
 if(!uuid.test(id))return reply({error:'Mã sản phẩm không hợp lệ'},400);
 const db=getDatabase();
 if(!db){console.error('SUPABASE_SERVICE_ROLE_KEY is not configured');return reply({error:'Máy chủ chưa cấu hình lưu trữ ảnh'},503);}
 try{
  const product=await db.from('products').select('image_storage_path').eq('id',id).maybeSingle();
  if(product.error){console.error('Product image metadata read failed:',product.error.message);return reply({error:'Không thể tải ảnh'},503);}
  if(!product.data)return reply({error:'Ảnh không tồn tại'},404);
  if(product.data.image_storage_path){
   const stored=await db.storage.from(bucket).download(product.data.image_storage_path);
   if(!stored.error){
    const bytes=Buffer.from(await stored.data.arrayBuffer());
    if(bytes.length>maxImageBytes||!isWebp(bytes))return reply({error:'Ảnh không hợp lệ'},500);
    return new NextResponse(new Uint8Array(bytes),{status:200,headers:{...headers,'Cache-Control':'private, max-age=3600, immutable','Content-Type':'image/webp','Content-Length':String(bytes.length)}});
   }
   if(!isNotFound(stored.error)){console.error('Product image download failed:',stored.error.message);return reply({error:'Không thể tải ảnh'},503);}
  }
  return readLegacyImage(id);
 }catch(error){console.error('Product image request failed:',error);return reply({error:'Không thể tải ảnh'},503);}
}
async function upload(req:NextRequest,id:string,db:NonNullable<ReturnType<typeof getDatabase>>){
 const contentLength=Number(req.headers.get('content-length')||0);
 if(contentLength>maxRequestBytes)return reply({error:'Ảnh sau nén tối đa 4 MB'},413);
 let form:FormData;
 try{form=await req.formData()}catch{return reply({error:'Dữ liệu ảnh không hợp lệ'},400);}
 const file=form.get('image'),previewBase64=form.get('preview_base64');
 if(!(file instanceof File)||file.type!=='image/webp'||typeof previewBase64!=='string'||!previewBase64.length||previewBase64.length>165000)return reply({error:'Ảnh không hợp lệ hoặc vượt dung lượng cho phép'},400);
 if(file.size===0||file.size>maxImageBytes)return reply({error:'Ảnh sau nén tối đa 4 MB'},413);
 if(!/^(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?$/.test(previewBase64))return reply({error:'Ảnh xem trước không hợp lệ'},400);
 const bytes=Buffer.from(await file.arrayBuffer());
 const preview=Buffer.from(previewBase64,'base64');
 if(bytes.length!==file.size||!isWebp(bytes)||preview.length===0||preview.length>maxPreviewBytes||!isWebp(preview))return reply({error:'Ảnh không hợp lệ hoặc vượt dung lượng cho phép'},400);
 const product=await db.from('products').select('category,archived_at,image_storage_path').eq('id',id).maybeSingle();
 if(product.error){console.error('Product validation failed:',product.error.message);return reply({error:'Không thể kiểm tra mã sản phẩm'},503);}
 if(!product.data||product.data.category!=='locating_tray'||product.data.archived_at)return reply({error:'Chỉ mã khay định vị đang hoạt động mới được thêm ảnh'},400);
 const path=id+'/'+randomUUID()+'.webp';
 const stored=await db.storage.from(bucket).upload(path,bytes,{cacheControl:'3600',contentType:'image/webp',upsert:false});
 if(stored.error){console.error('Product image upload failed:',stored.error.message);return reply({error:'Không thể tải ảnh lên kho lưu trữ'},503);}
 const saved=await db.rpc('packaging_product_image_save',{p_product_id:id,p_storage_path:path,p_preview_base64:previewBase64});
 if(saved.error){
  const cleanup=await removeObject(db,path);
  if(cleanup.error){console.error('New product image cleanup failed:',cleanup.error.message);return reply({error:'Không thể hoàn tất lưu ảnh hoặc dọn tệp tạm'},503);}
  const safe=['Ảnh không hợp lệ','Ảnh xem trước không hợp lệ','Chỉ mã khay định vị đang hoạt động mới được thêm ảnh'];
  return reply({error:safe.includes(saved.error.message)?saved.error.message:'Không thể lưu thông tin ảnh'},400);
 }
 const oldPath=product.data.image_storage_path;
 if(oldPath&&oldPath!==path){
  const cleanup=await removeObject(db,oldPath);
  if(cleanup.error){
   console.error('Previous product image cleanup failed:',cleanup.error.message);
   return reply({saved:true,warning:'Ảnh mới đã lưu, nhưng chưa dọn được tệp ảnh cũ.'});
  }
 }
 return reply({saved:true});
}
async function deleteImage(req:NextRequest,db:NonNullable<ReturnType<typeof getDatabase>>){
 const raw=await req.text();
 if(raw.length>24000)return reply({error:'Yêu cầu ảnh quá lớn'},413);
 let body:unknown;
 try{body=JSON.parse(raw)}catch{return reply({error:'Yêu cầu ảnh không hợp lệ'},400);}
 if(!body||typeof body!=='object')return reply({error:'Yêu cầu ảnh không hợp lệ'},400);
 const request=body as {action?:unknown;product_id?:unknown};
 if(request.action!=='delete'||!uuid.test(String(request.product_id||'')))return reply({error:'Yêu cầu ảnh không hợp lệ'},400);
 const id=String(request.product_id);
 const product=await db.from('products').select('image_storage_path').eq('id',id).maybeSingle();
 if(product.error){console.error('Product image metadata read failed:',product.error.message);return reply({error:'Không thể xóa ảnh'},503);}
 if(!product.data)return reply({error:'Mã sản phẩm không tồn tại'},404);
 if(product.data.image_storage_path){
  const removed=await removeObject(db,product.data.image_storage_path);
  if(removed.error){console.error('Product image delete failed:',removed.error.message);return reply({error:'Không thể xóa ảnh khỏi kho lưu trữ'},503);}
 }
 const result=await db.rpc('packaging_product_image_delete',{p_product_id:id});
 if(result.error){console.error('Product image metadata delete failed:',result.error.message);return reply({error:'Không thể cập nhật trạng thái ảnh'},503);}
 return reply({deleted:true});
}
export async function POST(req:NextRequest){
 if(!validOrigin(req))return reply({error:'Yêu cầu không hợp lệ'},403);
 const db=getDatabase();
 if(!db){console.error('SUPABASE_SERVICE_ROLE_KEY is not configured');return reply({error:'Máy chủ chưa cấu hình lưu trữ ảnh'},503);}
 const contentType=req.headers.get('content-type')||'';
 try{
  if(contentType.toLowerCase().startsWith('multipart/form-data')){
   const id=req.nextUrl.searchParams.get('id')||'';
   if(!uuid.test(id))return reply({error:'Mã sản phẩm không hợp lệ'},400);
   return await upload(req,id,db);
  }
  if(!contentType.toLowerCase().startsWith('application/json'))return reply({error:'Yêu cầu multipart hoặc JSON'},415);
  return await deleteImage(req,db);
 }catch(error){console.error('Product image operation failed:',error);return reply({error:'Không thể xử lý ảnh lúc này'},503);}
}
