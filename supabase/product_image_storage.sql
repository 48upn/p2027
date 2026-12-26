-- Store full-size locating-tray images in a private Storage bucket.
-- The existing private.product_images table remains a small preview for backups and legacy reads.
begin;

insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('product-images','product-images',false,4194304,array['image/webp'])
on conflict(id) do update
set name=excluded.name,
    public=false,
    file_size_limit=excluded.file_size_limit,
    allowed_mime_types=excluded.allowed_mime_types;

alter table public.products add column if not exists image_storage_path text;
comment on column public.products.image_storage_path is 'Private Supabase Storage object path for the full-size locating-tray WebP image.';

create or replace function public.packaging_can_upload_product_image_path(p_name text)
returns boolean
language plpgsql
stable
security definer
set search_path=''
as $function$
declare
 product_id uuid;
begin
 if p_name is null or p_name !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\.webp$' then return false; end if;
 product_id:=split_part(p_name,'/',1)::uuid;
 return exists(select 1 from public.products p where p.id=product_id and p.category='locating_tray' and p.archived_at is null);
end;
$function$;
revoke all on function public.packaging_can_upload_product_image_path(text) from public;
grant execute on function public.packaging_can_upload_product_image_path(text) to anon,authenticated;

create or replace function public.packaging_can_read_product_image_path(p_name text)
returns boolean
language plpgsql
stable
security definer
set search_path=''
as $function$
declare
 product_id uuid;
begin
 if p_name is null or p_name !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\.webp$' then return false; end if;
 product_id:=split_part(p_name,'/',1)::uuid;
 return exists(select 1 from public.products p where p.id=product_id and p.image_storage_path=p_name);
end;
$function$;
revoke all on function public.packaging_can_read_product_image_path(text) from public;
grant execute on function public.packaging_can_read_product_image_path(text) to anon,authenticated;

create or replace function public.packaging_can_delete_product_image_path(p_name text)
returns boolean
language plpgsql
stable
security definer
set search_path=''
as $function$
declare
 product_id uuid;
begin
 if p_name is null or p_name !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\.webp$' then return false; end if;
 product_id:=split_part(p_name,'/',1)::uuid;
 return exists(
  select 1 from public.products p
  where p.id=product_id and (p.category='locating_tray' or p.image_storage_path=p_name)
 );
end;
$function$;
revoke all on function public.packaging_can_delete_product_image_path(text) from public;
grant execute on function public.packaging_can_delete_product_image_path(text) to anon,authenticated;

drop policy if exists product_images_select on storage.objects;
create policy product_images_select on storage.objects
for select to anon,authenticated
using(bucket_id='product-images' and public.packaging_can_read_product_image_path(name));
drop policy if exists product_images_insert on storage.objects;
create policy product_images_insert on storage.objects
for insert to anon,authenticated
with check(bucket_id='product-images' and public.packaging_can_upload_product_image_path(name));
drop policy if exists product_images_delete on storage.objects;
create policy product_images_delete on storage.objects
for delete to anon,authenticated
using(bucket_id='product-images' and public.packaging_can_delete_product_image_path(name));

create or replace function public.packaging_product_image_info(p_product_id uuid)
returns jsonb
language sql
stable
security definer
set search_path=''
as $function$
 select jsonb_build_object(
  'image_storage_path',p.image_storage_path,
  'active',p.category='locating_tray' and p.archived_at is null
 )
 from public.products p
 where p.id=p_product_id
$function$;
revoke all on function public.packaging_product_image_info(uuid) from public;
grant execute on function public.packaging_product_image_info(uuid) to anon,authenticated;

create or replace function public.packaging_product_image_save(
 p_product_id uuid,
 p_storage_path text,
 p_preview_base64 text
) returns timestamptz
language plpgsql
security definer
set search_path=''
as $function$
declare
 preview bytea;
 saved_at timestamptz;
begin
 if p_product_id is null
    or p_storage_path is null
    or p_storage_path !~ ('^'||p_product_id::text||'/[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\.webp$')
    or p_preview_base64 is null
    or length(p_preview_base64) not between 1 and 165000
    or p_preview_base64 !~ '^(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?$' then
  raise exception 'Ảnh xem trước không hợp lệ';
 end if;
 preview:=decode(p_preview_base64,'base64');
 if octet_length(preview) not between 1 and 120000 then raise exception 'Ảnh xem trước không hợp lệ'; end if;
 update public.products
 set image_storage_path=p_storage_path,image_updated_at=now()
 where id=p_product_id and category='locating_tray' and archived_at is null
 returning image_updated_at into saved_at;
 if not found then raise exception 'Chỉ mã khay định vị đang hoạt động mới được thêm ảnh'; end if;
 insert into private.product_images(product_id,mime_type,image_data,updated_at)
 values(p_product_id,'image/webp',preview,saved_at)
 on conflict(product_id) do update
 set mime_type=excluded.mime_type,image_data=excluded.image_data,updated_at=excluded.updated_at;
 return saved_at;
end;
$function$;
revoke all on function public.packaging_product_image_save(uuid,text,text) from public;
grant execute on function public.packaging_product_image_save(uuid,text,text) to anon,authenticated;

create or replace function public.packaging_product_image_delete(p_product_id uuid)
returns jsonb
language plpgsql
security definer
set search_path=''
as $function$
begin
 delete from private.product_images where product_id=p_product_id;
 update public.products set image_storage_path=null,image_updated_at=null where id=p_product_id;
 return jsonb_build_object('deleted',true);
end;
$function$;
revoke all on function public.packaging_product_image_delete(uuid) from public;
grant execute on function public.packaging_product_image_delete(uuid) to anon,authenticated;

comment on function public.packaging_can_upload_product_image_path(text) is 'Storage RLS: permits WebP uploads only under active locating-tray product paths.';
comment on function public.packaging_can_read_product_image_path(text) is 'Storage RLS: permits reads only for the current image path.';
comment on function public.packaging_can_delete_product_image_path(text) is 'Storage RLS: permits cleanup of locating-tray image paths.';
notify pgrst,'reload schema';
commit;
