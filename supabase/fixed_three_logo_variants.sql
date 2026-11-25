-- Every product has exactly the same three packaging variants.
alter table public.variants add constraint variants_fixed_logo check(logo in ('Không logo','Logo Tết','Logo Tết + FM'));
create or replace function private.create_default_variants() returns trigger language plpgsql security invoker set search_path='' as $$
begin
  insert into public.variants(product_id,logo,opening_stock,balance,min_stock)
  select new.id,x.logo,0,0,50 from (values ('Không logo'),('Logo Tết'),('Logo Tết + FM')) as x(logo)
  on conflict(product_id,logo) do nothing;
  return new;
end $$;
revoke all on function private.create_default_variants() from public,anon,authenticated;
create trigger create_default_variants after insert on public.products for each row execute function private.create_default_variants();
insert into public.variants(product_id,logo,opening_stock,balance,min_stock)
select p.id,x.logo,0,0,50 from public.products p cross join (values ('Không logo'),('Logo Tết'),('Logo Tết + FM')) as x(logo)
on conflict(product_id,logo) do nothing;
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