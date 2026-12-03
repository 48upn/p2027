-- Third product class: locating trays, plus private compressed reference images.
begin;
alter table public.products drop constraint if exists products_category_valid;
alter table public.products add constraint products_category_valid check(category in ('box_tray','bag','locating_tray'));
alter table public.products drop constraint if exists products_unit_category_valid;
alter table public.products add constraint products_unit_category_valid check(
 unit is not null and (
  (category='bag' and unit='Túi') or
  (category='box_tray' and unit in ('Hộp','Khay')) or
  (category='locating_tray' and unit='Khay')
 )
);
alter table public.products alter column unit set default 'Hộp';
alter table public.products add column if not exists image_updated_at timestamptz;
comment on column public.products.image_updated_at is 'Timestamp for the optional locating-tray reference image; image bytes are stored in private.product_images.';
create table if not exists private.product_images(
 product_id uuid primary key references public.products(id) on delete cascade,
 mime_type text not null check(mime_type='image/webp'),
 image_data bytea not null check(octet_length(image_data) between 1 and 120000),
 updated_at timestamptz not null default now()
);
alter table private.product_images enable row level security;
revoke all on private.product_images from public,anon,authenticated;
create or replace function public.packaging_product_image_api(
  p_token text,
  p_action text,
  p_product_id uuid,
  p_mime_type text default null,
  p_image_base64 text default null
) returns jsonb
language plpgsql
security definer
set search_path=''
as $$
declare image_bytes bytea; image_mime text; image_updated timestamptz;
begin
  if not private.valid_app_token(p_token) then raise exception 'Không có quyền' using errcode='42501'; end if;
  perform set_config('packaging.server_token',p_token,true);
  if p_product_id is null then raise exception 'Mã sản phẩm không hợp lệ'; end if;
  case p_action
    when 'get' then
      select mime_type,image_data,updated_at into image_mime,image_bytes,image_updated
      from private.product_images where product_id=p_product_id;
      if not found then raise exception 'Ảnh không tồn tại'; end if;
      return jsonb_build_object('mime_type',image_mime,'image_base64',encode(image_bytes,'base64'),'updated_at',image_updated);
    when 'put' then
      if p_mime_type is distinct from 'image/webp' or p_image_base64 is null or length(p_image_base64) not between 1 and 165000 then
        raise exception 'Ảnh không hợp lệ hoặc vượt dung lượng cho phép';
      end if;
      image_bytes:=decode(p_image_base64,'base64');
      if octet_length(image_bytes)>120000 then raise exception 'Ảnh sau nén phải nhỏ hơn 120 KB'; end if;
      if not exists(select 1 from public.products where id=p_product_id and category='locating_tray' and archived_at is null) then
        raise exception 'Chỉ mã khay định vị đang hoạt động mới được thêm ảnh';
      end if;
      insert into private.product_images(product_id,mime_type,image_data,updated_at)
      values(p_product_id,'image/webp',image_bytes,now())
      on conflict(product_id) do update set mime_type=excluded.mime_type,image_data=excluded.image_data,updated_at=now();
      update public.products set image_updated_at=now() where id=p_product_id;
      return jsonb_build_object('saved',true);
    when 'delete' then
      delete from private.product_images where product_id=p_product_id;
      update public.products set image_updated_at=null where id=p_product_id;
      return jsonb_build_object('deleted',true);
    else raise exception 'Thao tác ảnh không hợp lệ';
  end case;
end;
$$;
revoke all on function public.packaging_product_image_api(text,text,uuid,text,text) from public,authenticated;
grant execute on function public.packaging_product_image_api(text,text,uuid,text,text) to anon;

