begin;

create table if not exists public.warehouse_cell_labels (
  cell_key text primary key,
  cell_label text not null default '',
  updated_at timestamptz not null default now(),
  constraint warehouse_cell_labels_key_check check (
    cell_key ~ '^R([1-9]|1[0-9])C([1-9]|[1-4][0-9]|5[0-3])$'
  ),
  constraint warehouse_cell_labels_length_check check (length(cell_label)<=100)
);
alter table public.warehouse_cell_labels enable row level security;
revoke all on public.warehouse_cell_labels from public,anon,authenticated;

drop trigger if exists warehouse_cell_labels_revision on public.warehouse_cell_labels;
create trigger warehouse_cell_labels_revision
after insert or update or delete or truncate on public.warehouse_cell_labels
for each statement execute function private.bump_warehouse_layout_revision();

create or replace function private.warehouse_sheet_dispatch(p_token text,p_action text,p_data jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
  result jsonb;
  current_revision text;
  location_key text;
  v_cell_key text;
  v_cell_label text;
  labels jsonb;
begin
  if not private.valid_app_token(p_token) then raise exception 'Không có quyền' using errcode='42501'; end if;
  if p_action='list' then
    result:=private.warehouse_layout_dispatch(p_token,'list','{}'::jsonb);
  elsif p_action='save' then
    v_cell_key:=coalesce(p_data->>'cell_key','');
    v_cell_label:=btrim(coalesce(p_data->>'cell_label',''));
    if v_cell_key !~ '^R([1-9]|1[0-9])C([1-9]|[1-4][0-9]|5[0-3])$' then raise exception 'Ô bảng tính không hợp lệ'; end if;
    if length(v_cell_label)>100 then raise exception 'Nhãn ô tối đa 100 ký tự'; end if;
    location_key:=coalesce(p_data->>'location_code','');
    if location_key<>'' then
      result:=private.warehouse_layout_dispatch(p_token,'save',p_data-'cell_label'-'cell_key');
    else
      perform 1 from private.warehouse_layout_revision where singleton for update;
      select revision::text into current_revision from private.warehouse_layout_revision where singleton;
      if p_data->>'expected_revision' is distinct from current_revision then
        raise exception 'Vị trí kho vừa thay đổi, hãy tải lại trước khi lưu';
      end if;
      result:=private.warehouse_layout_dispatch(p_token,'list','{}'::jsonb);
    end if;
    if v_cell_label='' then
      delete from public.warehouse_cell_labels where warehouse_cell_labels.cell_key=v_cell_key;
    else
      insert into public.warehouse_cell_labels(cell_key,cell_label)
      values(v_cell_key,v_cell_label)
      on conflict(cell_key) do update set cell_label=excluded.cell_label,updated_at=now()
      where public.warehouse_cell_labels.cell_label is distinct from excluded.cell_label;
    end if;
    select revision::text into current_revision from private.warehouse_layout_revision where singleton;
    result:=jsonb_set(result,'{revision}',to_jsonb(current_revision),true);
  else
    raise exception 'Thao tác không hợp lệ';
  end if;
  select coalesce(jsonb_object_agg(cell_key,cell_label),'{}'::jsonb)
    into labels from public.warehouse_cell_labels;
  return jsonb_set(result,'{cell_labels}',labels,true);
end;
$$;
revoke all on function private.warehouse_sheet_dispatch(text,text,jsonb) from public,anon,authenticated;
grant execute on function private.warehouse_sheet_dispatch(text,text,jsonb) to anon;
create or replace function public.packaging_warehouse_sheet_api(p_token text,p_action text,p_data jsonb default '{}'::jsonb)
returns jsonb language sql security invoker set search_path='' as $$
  select private.warehouse_sheet_dispatch(p_token,p_action,p_data)
$$;
revoke all on function public.packaging_warehouse_sheet_api(text,text,jsonb) from public,anon,authenticated;
grant execute on function public.packaging_warehouse_sheet_api(text,text,jsonb) to anon;

create or replace function private.capture_inventory_backup()
returns void language plpgsql set search_path='' as $$
declare
  snapshot jsonb;
  local_day date:=(now() at time zone 'Asia/Ho_Chi_Minh')::date;
begin
  select jsonb_build_object(
    'schema_version',7,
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
    'warehouse_cell_labels',coalesce((select jsonb_agg(to_jsonb(c) order by c.cell_key) from public.warehouse_cell_labels c),'[]'::jsonb),
    'warehouse_layout_revision',(select revision from private.warehouse_layout_revision where singleton)
  ) into snapshot;
  if octet_length(snapshot::text)>15728640 then raise exception 'Inventory backup exceeds 15 MB; export externally'; end if;
  insert into private.inventory_backups(backup_day,payload)
  values(local_day,snapshot)
  on conflict(backup_day) do update set payload=excluded.payload,created_at=now();
  delete from private.inventory_backups where backup_day<local_day-6;
end;
$$;
notify pgrst,'reload schema';
commit;
