create table private.logo_conversions(
 id uuid primary key, product_id uuid not null references public.products(id), before_qty jsonb not null, after_qty jsonb not null, note text not null default '', day date not null default ((now() at time zone 'Asia/Ho_Chi_Minh')::date), created_at timestamptz not null default now(), voided_at timestamptz
);
alter table private.logo_conversions enable row level security;
revoke all on private.logo_conversions from public,anon,authenticated;
create index logo_conversions_product_idx on private.logo_conversions(product_id,created_at desc);
create trigger logo_conversions_revision after insert or update or delete on private.logo_conversions for each statement execute function private.bump_inventory_revision();
create or replace function private.apply_logo_conversion(p_action text,p_data jsonb) returns void language plpgsql security invoker set search_path='' as $$
declare
 key_id uuid:=(p_data->>'id')::uuid;
 parent_id uuid;
 prev private.logo_conversions%rowtype;
 actual jsonb;
 target jsonb;
 supplied jsonb;
 memo text:=btrim(coalesce(p_data->>'note',''));
 total_before bigint;
 total_after bigint;
 n integer;
begin
 if key_id is null then raise exception 'Chuyển đổi không hợp lệ'; end if;
 select * into prev from private.logo_conversions where id=key_id;
 if p_action='undo_conversion' then
  if prev.id is null then raise exception 'Không tìm thấy lần chuyển đổi'; end if;
  if prev.voided_at is not null then return; end if;
  parent_id:=prev.product_id;
 elsif p_action='convert_logo' then
  parent_id:=(p_data->>'product_id')::uuid;
  supplied:=p_data->'before_qty';target:=p_data->'after_qty';
  if parent_id is null or length(memo)>1000 or jsonb_typeof(supplied) is distinct from 'object' or jsonb_typeof(target) is distinct from 'object' then raise exception 'Chuyển đổi không hợp lệ'; end if;
  if prev.id is not null then
   if prev.product_id=parent_id and prev.before_qty=supplied and prev.after_qty=target and prev.note=memo then return; end if;
   raise exception 'Mã giao dịch đã được sử dụng';
  end if;
 else raise exception 'Chuyển đổi không hợp lệ';
 end if;
 if not exists(select 1 from public.products p where p.id=parent_id and p.archived_at is null) then raise exception 'Mã đã xóa hoặc không tồn tại'; end if;
 perform 1 from public.variants v where v.product_id=parent_id order by v.id for update;
 select count(*),jsonb_object_agg(v.id::text,v.balance),sum(v.balance) into n,actual,total_before from public.variants v where v.product_id=parent_id;
 if n<>3 then raise exception 'Mã phải có đúng 3 loại logo'; end if;
 if p_action='undo_conversion' then
  select jsonb_object_agg(v.id::text,v.balance::bigint+(prev.before_qty->>v.id::text)::bigint-(prev.after_qty->>v.id::text)::bigint) into target from public.variants v where v.product_id=parent_id;
 else
  if actual is distinct from supplied then raise exception 'Tồn kho đã thay đổi, hãy mở lại'; end if;
  if (select count(*) from jsonb_object_keys(target))<>3 or exists(select 1 from public.variants v where v.product_id=parent_id and (not (target ? v.id::text) or jsonb_typeof(target->v.id::text) is distinct from 'number' or (target->>v.id::text)!~'^[0-9]{1,10}$')) then raise exception 'Chuyển đổi không hợp lệ'; end if;
 end if;
 if exists(select 1 from public.variants v where v.product_id=parent_id and ((target->>v.id::text)::bigint not between 0 and 2147483647 or (target->>v.id::text)::bigint<private.reserved_qty(v.id,null))) then raise exception 'Không đủ tồn sau khi trừ hàng giữ chỗ'; end if;
 select sum((target->>v.id::text)::bigint) into total_after from public.variants v where v.product_id=parent_id;
 if total_before is distinct from total_after then raise exception 'Tổng tồn mã cha phải giữ nguyên'; end if;
 if p_action='convert_logo' and actual=target then raise exception 'Chưa thay đổi số lượng'; end if;
 update public.variants v set balance=(target->>v.id::text)::integer where v.product_id=parent_id and v.balance<>(target->>v.id::text)::integer;
 if p_action='convert_logo' then
  insert into private.logo_conversions(id,product_id,before_qty,after_qty,note) values(key_id,parent_id,actual,target,memo);
 else
  update private.logo_conversions set voided_at=now() where id=key_id;
 end if;
