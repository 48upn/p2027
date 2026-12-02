-- Editable warehouse cells: multiple pallets per cell, multiple SKUs per pallet.
-- Location assignments are separate from stock movements and never change inventory balances.
begin;
create table if not exists public.warehouse_pallets (
  id uuid primary key default gen_random_uuid(),
  location_code text not null,
  pallet_label text not null,
  sort_order integer not null check (sort_order between 1 and 50),
  created_at timestamptz not null default now(),
  constraint warehouse_pallets_location_check check (
    location_code ~ '^(K1-(0[1-9]|[1-4][0-9]|50)|K2-(0[1-9]|1[0-2])|K3-(0[1-9]|1[0-2])|K4-(0[1-9]|1[0-9]|2[0-4]))-T[123]$'
  ),
  constraint warehouse_pallets_label_check check (length(btrim(pallet_label)) between 1 and 40),
  constraint warehouse_pallets_location_order_unique unique(location_code, sort_order)
);
create table if not exists public.warehouse_pallet_items (
  id uuid primary key default gen_random_uuid(),
  pallet_id uuid not null references public.warehouse_pallets(id) on delete cascade,
  product_id uuid not null references public.products(id) on delete restrict,
  sort_order integer not null check (sort_order between 1 and 50),
  created_at timestamptz not null default now(),
  constraint warehouse_pallet_items_order_unique unique(pallet_id, sort_order),
  constraint warehouse_pallet_items_product_unique unique(pallet_id, product_id)
);
create index if not exists warehouse_pallets_location_idx on public.warehouse_pallets(location_code, sort_order);
create index if not exists warehouse_pallet_items_product_idx on public.warehouse_pallet_items(product_id);
alter table public.warehouse_pallets enable row level security;
alter table public.warehouse_pallet_items enable row level security;
revoke all on public.warehouse_pallets, public.warehouse_pallet_items from public, anon, authenticated;
create table if not exists private.warehouse_layout_revision (
  singleton boolean primary key default true check (singleton),
  revision bigint not null default 1
);
insert into private.warehouse_layout_revision(singleton) values(true) on conflict do nothing;
alter table private.warehouse_layout_revision enable row level security;
revoke all on private.warehouse_layout_revision from public, anon, authenticated;
create or replace function private.bump_warehouse_layout_revision()
returns trigger language plpgsql security definer set search_path='' as $$
begin
  update private.warehouse_layout_revision set revision=revision+1 where singleton;
  return null;
