alter table public.products add column if not exists archived_at timestamptz;
create table if not exists private.inventory_revision(singleton boolean primary key default true check(singleton), revision bigint not null default 1);
insert into private.inventory_revision(singleton) values(true) on conflict do nothing;
alter table private.inventory_revision enable row level security;
revoke all on private.inventory_revision from public,anon,authenticated;
create or replace function private.bump_inventory_revision() returns trigger language plpgsql security definer set search_path='' as $$ begin update private.inventory_revision set revision=revision+1 where singleton; return null; end $$;
revoke all on function private.bump_inventory_revision() from public,anon,authenticated;
create trigger products_revision after insert or update or delete or truncate on public.products for each statement execute function private.bump_inventory_revision();
create trigger variants_revision after insert or update or delete or truncate on public.variants for each statement execute function private.bump_inventory_revision();
create trigger movements_revision after insert or update or delete or truncate on public.movements for each statement execute function private.bump_inventory_revision();
create index if not exists movements_history_order_idx on public.movements(day desc,created_at desc,id);
alter policy self_member on public.members using(user_id=(select auth.uid()));
alter policy read_products on public.products using(exists(select 1 from public.members where user_id=(select auth.uid())));
alter policy read_variants on public.variants using(exists(select 1 from public.members where user_id=(select auth.uid())));
alter policy read_movements on public.movements using(exists(select 1 from public.members where user_id=(select auth.uid())));
alter policy add_products on public.products with check(exists(select 1 from public.members where user_id=(select auth.uid()) and role='admin'));
alter policy add_variants on public.variants with check(exists(select 1 from public.members where user_id=(select auth.uid()) and role='admin') and balance=opening_stock);
alter policy add_movements on public.movements with check(exists(select 1 from public.members where user_id=(select auth.uid())) and actor=(select auth.uid()) and voided_at is null and voided_by is null);
alter policy void_movements on public.movements using(exists(select 1 from public.members where user_id=(select auth.uid()) and role='admin') and voided_at is null) with check(exists(select 1 from public.members where user_id=(select auth.uid()) and role='admin') and voided_at is not null and voided_by=(select auth.uid()));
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
insert into public.products(code,name,unit) values(btrim(p_data->>'code'),btrim(p_data->>'name'),btrim(p_data->>'unit'));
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