end; $$;
revoke all on function private.apply_logo_conversion(text,jsonb) from public,anon,authenticated;
create or replace function private.inventory_dispatch(p_token text,p_action text,p_data jsonb) returns jsonb language plpgsql security definer set search_path='' as $$
declare q integer; v_id uuid; m_id uuid; d date; k text; opening integer; minimum integer; affected integer; current_revision text; bag_id uuid; bag_move_id uuid; paired_group uuid; box_balance integer; bag_balance integer; bulk_id uuid; stored_payload jsonb; line_count integer; draft_key uuid; begin
if not private.valid_app_token(p_token) then raise exception 'Không có quyền' using errcode='42501'; end if;
perform set_config('packaging.server_token',p_token,true);
if p_action not in ('list','sync','backup_list','backup_download') then perform 1 from private.inventory_revision where singleton for update; end if;
case p_action
when 'list','sync' then
select revision::text into current_revision from private.inventory_revision where singleton;
if p_action='sync' and p_data->>'revision'=current_revision then return jsonb_build_object('unchanged',true,'revision',current_revision); end if;
return jsonb_build_object('revision',current_revision,'products',coalesce((select jsonb_agg(to_jsonb(p) order by p.code) from public.products p),'[]'::jsonb),'variants',coalesce((select jsonb_agg(to_jsonb(v)) from public.variants v),'[]'::jsonb),'movements',coalesce((select jsonb_agg(to_jsonb(m) order by m.day desc,m.created_at desc,m.id) from public.movements m),'[]'::jsonb),'drafts',coalesce((select jsonb_agg(to_jsonb(x) order by x.updated_at desc) from private.issue_drafts x),'[]'::jsonb),'conversions',coalesce((select jsonb_agg(to_jsonb(c) order by c.created_at desc,c.id) from private.logo_conversions c),'[]'::jsonb));
when 'backup_list' then
return jsonb_build_object('backups',coalesce((select jsonb_agg(jsonb_build_object('day',backup_day,'created_at',created_at,'size_bytes',pg_column_size(payload)) order by backup_day desc) from private.inventory_backups),'[]'::jsonb));
when 'backup_download' then
select payload into stored_payload from private.inventory_backups where backup_day=(p_data->>'day')::date;
if not found then raise exception 'Không tìm thấy bản sao lưu'; end if;
return stored_payload;
when 'product' then
if coalesce(length(btrim(p_data->>'code')),0) not between 1 and 100 or coalesce(length(btrim(p_data->>'name')),0) not between 1 and 300 or coalesce(length(btrim(p_data->>'unit')),0) not between 1 and 50 then raise exception 'Mã, tên hoặc đơn vị không hợp lệ'; end if;
if p_data ? 'category' and coalesce(p_data->>'category','') not in ('box_tray','bag') then raise exception 'Loại sản phẩm không hợp lệ'; end if;
insert into public.products(code,name,unit,category) values(btrim(p_data->>'code'),btrim(p_data->>'name'),btrim(p_data->>'unit'),coalesce(p_data->>'category',case when lower(btrim(p_data->>'name')) like 'túi%' then 'bag' else 'box_tray' end));
when 'archive','restore' then
if p_action='archive' and exists(select 1 from private.issue_drafts x cross join lateral jsonb_to_recordset(x.lines) l(variant_id uuid) join public.variants v on v.id=l.variant_id where x.status='draft' and v.product_id=(p_data->>'id')::uuid) then raise exception 'Mã đang có phiếu xuất nháp'; end if;
update public.products set archived_at=case when p_action='archive' then now() else null end where id=(p_data->>'id')::uuid;
get diagnostics affected=row_count;
if affected=0 then raise exception 'Mã sản phẩm không tồn tại'; end if;
when 'convert_logo','undo_conversion' then
perform private.apply_logo_conversion(p_action,p_data);
when 'draft_save','draft_finish','draft_cancel' then
perform private.write_issue_draft(p_action,p_data);
when 'bulk_out' then
bulk_id:=(p_data->>'id')::uuid; d:=(p_data->>'day')::date;
if bulk_id is null or d is null or d>(now() at time zone 'Asia/Ho_Chi_Minh')::date or coalesce(length(p_data->>'note'),0)>1000 or jsonb_typeof(p_data->'lines') is distinct from 'array' then raise exception 'Giao dịch không hợp lệ'; end if;
line_count:=jsonb_array_length(p_data->'lines');
if line_count not between 1 and 100 then raise exception 'Chọn từ 1 đến 100 mã con'; end if;
select payload into stored_payload from private.bulk_out_requests where id=bulk_id;
if found then
 if stored_payload=p_data then return private.inventory_dispatch(p_token,'list','{}'::jsonb); end if;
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
 if (select count(*) from public.movements where paired_out_id=m_id)=2 and exists(select 1 from public.movements where id=m_id and paired_out_id=m_id and variant_id=v_id and kind='out' and qty=q and day=d and note=coalesce(p_data->>'note','')) and exists(select 1 from public.movements where id=bag_move_id and paired_out_id=m_id and variant_id=bag_id and kind='out' and qty=q and day=d and note=coalesce(p_data->>'note','')) then return private.inventory_dispatch(p_token,'list','{}'::jsonb); end if;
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
 return private.inventory_dispatch(p_token,'list','{}'::jsonb);
