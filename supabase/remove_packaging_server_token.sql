-- Remove shared server-token authentication and open only the business RPCs.
-- Run once in the Supabase SQL Editor.

create schema if not exists private;
drop table if exists private.app_access;

drop function if exists public.packaging_api(text,text,jsonb);
drop function if exists public.packaging_warehouse_sheet_api(text,text,jsonb);

create or replace function private.valid_app_token(p_token text)
returns boolean language sql security definer volatile set search_path='' as $$
  select set_config('packaging.dispatch_authorized','1',true) is not null
$$;
revoke all on function private.valid_app_token(text) from public,anon,authenticated;

create or replace function private.adjust_balance()
returns trigger language plpgsql security definer set search_path='' as $$
declare
  delta integer;
  dispatch_authorized boolean;
begin
  dispatch_authorized:=coalesce(current_setting('packaging.dispatch_authorized',true),'')='1';

  if not dispatch_authorized and
     (auth.uid() is null or not exists (
       select 1 from public.members m where m.user_id=auth.uid()
     )) then
    raise exception 'Không có quyền' using errcode='42501';
  end if;

  if tg_op='INSERT' then
    delta:=case when new.kind='in' then new.qty else -new.qty end;
  elsif tg_op='UPDATE' then
    if old.voided_at is not null or new.voided_at is null
       or (not dispatch_authorized and not exists (
         select 1 from public.members m
         where m.user_id=auth.uid() and m.role='admin'
       )) then
      raise exception 'Không thể hoàn tác';
    end if;
    delta:=case when new.kind='in' then -new.qty else new.qty end;
  else
    raise exception 'Thao tác giao dịch không hợp lệ';
  end if;

  update public.variants
  set balance=balance+delta
  where id=new.variant_id
    and balance+delta>=0;
  if not found then
    raise exception 'Tồn khả dụng không đủ';
  end if;
  return new;
end;
$$;
revoke all on function private.adjust_balance() from public,anon,authenticated;

create or replace function public.packaging_api(p_action text,p_data jsonb default '{}'::jsonb)
returns jsonb language sql security invoker set search_path='' as $$
  select private.inventory_dispatch('',p_action,p_data)
$$;
revoke all on function public.packaging_api(text,jsonb) from public;
grant execute on function public.packaging_api(text,jsonb) to anon,authenticated;

create or replace function public.packaging_warehouse_sheet_api(p_action text,p_data jsonb default '{}'::jsonb)
returns jsonb language sql security invoker set search_path='' as $$
  select private.warehouse_sheet_dispatch('',p_action,p_data)
$$;
revoke all on function public.packaging_warehouse_sheet_api(text,jsonb) from public;
grant execute on function public.packaging_warehouse_sheet_api(text,jsonb) to anon,authenticated;

revoke all on public.movements from public,anon,authenticated;
revoke all on public.variants from public,anon,authenticated;
revoke all on public.products from public,anon,authenticated;

notify pgrst,'reload schema';
