-- Only metadata changes; stock, movements and archive state are preserved.
do $$ begin
if exists(select 1 from public.products where not ((category='bag' and name ilike 'Túi%') or (category='box_tray' and (name ilike 'Hộp%' or name ilike 'Khay%')))) then raise exception 'Unclassified product: review unit manually'; end if;
end $$;
update public.products set unit=case when category='bag' then 'Túi' when name ilike 'Khay%' then 'Khay' else 'Hộp' end where unit is distinct from (case when category='bag' then 'Túi' when name ilike 'Khay%' then 'Khay' else 'Hộp' end);
alter table public.products add constraint products_unit_category_valid check(unit is not null and ((category='bag' and unit='Túi') or (category='box_tray' and unit in ('Hộp','Khay'))));