end if;
select bulk_out_id into bulk_id from public.movements where id=(p_data->>'id')::uuid and voided_at is null;
if bulk_id is not null then
 if exists(select 1 from public.movements m join public.variants v on v.id=m.variant_id join public.products p on p.id=v.product_id where m.bulk_out_id=bulk_id and p.archived_at is not null) then raise exception 'Khôi phục mã trước khi hoàn tác'; end if;
 update public.movements set voided_at=now(),voided_by=null where bulk_out_id=bulk_id and voided_at is null;
 return private.inventory_dispatch(p_token,'list','{}'::jsonb);
end if;
select paired_out_id into paired_group from public.movements where id=(p_data->>'id')::uuid and voided_at is null;
if paired_group is not null then
 if (select count(*) from public.movements where paired_out_id=paired_group and voided_at is null)<>2 then raise exception 'Giao dịch kèm túi không còn đầy đủ'; end if;
 if exists(select 1 from public.movements m join public.variants v on v.id=m.variant_id join public.products p on p.id=v.product_id where m.paired_out_id=paired_group and p.archived_at is not null) then raise exception 'Khôi phục mã trước khi hoàn tác'; end if;
 update public.movements set voided_at=now(),voided_by=null where paired_out_id=paired_group and voided_at is null;
 return private.inventory_dispatch(p_token,'list','{}'::jsonb);
end if;
if exists(select 1 from public.movements m join public.variants v on v.id=m.variant_id join public.products p on p.id=v.product_id where m.id=(p_data->>'id')::uuid and p.archived_at is not null) then raise exception 'Khôi phục mã trước khi hoàn tác'; end if;
update public.movements set voided_at=now(),voided_by=null where id=(p_data->>'id')::uuid and voided_at is null;
get diagnostics affected=row_count;
if affected=0 then raise exception 'Giao dịch không tồn tại hoặc đã hoàn tác'; end if;
else raise exception 'Thao tác không hợp lệ';
end case;
return private.inventory_dispatch(p_token,'list','{}'::jsonb);
end $$;

revoke all on function private.inventory_dispatch(text,text,jsonb) from public,anon,authenticated;
grant execute on function private.inventory_dispatch(text,text,jsonb) to anon;