alter table public.products add column category text;
update public.products set category=case when lower(btrim(name)) like 'túi%' then 'bag' when lower(btrim(name)) like 'hộp%' or lower(btrim(name)) like 'khay%' then 'box_tray' end;
alter table public.products alter column category set not null;
alter table public.products add constraint products_category_valid check(category in ('box_tray','bag'));
create or replace function private.default_product_category() returns trigger language plpgsql security invoker set search_path='' as $$
begin
if new.category is null then new.category:=case when lower(btrim(new.name)) like 'túi%' then 'bag' else 'box_tray' end; end if;
return new;
end $$;
revoke all on function private.default_product_category() from public,anon,authenticated;
create trigger default_product_category before insert on public.products for each row execute function private.default_product_category();
create or replace function private.inventory_dispatch(p_token text,p_action text,p_data jsonb) returns jsonb language plpgsql security definer set search_path='' as $$
declare q integer; v_id uuid; m_id uuid; d date; k text; opening integer; minimum integer; affected integer; current_revision text; begin
if not private.valid_app_token(p_token) then raise exception 'Không có quyền' using errcode='42501'; end if;
perform set_config('packaging.server_token',p_token,true);
if p_action not in ('list','sync') then perform 1 from private.inventory_revision where singleton for update; end if;
case p_action
when 'list','sync' then
select revision::text into current_revision from private.inventory_revision where singleton;
if p_action='sync' and p_data->>'revision'=current_revision then return jsonb_build_object('unchanged',true,'revision',current_revision); end if;
return jsonb_build_object('revision',current_revision,'products',coalesce((select jsonb_agg(to_jsonb(p) order by p.code) from public.products p),'[]'::jsonb),'variants',coalesce((select jsonb_agg(to_jsonb(v)) from public.variants v),'[]'::jsonb),'movements',coalesce((select jsonb_agg(to_jsonb(m) order by m.day desc,m.created_at desc,m.id) from public.movements m),'[]'::jsonb));
when 'product' then
if coalesce(length(btrim(p_data->>'code')),0) not between 1 and 100 or coalesce(length(btrim(p_data->>'name')),0) not between 1 and 300 or coalesce(length(btrim(p_data->>'unit')),0) not between 1 and 50 then raise exception 'Mã, tên hoặc đơn vị không hợp lệ'; end if;
if p_data ? 'category' and coalesce(p_data->>'category','') not in ('box_tray','bag') then raise exception 'Loại sản phẩm không hợp lệ'; end if;
insert into public.products(code,name,unit,category) values(btrim(p_data->>'code'),btrim(p_data->>'name'),btrim(p_data->>'unit'),coalesce(p_data->>'category',case when lower(btrim(p_data->>'name')) like 'túi%' then 'bag' else 'box_tray' end));
when 'archive','restore' then
update public.products set archived_at=case when p_action='archive' then now() else null end where id=(p_data->>'id')::uuid;
get diagnostics affected=row_count;
if affected=0 then raise exception 'Mã sản phẩm không tồn tại'; end if;
when 'movement' then
q:=(p_data->>'qty')::integer; v_id:=(p_data->>'variant_id')::uuid; m_id:=(p_data->>'id')::uuid; d:=(p_data->>'day')::date; k:=p_data->>'kind';
if q is null or q<=0 or d is null or d>(now() at time zone 'Asia/Ho_Chi_Minh')::date or k is null or k not in ('in','out','fault') or coalesce(length(p_data->>'note'),0)>1000 then raise exception 'Giao dịch không hợp lệ'; end if;
if not exists(select 1 from public.variants v join public.products p on p.id=v.product_id where v.id=v_id and p.archived_at is null) then raise exception 'Mã đã xóa hoặc không tồn tại'; end if;
insert into public.movements(id,variant_id,kind,qty,day,note,actor) values(m_id,v_id,k,q,d,coalesce(p_data->>'note',''),null)
on conflict(id) do nothing;
if not found and not exists(select 1 from public.movements where id=m_id and variant_id=v_id and kind=k and qty=q and day=d and note=coalesce(p_data->>'note','')) then raise exception 'Mã giao dịch đã được sử dụng'; end if;
when 'note' then
if coalesce(length(p_data->>'note'),0)>1000 then raise exception 'Ghi chú tối đa 1000 ký tự'; end if;
update public.movements set note=btrim(coalesce(p_data->>'note','')) where id=(p_data->>'id')::uuid;
get diagnostics affected=row_count;
if affected=0 then raise exception 'Giao dịch không tồn tại'; end if;
when 'void' then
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