create or replace function private.capture_inventory_backup() returns void language plpgsql security invoker set search_path='' as $$
declare snapshot jsonb; local_day date:=(now() at time zone 'Asia/Ho_Chi_Minh')::date;
begin
select jsonb_build_object('schema_version',4,'created_at',now(),'products',coalesce((select jsonb_agg(to_jsonb(p) order by p.code) from public.products p),'[]'::jsonb),'variants',coalesce((select jsonb_agg(to_jsonb(v)) from public.variants v),'[]'::jsonb),'movements',coalesce((select jsonb_agg(to_jsonb(m) order by m.day desc,m.created_at desc,m.id) from public.movements m),'[]'::jsonb),'bulk_out_requests',coalesce((select jsonb_agg(to_jsonb(b)) from private.bulk_out_requests b),'[]'::jsonb),'drafts',coalesce((select jsonb_agg(to_jsonb(x)) from private.issue_drafts x),'[]'::jsonb),'conversions',coalesce((select jsonb_agg(to_jsonb(c)) from private.logo_conversions c),'[]'::jsonb)) into snapshot;
if octet_length(snapshot::text)>10485760 then raise exception 'Inventory backup exceeds 10 MB; export externally'; end if;
insert into private.inventory_backups(backup_day,payload) values(local_day,snapshot) on conflict(backup_day) do update set payload=excluded.payload,created_at=now();
delete from private.inventory_backups where backup_day<local_day-6;
end $$;
revoke all on function private.capture_inventory_backup() from public,anon,authenticated;
