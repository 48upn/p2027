alter table public.products add column if not exists sheet_received_qty integer check (sheet_received_qty>=0);
alter table public.products add column if not exists sheet_received_at timestamptz;
comment on column public.products.sheet_received_qty is 'Cumulative receipts from FM DATA column S, not verified available inventory; no logo allocation.';