end;
$$;
revoke all on function private.bump_warehouse_layout_revision() from public, anon, authenticated;
drop trigger if exists warehouse_pallets_revision on public.warehouse_pallets;
create trigger warehouse_pallets_revision after insert or update or delete or truncate on public.warehouse_pallets
for each statement execute function private.bump_warehouse_layout_revision();
drop trigger if exists warehouse_pallet_items_revision on public.warehouse_pallet_items;
create trigger warehouse_pallet_items_revision after insert or update or delete or truncate on public.warehouse_pallet_items
for each statement execute function private.bump_warehouse_layout_revision();
create or replace function private.warehouse_layout_dispatch(p_token text, p_action text, p_data jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
  current_revision text; location_key text; pallet_row record; item_row record;
  pallet_id uuid; pallet_label text; product_key uuid; pallet_count integer; item_count integer; result_pallets jsonb;
begin
  if not private.valid_app_token(p_token) then raise exception 'Không có quyền' using errcode='42501'; end if;
  perform set_config('packaging.server_token',p_token,true);
  if p_action='list' then
    select revision::text into current_revision from private.warehouse_layout_revision where singleton;
  elsif p_action='save' then
    perform 1 from private.warehouse_layout_revision where singleton for update;
    select revision::text into current_revision from private.warehouse_layout_revision where singleton;
    if p_data->>'expected_revision' is distinct from current_revision then
      raise exception 'Vị trí kho vừa thay đổi, hãy tải lại trước khi lưu';
    end if;
    location_key:=coalesce(p_data->>'location_code','');
    if location_key !~ '^(K1-(0[1-9]|[1-4][0-9]|50)|K2-(0[1-9]|1[0-2])|K3-(0[1-9]|1[0-2])|K4-(0[1-9]|1[0-9]|2[0-4]))-T[123]$' then
      raise exception 'Vị trí kho không hợp lệ';
    end if;
    if jsonb_typeof(p_data->'pallets') is distinct from 'array' then raise exception 'Danh sách pallet không hợp lệ'; end if;
    pallet_count:=jsonb_array_length(p_data->'pallets');
    if pallet_count>50 then raise exception 'Một ô tối đa 50 pallet'; end if;
    delete from public.warehouse_pallets where location_code=location_key;
    for pallet_row in select value,ordinality from jsonb_array_elements(p_data->'pallets') with ordinality loop
      pallet_label:=btrim(coalesce(pallet_row.value->>'label',''));
      if length(pallet_label) not between 1 and 40 then raise exception 'Tên pallet từ 1 đến 40 ký tự'; end if;
      if jsonb_typeof(pallet_row.value->'items') is distinct from 'array' then raise exception 'Danh sách mã hàng không hợp lệ'; end if;
      item_count:=jsonb_array_length(pallet_row.value->'items');
      if item_count not between 1 and 50 then raise exception 'Mỗi pallet cần từ 1 đến 50 mã hàng'; end if;
      if exists(select 1 from jsonb_array_elements(pallet_row.value->'items') as x(value) group by value->>'product_id' having count(*)>1) then
        raise exception 'Một pallet không được lặp mã hàng';
      end if;
      insert into public.warehouse_pallets(location_code,pallet_label,sort_order)
      values(location_key,pallet_label,pallet_row.ordinality::integer) returning id into pallet_id;
      for item_row in select value,ordinality from jsonb_array_elements(pallet_row.value->'items') with ordinality loop
        if coalesce(item_row.value->>'product_id','') !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' then
          raise exception 'Mã hàng không hợp lệ';
        end if;
        product_key:=(item_row.value->>'product_id')::uuid;
        if not exists(select 1 from public.products where id=product_key and archived_at is null) then
          raise exception 'Mã hàng không tồn tại hoặc đã xóa';
        end if;
        insert into public.warehouse_pallet_items(pallet_id,product_id,sort_order)
        values(pallet_id,product_key,item_row.ordinality::integer);
      end loop;
    end loop;
    select revision::text into current_revision from private.warehouse_layout_revision where singleton;
  else
    raise exception 'Thao tác không hợp lệ';
  end if;
  select coalesce(jsonb_agg(
    jsonb_build_object(
      'id',p.id,'location_code',p.location_code,'label',p.pallet_label,'sort_order',p.sort_order,
      'items',coalesce((select jsonb_agg(jsonb_build_object('id',i.id,'product_id',i.product_id,'sort_order',i.sort_order) order by i.sort_order,i.id)
        from public.warehouse_pallet_items i where i.pallet_id=p.id),'[]'::jsonb)
    ) order by p.location_code,p.sort_order,p.id
  ),'[]'::jsonb) into result_pallets from public.warehouse_pallets p;
  return jsonb_build_object('revision',current_revision,'pallets',result_pallets);
end;
$$;
revoke all on function private.warehouse_layout_dispatch(text,text,jsonb) from public, anon, authenticated;
grant usage on schema private to anon;
grant execute on function private.warehouse_layout_dispatch(text,text,jsonb) to anon;
create or replace function public.packaging_warehouse_api(p_token text,p_action text,p_data jsonb default '{}'::jsonb)
returns jsonb language sql security invoker set search_path='' as $$
  select private.warehouse_layout_dispatch(p_token,p_action,p_data)
$$;
revoke all on function public.packaging_warehouse_api(text,text,jsonb) from public, anon, authenticated;
grant execute on function public.packaging_warehouse_api(text,text,jsonb) to anon;
notify pgrst,'reload schema';
commit;
-- Include editable warehouse locations in the daily server backup.
create or replace function private.capture_inventory_backup()
returns void
language plpgsql
set search_path=''
as $$
declare
  snapshot jsonb;
  local_day date:=(now() at time zone 'Asia/Ho_Chi_Minh')::date;
begin
  select jsonb_build_object(
    'schema_version',5,
    'created_at',now(),
    'products',coalesce((select jsonb_agg(to_jsonb(p) order by p.code) from public.products p),'[]'::jsonb),
    'variants',coalesce((select jsonb_agg(to_jsonb(v)) from public.variants v),'[]'::jsonb),
    'movements',coalesce((select jsonb_agg(to_jsonb(m) order by m.day desc,m.created_at desc,m.id) from public.movements m),'[]'::jsonb),
    'bulk_out_requests',coalesce((select jsonb_agg(to_jsonb(b)) from private.bulk_out_requests b),'[]'::jsonb),
    'drafts',coalesce((select jsonb_agg(to_jsonb(x)) from private.issue_drafts x),'[]'::jsonb),
    'conversions',coalesce((select jsonb_agg(to_jsonb(c)) from private.logo_conversions c),'[]'::jsonb),
    'warehouse_pallets',coalesce((select jsonb_agg(to_jsonb(p) order by p.location_code,p.sort_order) from public.warehouse_pallets p),'[]'::jsonb),
    'warehouse_pallet_items',coalesce((select jsonb_agg(to_jsonb(i) order by i.pallet_id,i.sort_order) from public.warehouse_pallet_items i),'[]'::jsonb),
    'warehouse_layout_revision',(select revision from private.warehouse_layout_revision where singleton)
  ) into snapshot;
  if octet_length(snapshot::text)>10485760 then raise exception 'Inventory backup exceeds 10 MB; export externally'; end if;
  insert into private.inventory_backups(backup_day,payload)
  values(local_day,snapshot)
  on conflict(backup_day) do update set payload=excluded.payload,created_at=now();
  delete from private.inventory_backups where backup_day<local_day-6;
end;
$$;
