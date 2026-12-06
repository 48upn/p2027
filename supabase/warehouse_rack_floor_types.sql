begin;

alter table public.warehouse_pallets
  drop constraint if exists warehouse_pallets_location_check;
alter table public.warehouse_pallets
  drop constraint if exists warehouse_pallets_sort_order_check;
update public.warehouse_pallets
set location_code=left(location_code,2)||'-01-D'
where location_code ~ '^K[1-4]-D$';
alter table public.warehouse_pallets
  add constraint warehouse_pallets_location_check check (
    location_code ~ '^((K1-(0[1-9]|[1-4][0-9]|50)|K2-(0[1-9]|1[0-2])|K3-(0[1-9]|1[0-2])|K4-(0[1-9]|1[0-9]|2[0-4]))(-T[123]|-D))$'
  );
alter table public.warehouse_pallets
  add constraint warehouse_pallets_sort_order_check check (
    (location_code like '%-D' and sort_order between 1 and 5)
    or (location_code not like '%-D' and sort_order=1)
  );

create or replace function private.warehouse_layout_dispatch(p_token text, p_action text, p_data jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
  current_revision text; location_key text; pallet_row record; item_row record;
  pallet_id uuid; pallet_label text; product_key uuid; pallet_count integer; item_count integer;
  pallet_limit integer; result_pallets jsonb;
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
    if location_key !~ '^((K1-(0[1-9]|[1-4][0-9]|50)|K2-(0[1-9]|1[0-2])|K3-(0[1-9]|1[0-2])|K4-(0[1-9]|1[0-9]|2[0-4]))(-T[123]|-D))$' then
      raise exception 'Vị trí kho không hợp lệ';
    end if;
    if jsonb_typeof(p_data->'pallets') is distinct from 'array' then raise exception 'Danh sách pallet không hợp lệ'; end if;
    pallet_count:=jsonb_array_length(p_data->'pallets');
    pallet_limit:=case when location_key like '%-D' then 5 else 1 end;
    if pallet_count>pallet_limit then
      if location_key like '%-D' then raise exception 'Mỗi bay tối đa 5 pallet phía trước';
      else raise exception 'Mỗi tầng kệ chỉ chứa 1 pallet'; end if;
    end if;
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
        if not exists(select 1 from public.products where id=product_key) then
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

create or replace function private.warehouse_sheet_dispatch(p_token text,p_action text,p_data jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
  result jsonb;
  current_revision text;
  location_key text;
  bay_code text;
  group_code text;
  bay_number integer;
  tier_number integer;
  tier_name text;
  tier_location text;
  tier_cell_key text;
  tier_row integer;
  tier_column integer;
  tier_data jsonb;
  tier_pallet jsonb;
  header_cell_key text;
  header_cell_label text;
  header_row integer;
  header_column integer;
  v_cell_key text;
  v_cell_label text;
  is_bay boolean;
  labels jsonb;
begin
  if not private.valid_app_token(p_token) then raise exception 'Không có quyền' using errcode='42501'; end if;
  if p_action='list' then
    result:=private.warehouse_layout_dispatch(p_token,'list','{}'::jsonb);
  elsif p_action='save' then
    is_bay:=coalesce(p_data->>'kind'='bay',false);
    if is_bay then
      bay_code:=coalesce(p_data->>'bay_code','');
      if bay_code !~ '^((K1-(0[1-9]|[1-4][0-9]|50))|(K2-(0[1-9]|1[0-2]))|(K3-(0[1-9]|1[0-2]))|(K4-(0[1-9]|1[0-9]|2[0-4])))$' then
        raise exception 'Mã bay không hợp lệ';
      end if;
      if jsonb_typeof(p_data->'tiers') is distinct from 'object' then raise exception 'Dữ liệu tầng kệ không hợp lệ'; end if;
      if jsonb_typeof(p_data->'floor_pallets') is distinct from 'array' then raise exception 'Dãy pallet phía trước không hợp lệ'; end if;
      if jsonb_array_length(p_data->'floor_pallets')>5 then raise exception 'Mỗi bay tối đa 5 pallet phía trước'; end if;
      perform 1 from private.warehouse_layout_revision where singleton for update;
      select revision::text into current_revision from private.warehouse_layout_revision where singleton;
      if p_data->>'expected_revision' is distinct from current_revision then
        raise exception 'Vị trí kho vừa thay đổi, hãy tải lại trước khi lưu';
      end if;
      group_code:=left(bay_code,2);
      bay_number:=substring(bay_code from 4)::integer;
      if group_code='K1' then header_row:=1;header_column:=bay_number+1;
      elsif group_code='K2' then header_row:=11;header_column:=bay_number+1;
      elsif group_code='K3' then header_row:=19;header_column:=bay_number+1;
      else header_row:=19;header_column:=bay_number+15;
      end if;
      header_cell_key:='R'||header_row||'C'||header_column;
      if p_data->>'bay_cell_key' is distinct from header_cell_key then raise exception 'Ô bảng tính không hợp lệ'; end if;
      header_cell_label:=btrim(coalesce(p_data->>'bay_cell_label',''));
      if length(header_cell_label)>100 then raise exception 'Nhãn ô tối đa 100 ký tự'; end if;
      for tier_number in 1..3 loop
        tier_name:='T'||tier_number;
        tier_data:=p_data->'tiers'->tier_name;
        if jsonb_typeof(tier_data) is distinct from 'object' then raise exception 'Dữ liệu tầng kệ không hợp lệ'; end if;
        if jsonb_typeof(tier_data->'pallets') is distinct from 'array' then raise exception 'Danh sách pallet không hợp lệ'; end if;
        if jsonb_array_length(tier_data->'pallets')>1 then raise exception 'Mỗi tầng kệ chỉ chứa 1 pallet'; end if;
        for tier_pallet in select value from jsonb_array_elements(tier_data->'pallets') loop
          if jsonb_typeof(tier_pallet->'items') is distinct from 'array' then raise exception 'Mỗi tầng chỉ được gán đúng 1 mã hàng'; end if;
          if jsonb_array_length(tier_pallet->'items')<>1 then raise exception 'Mỗi tầng chỉ được gán đúng 1 mã hàng'; end if;
        end loop;
        if length(btrim(coalesce(tier_data->>'cell_label','')))>100 then raise exception 'Nhãn ô tối đa 100 ký tự'; end if;
        if group_code='K1' then tier_column:=bay_number+1;tier_row:=2+(3-tier_number);
        elsif group_code='K2' then tier_column:=bay_number+1;tier_row:=12+(3-tier_number);
        elsif group_code='K3' then tier_column:=bay_number+1;tier_row:=16+(3-tier_number);
        else tier_column:=bay_number+15;tier_row:=16+(3-tier_number);
        end if;
        tier_cell_key:='R'||tier_row||'C'||tier_column;
        if tier_data->>'cell_key' is distinct from tier_cell_key then raise exception 'Ô bảng tính không hợp lệ'; end if;
        tier_location:=bay_code||'-T'||tier_number;
        result:=private.warehouse_layout_dispatch(p_token,'save',jsonb_build_object(
          'expected_revision',current_revision,
          'location_code',tier_location,
          'pallets',tier_data->'pallets'
        ));
        current_revision:=result->>'revision';
      end loop;
      result:=private.warehouse_layout_dispatch(p_token,'save',jsonb_build_object(
        'expected_revision',current_revision,
        'location_code',bay_code||'-D',
        'pallets',p_data->'floor_pallets'
      ));
      for tier_number in 1..3 loop
        tier_name:='T'||tier_number;
        tier_data:=p_data->'tiers'->tier_name;
        tier_cell_key:=tier_data->>'cell_key';
        v_cell_label:=btrim(coalesce(tier_data->>'cell_label',''));
        if v_cell_label='' then
          delete from public.warehouse_cell_labels where warehouse_cell_labels.cell_key=tier_cell_key;
        else
          insert into public.warehouse_cell_labels(cell_key,cell_label)
          values(tier_cell_key,v_cell_label)
          on conflict(cell_key) do update set cell_label=excluded.cell_label,updated_at=now()
          where public.warehouse_cell_labels.cell_label is distinct from excluded.cell_label;
        end if;
      end loop;
      if header_cell_label='' then
        delete from public.warehouse_cell_labels where warehouse_cell_labels.cell_key=header_cell_key;
      else
        insert into public.warehouse_cell_labels(cell_key,cell_label)
        values(header_cell_key,header_cell_label)
        on conflict(cell_key) do update set cell_label=excluded.cell_label,updated_at=now()
        where public.warehouse_cell_labels.cell_label is distinct from excluded.cell_label;
      end if;
      select revision::text into current_revision from private.warehouse_layout_revision where singleton;
      result:=jsonb_set(result,'{revision}',to_jsonb(current_revision),true);
    else
      v_cell_key:=coalesce(p_data->>'cell_key','');
      v_cell_label:=btrim(coalesce(p_data->>'cell_label',''));
      if v_cell_key !~ '^R([1-9]|1[0-9])C([1-9]|[1-4][0-9]|5[0-3])$' then raise exception 'Ô bảng tính không hợp lệ'; end if;
      if length(v_cell_label)>100 then raise exception 'Nhãn ô tối đa 100 ký tự'; end if;
      location_key:=coalesce(p_data->>'location_code','');
      if location_key<>'' then
        result:=private.warehouse_layout_dispatch(p_token,'save',p_data-'cell_label'-'cell_key'-'kind');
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
      perform 1 from private.warehouse_layout_revision where singleton for update;
      select revision::text into current_revision from private.warehouse_layout_revision where singleton;
      result:=jsonb_set(result,'{revision}',to_jsonb(current_revision),true);
    end if;
  else
    raise exception 'Thao tác không hợp lệ';
  end if;
  select coalesce(jsonb_object_agg(cell_key,cell_label),'{}'::jsonb)
    into labels from public.warehouse_cell_labels;
  return jsonb_set(result,'{cell_labels}',labels,true);
end;
$$;

revoke all on function private.warehouse_layout_dispatch(text,text,jsonb) from public,anon,authenticated;
grant execute on function private.warehouse_layout_dispatch(text,text,jsonb) to anon;
revoke all on function private.warehouse_sheet_dispatch(text,text,jsonb) from public,anon,authenticated;
grant execute on function private.warehouse_sheet_dispatch(text,text,jsonb) to anon;
notify pgrst,'reload schema';
commit;
