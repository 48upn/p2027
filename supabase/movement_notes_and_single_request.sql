create or replace function private.adjust_balance() returns trigger language plpgsql security definer set search_path='' as $$
declare delta integer; app_ok boolean:=private.valid_app_token(current_setting('packaging.server_token',true)); begin
if not app_ok and (auth.uid() is null or not exists(select 1 from public.members where user_id=auth.uid())) then raise exception 'Không có quyền' using errcode='42501'; end if;
if tg_op='UPDATE' and old.voided_at is not distinct from new.voided_at then
if not app_ok or old.id is distinct from new.id or old.variant_id is distinct from new.variant_id or old.kind is distinct from new.kind or old.qty is distinct from new.qty or old.day is distinct from new.day or old.created_at is distinct from new.created_at or old.actor is distinct from new.actor or old.voided_by is distinct from new.voided_by then raise exception 'Không thể sửa giao dịch'; end if;
return new;
end if;
if tg_op='INSERT' then delta:=case when new.kind='in' then new.qty else -new.qty end;
else if old.voided_at is not null or new.voided_at is null or (not app_ok and not exists(select 1 from public.members where user_id=auth.uid() and role='admin')) then raise exception 'Không thể hoàn tác'; end if; delta:=case when new.kind='in' then -new.qty else new.qty end; end if;
update public.variants set balance=balance+delta where id=new.variant_id and balance+delta>=0;
if not found then raise exception 'Tồn khả dụng không đủ'; end if; return new; end $$;
revoke all on function private.adjust_balance() from public,anon,authenticated;
create or replace function private.inventory_dispatch(p_token text,p_action text,p_data jsonb) returns jsonb language plpgsql security definer set search_path='' as $$
declare q integer; v_id uuid; m_id uuid; d date; k text; opening integer; minimum integer; affected integer; begin
if not private.valid_app_token(p_token) then raise exception 'Không có quyền' using errcode='42501'; end if;
perform set_config('packaging.server_token',p_token,true);
case p_action
when 'list' then
return jsonb_build_object('products',coalesce((select jsonb_agg(to_jsonb(p) order by p.code) from public.products p),'[]'::jsonb),'variants',coalesce((select jsonb_agg(to_jsonb(v)) from public.variants v),'[]'::jsonb),'movements',coalesce((select jsonb_agg(to_jsonb(m) order by m.day desc,m.created_at desc,m.id) from public.movements m),'[]'::jsonb));
when 'product' then
if coalesce(length(btrim(p_data->>'code')),0) not between 1 and 100 or coalesce(length(btrim(p_data->>'name')),0) not between 1 and 300 or coalesce(length(btrim(p_data->>'unit')),0) not between 1 and 50 then raise exception 'Mã, tên hoặc đơn vị không hợp lệ'; end if;
insert into public.products(code,name,unit) values(btrim(p_data->>'code'),btrim(p_data->>'name'),btrim(p_data->>'unit'));
when 'variant' then
opening:=(p_data->>'opening_stock')::integer; minimum:=(p_data->>'min_stock')::integer;
if opening is null or minimum is null or opening<0 or minimum<0 or coalesce(length(btrim(p_data->>'logo')),0) not between 1 and 100 then raise exception 'Mã con không hợp lệ'; end if;
insert into public.variants(product_id,logo,opening_stock,balance,min_stock) values((p_data->>'product_id')::uuid,btrim(p_data->>'logo'),opening,opening,minimum);
when 'movement' then
q:=(p_data->>'qty')::integer; v_id:=(p_data->>'variant_id')::uuid; m_id:=(p_data->>'id')::uuid; d:=(p_data->>'day')::date; k:=p_data->>'kind';
if q is null or q<=0 or d is null or d>(now() at time zone 'Asia/Ho_Chi_Minh')::date or k is null or k not in ('in','out','fault') or coalesce(length(p_data->>'note'),0)>1000 then raise exception 'Giao dịch không hợp lệ'; end if;
insert into public.movements(id,variant_id,kind,qty,day,note,actor) values(m_id,v_id,k,q,d,coalesce(p_data->>'note',''),null)
on conflict(id) do nothing;
if not found and not exists(select 1 from public.movements where id=m_id and variant_id=v_id and kind=k and qty=q and day=d and note=coalesce(p_data->>'note','')) then raise exception 'Mã giao dịch đã được sử dụng'; end if;
when 'note' then
if coalesce(length(p_data->>'note'),0)>1000 then raise exception 'Ghi chú tối đa 1000 ký tự'; end if;
update public.movements set note=btrim(coalesce(p_data->>'note','')) where id=(p_data->>'id')::uuid;
get diagnostics affected=row_count;
if affected=0 then raise exception 'Giao dịch không tồn tại'; end if;
when 'void' then
update public.movements set voided_at=now(),voided_by=null where id=(p_data->>'id')::uuid and voided_at is null;
get diagnostics affected=row_count;
if affected=0 then raise exception 'Giao dịch không tồn tại hoặc đã hoàn tác'; end if;
else raise exception 'Thao tác không hợp lệ';
end case;
return private.inventory_dispatch(p_token,'list','{}'::jsonb);
end $$;

revoke all on function private.inventory_dispatch(text,text,jsonb) from public,anon,authenticated;
grant execute on function private.inventory_dispatch(text,text,jsonb) to anon;