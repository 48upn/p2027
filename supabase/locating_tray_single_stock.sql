-- Locating trays are one stock item per product; they do not have logo variants.
begin;

create or replace function private.create_default_variants()
returns trigger language plpgsql set search_path to ''
as $$
begin
 if new.category='locating_tray' then
  insert into public.variants(product_id,logo,opening_stock,balance,min_stock)
  values(new.id,'Không logo',0,0,50)
  on conflict(product_id,logo) do nothing;
 else
  insert into public.variants(product_id,logo,opening_stock,balance,min_stock)
  select new.id,x.logo,0,0,50 from (values ('Không logo'),('Logo Tết'),('Logo Tết + FM')) x(logo)
  on conflict(product_id,logo) do nothing;
 end if;
 return new;
end $$;

create or replace function private.normalize_category_variants()
returns trigger language plpgsql set search_path to ''
as $$
declare total_balance integer; total_opening integer;
begin
 if new.category='locating_tray' and old.category is distinct from new.category then
  if exists(select 1 from public.variants v join public.movements m on m.variant_id=v.id where v.product_id=new.id and v.logo<>'Không logo') then
   raise exception 'Không thể đổi sang khay định vị vì mã logo đã có lịch sử giao dịch';
  end if;
  select coalesce(sum(balance),0),coalesce(sum(opening_stock),0)
   into total_balance,total_opening from public.variants where product_id=new.id;
  insert into public.variants(product_id,logo,opening_stock,balance,min_stock)
   values(new.id,'Không logo',total_opening,total_balance,50)
   on conflict(product_id,logo) do update set opening_stock=excluded.opening_stock,balance=excluded.balance,min_stock=50;
  delete from public.variants where product_id=new.id and logo<>'Không logo';
 elsif new.category<>'locating_tray' and old.category is distinct from new.category then
  insert into public.variants(product_id,logo,opening_stock,balance,min_stock)
   select new.id,x.logo,0,0,50 from (values ('Không logo'),('Logo Tết'),('Logo Tết + FM')) x(logo)
   on conflict(product_id,logo) do nothing;
 end if;
 return new;
end $$;

drop trigger if exists products_normalize_category_variants on public.products;
create trigger products_normalize_category_variants
after update of category on public.products
for each row execute function private.normalize_category_variants();

do $$ begin
 if exists(select 1 from public.products p join public.variants v on v.product_id=p.id join public.movements m on m.variant_id=v.id where p.category='locating_tray' and v.logo<>'Không logo') then
  raise exception 'Khay định vị có lịch sử giao dịch ở biến thể logo; cần đối soát trước khi gộp';
 end if;
end $$;

create temporary table tray_sheet_import(code text primary key,name text,qty integer) on commit drop;
insert into tray_sheet_import values
('N0004389','Khay định vị Healthy Essence B.2701/R.2701 size M',30),
('N0004432','Khay định vị Delightful B.2701/R.2701 size M xếp',400),
('N0004391','Khay định vị Delightful R.2703/Glory Celebration R.2701/Majestic Rise R.2703 size M',0),
('N0004392','Khay định vị Delightful R.2704 size M',0),
('N0004393','Khay định vị Delightful R.2705 size M',0),
('N0004394','Khay định vị + rượu Delightful R.2708 size M',0),
('N0004434','Khay định vị Delightful B.2704/Delightful R.2709/Golden Prestige R.2704 size M',1600),
('N0004396','Khay định vị Scarlet Spring R.2701 size M',0),
('N0004397','Khay định vị Scarlet Spring R.2703 size M',0),
('N0004398','Khay định vị Jade Elegance R.2701 size M',0),
('N0004399','Khay định vị Jade Elegance R.2702 size M',0),
('N0004400','Khay định vị Majestic Rise R.2701 size M',0),
('N0004438','Khay định vị Graceful Future B.2701/R.2702 size M',0),
('N0004402','Khay định vị Graceful Future R.2701 size M',0),
('N0004403','Khay định vị + rượu Graceful Future R.2704 size M',0),
('N0004404','Khay định vị Graceful Future R.2708 size M',0),
('N0004405','Khay định vị Golden Prestige R.2702 size M',0),
('N0004406','Khay định vị Golden Prestige R.2703 size M',0),
('N0004407','Khay định vị Golden Prestige R.2707 size M',0),
('N0004408','Khay định vị Glory Celebration R.2702 size M',0),
('N0004409','Khay định vị Glory Celebration R.2706 size M',0),
('N0004433','Khay định vị Delightful B.2701/Grand Bliss R.2701 size M',0),
('N0004440','Khay định vị Grand Bliss B.2701/R.2703 size M',800),
('N0004441','Khay định vị Grand Bliss B.2702/R.2704 size M',1000),
('N0004413','Khay định vị + rượu Grand Bliss R.2705 size M',0),
('N0004414','Khay định vị Glory Celebration B.2701/R.2708/Hasan size M',519),
('N0004437','Khay định vị Harmony Bloom B.2701/R.2702 size M',0),
('N0004416','Khay đinh vị Giọt nắng size M',50),
('N0004442','Khay định vị Healthy Essence B.2702/R.2702 size L',0),
('N0004443','Khay định vị Delightful B.2702/R.2716 size L',200),
('N0004419','Khay định vị Delightful R.2713 size L',0),
('N0004420','Khay định vị Delightful R.2714 size L',0),
('N0004421','Khay định vị Harmony Bloom R.2709 size L',0),
('N0004422','Khay định vị Golden Prestige R.2710/Fortune Heritage R.2702/Royal Phoenix R.2701 size L',1039),
('N0004423','Khay định vị Golden Prestige R.2710 size L',0),
('N0004424','Khay định vị Grand Bliss R.2708 size L',0),
('N0004425','Khay định vị Fortune Heritage R.2701 size L',0),
('N0004426','Khay đinh vị Daily Wine size L',2239),
('N0004427','Khay định vị Graceful Future R.2711/ R.2712/R.2713 size XL (phải)',818),
('N0004428','Khay định vị Graceful Future R.2711 size XL (trái)',0),
('N0004429','Khay định vị Graceful Future R.2712 size XL (trái)',0),
('N0004430','Khay định vị Hasan size XL (trái)',148),
('N0004431','Khay định vị Hasan size XL (phải)',150),
('N0004155','Vách ngăn hộp M Tết 2027',5018),
('N0004158','Vách ngăn hộp L Tết 2027',0),
('N0004163','Vách ngăn chữ U hộp XL Tết 2027',0),
('N0004161','Vách ngăn hộp XL Tết 2027',0);

insert into public.products(code,name,unit,category,sheet_received_qty,sheet_received_at)
select code,name,'Khay','locating_tray',qty,now() from tray_sheet_import
on conflict(code) do update set name=excluded.name,unit='Khay',category='locating_tray',
 sheet_received_qty=excluded.sheet_received_qty,sheet_received_at=now();

with totals as (
 select v.product_id,sum(v.balance)::integer balance,sum(v.opening_stock)::integer opening_stock
 from public.variants v join public.products p on p.id=v.product_id
 where p.category='locating_tray' group by v.product_id
)
update public.variants v set balance=t.balance,opening_stock=t.opening_stock,min_stock=50
from totals t where v.product_id=t.product_id and v.logo='Không logo';

delete from public.variants v using public.products p
where p.id=v.product_id and p.category='locating_tray' and v.logo<>'Không logo';

update public.variants v set opening_stock=s.qty,balance=s.qty,min_stock=50
from public.products p join tray_sheet_import s on s.code=p.code
where v.product_id=p.id and v.logo='Không logo';

commit;