CREATE OR REPLACE FUNCTION private.inventory_dispatch(p_token text, p_action text, p_data jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare q integer; v_id uuid; m_id uuid; d date; k text; opening integer; minimum integer; affected integer; current_revision text; bag_id uuid; bag_move_id uuid; paired_group uuid; box_balance integer; bag_balance integer; bulk_id uuid; stored_payload jsonb; line_count integer; draft_key uuid; delta_since text; pair_row record; prior_version integer; begin
if not private.valid_app_token(p_token) then raise exception 'Không có quyền' using errcode='42501'; end if;
perform set_config('packaging.server_token',p_token,true);
delta_since:=p_data->>'_delta_revision'; p_data:=p_data-'_delta_revision';
if p_action not in ('list','sync','backup_list','backup_download') then perform 1 from private.inventory_revision where singleton for update; end if;
case p_action
when 'list','sync' then
return private.inventory_snapshot(delta_since,case when p_action='sync' then p_data->>'revision' else null end);
when 'backup_list' then
return jsonb_build_object('backups',coalesce((select jsonb_agg(jsonb_build_object('day',backup_day,'created_at',created_at,'size_bytes',pg_column_size(payload)) order by backup_day desc) from private.inventory_backups),'[]'::jsonb));
when 'backup_download' then
select payload into stored_payload from private.inventory_backups where backup_day=(p_data->>'day')::date;
if not found then raise exception 'Không tìm thấy bản sao lưu'; end if;
return stored_payload;
when 'product' then
if coalesce(length(btrim(p_data->>'code')),0) not between 1 and 100 or coalesce(length(btrim(p_data->>'name')),0) not between 1 and 300 or coalesce(length(btrim(p_data->>'unit')),0) not between 1 and 50 then raise exception 'Mã, tên hoặc đơn vị không hợp lệ'; end if;
if p_data ? 'category' and coalesce(p_data->>'category','') not in ('box_tray','bag','locating_tray') then raise exception 'Loại sản phẩm không hợp lệ'; end if;
insert into public.products(code,name,unit,category) values(btrim(p_data->>'code'),btrim(p_data->>'name'),btrim(p_data->>'unit'),coalesce(p_data->>'category',case when lower(btrim(p_data->>'name')) like 'túi%' then 'bag' else 'box_tray' end));
when 'product_category' then
if coalesce(p_data->>'category','') not in ('box_tray','bag','locating_tray') then raise exception 'Loại sản phẩm không hợp lệ'; end if;
update public.products
set category=p_data->>'category',
    unit=case
      when p_data->>'category'='bag' then 'Túi'
      when p_data->>'category'='locating_tray' then 'Khay'
      when unit in ('Hộp','Khay') then unit
      else 'Hộp'
    end
where id=(p_data->>'id')::uuid;
get diagnostics affected=row_count;
if affected=0 then raise exception 'Mã sản phẩm không tồn tại'; end if;
when 'archive','restore' then
if p_action='archive' and exists(select 1 from private.issue_drafts x cross join lateral jsonb_to_recordset(x.lines) l(variant_id uuid) join public.variants v on v.id=l.variant_id where x.status='draft' and v.product_id=(p_data->>'id')::uuid) then raise exception 'Mã đang có phiếu xuất nháp'; end if;
update public.products set archived_at=case when p_action='archive' then now() else null end where id=(p_data->>'id')::uuid;
get diagnostics affected=row_count;
if affected=0 then raise exception 'Mã sản phẩm không tồn tại'; end if;
when 'convert_logo','undo_conversion' then
perform private.apply_logo_conversion(p_action,p_data);
when 'remember_pair' then
perform private.remember_bag_pair((p_data->>'box_variant_id')::uuid,(p_data->>'bag_variant_id')::uuid);
when 'draft_save','draft_finish','draft_cancel' then
select version into prior_version from private.issue_drafts where id=(p_data->>'id')::uuid;
perform private.write_issue_draft(p_action,p_data-'remember_pairs');
if p_action in ('draft_save','draft_finish') and coalesce(prior_version,0)=(p_data->>'version')::integer and p_data ? 'remember_pairs' then
 if jsonb_typeof(p_data->'remember_pairs') is distinct from 'array' or jsonb_array_length(p_data->'remember_pairs')>100 then raise exception 'Cặp hộp túi không hợp lệ'; end if;
 for pair_row in select * from jsonb_to_recordset(p_data->'remember_pairs') as l(box_variant_id uuid,bag_variant_id uuid) loop
  if not exists(select 1 from jsonb_to_recordset(p_data->'lines') as l(variant_id uuid) where l.variant_id=pair_row.box_variant_id) or not exists(select 1 from jsonb_to_recordset(p_data->'lines') as l(variant_id uuid) where l.variant_id=pair_row.bag_variant_id) then raise exception 'Cặp hộp túi không hợp lệ'; end if;
  perform private.remember_bag_pair(pair_row.box_variant_id,pair_row.bag_variant_id);
 end loop;
end if;
when 'bulk_out' then
bulk_id:=(p_data->>'id')::uuid; d:=(p_data->>'day')::date;
if bulk_id is null or d is null or d>(now() at time zone 'Asia/Ho_Chi_Minh')::date or coalesce(length(p_data->>'note'),0)>1000 or jsonb_typeof(p_data->'lines') is distinct from 'array' then raise exception 'Giao dịch không hợp lệ'; end if;
line_count:=jsonb_array_length(p_data->'lines');
if line_count not between 1 and 100 then raise exception 'Chọn từ 1 đến 100 mã con'; end if;
select payload into stored_payload from private.bulk_out_requests where id=bulk_id;
if found then
 if stored_payload=p_data then return private.inventory_snapshot(delta_since,null); end if;
 raise exception 'Mã giao dịch đã được sử dụng';
end if;
if exists(select 1 from jsonb_to_recordset(p_data->'lines') as l(variant_id uuid,qty integer) where l.variant_id is null or l.qty is null or l.qty<=0) or (select count(distinct l.variant_id) from jsonb_to_recordset(p_data->'lines') as l(variant_id uuid,qty integer))<>line_count then raise exception 'Danh sách xuất không hợp lệ hoặc trùng mã'; end if;
if exists(select 1 from jsonb_to_recordset(p_data->'lines') as l(variant_id uuid,qty integer) left join public.variants v on v.id=l.variant_id left join public.products p on p.id=v.product_id where v.id is null or p.archived_at is not null) then raise exception 'Mã đã xóa hoặc không tồn tại'; end if;
if exists(select 1 from jsonb_to_recordset(p_data->'lines') as l(variant_id uuid,qty integer) join public.variants v on v.id=l.variant_id where v.balance<l.qty) then raise exception 'Có mã không đủ tồn kho'; end if;
insert into private.bulk_out_requests(id,payload) values(bulk_id,p_data);
insert into public.movements(id,variant_id,kind,qty,day,note,actor,bulk_out_id)
select gen_random_uuid(),l.variant_id,'out',l.qty,d,coalesce(p_data->>'note',''),null,bulk_id from jsonb_to_recordset(p_data->'lines') as l(variant_id uuid,qty integer) order by l.variant_id;
when 'paired_out' then
q:=(p_data->>'qty')::integer; v_id:=(p_data->>'variant_id')::uuid; bag_id:=(p_data->>'bag_variant_id')::uuid; m_id:=(p_data->>'id')::uuid; bag_move_id:=(p_data->>'bag_movement_id')::uuid; d:=(p_data->>'day')::date;
if q is null or q<=0 or d is null or d>(now() at time zone 'Asia/Ho_Chi_Minh')::date or v_id is null or bag_id is null or v_id=bag_id or m_id is null or bag_move_id is null or m_id=bag_move_id or coalesce(length(p_data->>'note'),0)>1000 then raise exception 'Giao dịch không hợp lệ'; end if;
if exists(select 1 from public.movements where id in (m_id,bag_move_id) or paired_out_id=m_id) then
 if (select count(*) from public.movements where paired_out_id=m_id)=2 and exists(select 1 from public.movements where id=m_id and paired_out_id=m_id and variant_id=v_id and kind='out' and qty=q and day=d and note=coalesce(p_data->>'note','')) and exists(select 1 from public.movements where id=bag_move_id and paired_out_id=m_id and variant_id=bag_id and kind='out' and qty=q and day=d and note=coalesce(p_data->>'note','')) then return private.inventory_snapshot(delta_since,null); end if;
 raise exception 'Mã giao dịch đã được sử dụng';
end if;
select v.balance into box_balance from public.variants v join public.products p on p.id=v.product_id where v.id=v_id and p.category='box_tray' and p.archived_at is null;
select v.balance into bag_balance from public.variants v join public.products p on p.id=v.product_id where v.id=bag_id and p.category='bag' and p.archived_at is null;
if box_balance is null or bag_balance is null then raise exception 'Hãy chọn hộp/khay và túi hợp lệ'; end if;
if box_balance<q then raise exception 'Tồn hộp/khay không đủ'; end if;
if bag_balance<q then raise exception 'Tồn túi không đủ'; end if;
insert into public.movements(id,variant_id,kind,qty,day,note,actor,paired_out_id) values
(m_id,v_id,'out',q,d,coalesce(p_data->>'note',''),null,m_id),
(bag_move_id,bag_id,'out',q,d,coalesce(p_data->>'note',''),null,m_id);
if p_data->'remember_pair'='true'::jsonb then perform private.remember_bag_pair(v_id,bag_id); end if;
when 'movement' then
q:=(p_data->>'qty')::integer; v_id:=(p_data->>'variant_id')::uuid; m_id:=(p_data->>'id')::uuid; d:=(p_data->>'day')::date; k:=p_data->>'kind';
if q is null or q<=0 or d is null or d>(now() at time zone 'Asia/Ho_Chi_Minh')::date or k is null or k not in ('in','out','fault') or coalesce(length(p_data->>'note'),0)>1000 then raise exception 'Giao dịch không hợp lệ'; end if;
if not exists(select 1 from public.variants v join public.products p on p.id=v.product_id where v.id=v_id and p.archived_at is null) then raise exception 'Mã đã xóa hoặc không tồn tại'; end if;
insert into public.movements(id,variant_id,kind,qty,day,note,actor) values(m_id,v_id,k,q,d,coalesce(p_data->>'note',''),null)
on conflict(id) do nothing;
if not found and not exists(select 1 from public.movements where id=m_id and paired_out_id is null and variant_id=v_id and kind=k and qty=q and day=d and note=coalesce(p_data->>'note','')) then raise exception 'Mã giao dịch đã được sử dụng'; end if;
when 'note' then
if coalesce(length(p_data->>'note'),0)>1000 then raise exception 'Ghi chú tối đa 1000 ký tự'; end if;
update public.movements set note=btrim(coalesce(p_data->>'note','')) where id=(p_data->>'id')::uuid;
get diagnostics affected=row_count;
if affected=0 then raise exception 'Giao dịch không tồn tại'; end if;
when 'void' then
select m.draft_id into draft_key from public.movements m where m.id=(p_data->>'id')::uuid and m.voided_at is null;
if draft_key is not null then
 if exists(select 1 from public.movements m join public.variants v on v.id=m.variant_id join public.products p on p.id=v.product_id where m.draft_id=draft_key and p.archived_at is not null) then raise exception 'Khôi phục mã trước khi hoàn tác'; end if;
 update public.movements m set voided_at=now(),voided_by=null where m.draft_id=draft_key and m.voided_at is null;
 update private.issue_drafts set status='voided',version=version+1,updated_at=now() where id=draft_key;
 return private.inventory_snapshot(delta_since,null);
end if;
select bulk_out_id into bulk_id from public.movements where id=(p_data->>'id')::uuid and voided_at is null;
if bulk_id is not null then
 if exists(select 1 from public.movements m join public.variants v on v.id=m.variant_id join public.products p on p.id=v.product_id where m.bulk_out_id=bulk_id and p.archived_at is not null) then raise exception 'Khôi phục mã trước khi hoàn tác'; end if;
 update public.movements set voided_at=now(),voided_by=null where bulk_out_id=bulk_id and voided_at is null;
 return private.inventory_snapshot(delta_since,null);
end if;
select paired_out_id into paired_group from public.movements where id=(p_data->>'id')::uuid and voided_at is null;
if paired_group is not null then
 if (select count(*) from public.movements where paired_out_id=paired_group and voided_at is null)<>2 then raise exception 'Giao dịch kèm túi không còn đầy đủ'; end if;
 if exists(select 1 from public.movements m join public.variants v on v.id=m.variant_id join public.products p on p.id=v.product_id where m.paired_out_id=paired_group and p.archived_at is not null) then raise exception 'Khôi phục mã trước khi hoàn tác'; end if;
 update public.movements set voided_at=now(),voided_by=null where paired_out_id=paired_group and voided_at is null;
 return private.inventory_snapshot(delta_since,null);
end if;
if exists(select 1 from public.movements m join public.variants v on v.id=m.variant_id join public.products p on p.id=v.product_id where m.id=(p_data->>'id')::uuid and p.archived_at is not null) then raise exception 'Khôi phục mã trước khi hoàn tác'; end if;
update public.movements set voided_at=now(),voided_by=null where id=(p_data->>'id')::uuid and voided_at is null;
get diagnostics affected=row_count;
if affected=0 then raise exception 'Giao dịch không tồn tại hoặc đã hoàn tác'; end if;
else raise exception 'Thao tác không hợp lệ';
end case;
return private.inventory_snapshot(delta_since,null);
end $function$

CREATE OR REPLACE FUNCTION private.capture_inventory_backup()
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  snapshot jsonb;
  local_day date:=(now() at time zone 'Asia/Ho_Chi_Minh')::date;
begin
  select jsonb_build_object(
    'schema_version',6,
    'created_at',now(),
    'products',coalesce((select jsonb_agg(to_jsonb(p) order by p.code) from public.products p),'[]'::jsonb),
    'variants',coalesce((select jsonb_agg(to_jsonb(v)) from public.variants v),'[]'::jsonb),
    'movements',coalesce((select jsonb_agg(to_jsonb(m) order by m.day desc,m.created_at desc,m.id) from public.movements m),'[]'::jsonb),
    'bulk_out_requests',coalesce((select jsonb_agg(to_jsonb(b)) from private.bulk_out_requests b),'[]'::jsonb),
    'drafts',coalesce((select jsonb_agg(to_jsonb(x)) from private.issue_drafts x),'[]'::jsonb),
    'conversions',coalesce((select jsonb_agg(to_jsonb(c)) from private.logo_conversions c),'[]'::jsonb),
    'product_images',coalesce((select jsonb_agg(jsonb_build_object('product_id',product_id,'mime_type',mime_type,'image_base64',encode(image_data,'base64'),'updated_at',updated_at) order by product_id) from private.product_images),'[]'::jsonb),
    'warehouse_pallets',coalesce((select jsonb_agg(to_jsonb(p) order by p.location_code,p.sort_order) from public.warehouse_pallets p),'[]'::jsonb),
    'warehouse_pallet_items',coalesce((select jsonb_agg(to_jsonb(i) order by i.pallet_id,i.sort_order) from public.warehouse_pallet_items i),'[]'::jsonb),
    'warehouse_layout_revision',(select revision from private.warehouse_layout_revision where singleton)
  ) into snapshot;
  if octet_length(snapshot::text)>15728640 then raise exception 'Inventory backup exceeds 15 MB; export externally'; end if;
  insert into private.inventory_backups(backup_day,payload)
  values(local_day,snapshot)
  on conflict(backup_day) do update set payload=excluded.payload,created_at=now();
  delete from private.inventory_backups where backup_day<local_day-6;
end;
$function$

commit;
