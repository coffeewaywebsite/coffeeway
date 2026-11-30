-- COFFEEWAY customer accounts and order history
-- Run this entire file once in Supabase Dashboard -> SQL Editor -> New query.

create table if not exists public.customer_accounts (
  user_id uuid primary key references auth.users(id) on delete cascade,
  full_name text,
  phone text,
  favorites jsonb not null default '[]'::jsonb,
  cart jsonb not null default '[]'::jsonb,
  addresses jsonb not null default '[]'::jsonb,
  updated_at timestamptz not null default now()
);

create table if not exists public.customer_orders (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  order_number text not null unique default (
    'CW-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 8))
  ),
  status text not null default 'მიღებულია',
  items jsonb not null,
  total numeric(12,2) not null check (total >= 0),
  customer_name text not null,
  phone text not null,
  address text not null,
  note text,
  created_at timestamptz not null default now()
);

create index if not exists customer_orders_user_created_idx
  on public.customer_orders (user_id, created_at desc);

alter table public.customer_accounts enable row level security;
alter table public.customer_orders enable row level security;

drop policy if exists "Customers can view their own account" on public.customer_accounts;
create policy "Customers can view their own account"
  on public.customer_accounts for select
  using (auth.uid() = user_id);

drop policy if exists "Customers can create their own account" on public.customer_accounts;
create policy "Customers can create their own account"
  on public.customer_accounts for insert
  with check (auth.uid() = user_id);

drop policy if exists "Customers can update their own account" on public.customer_accounts;
create policy "Customers can update their own account"
  on public.customer_accounts for update
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id);

drop policy if exists "Customers can view their own orders" on public.customer_orders;
create policy "Customers can view their own orders"
  on public.customer_orders for select
  using (auth.uid() = user_id);

drop policy if exists "Customers can create their own orders" on public.customer_orders;
create policy "Customers can create their own orders"
  on public.customer_orders for insert
  with check (auth.uid() = user_id);

-- Explicitly deny anonymous access; authenticated users remain restricted by RLS.
revoke all on table public.customer_accounts from anon;
revoke all on table public.customer_orders from anon;

grant select, insert, update on public.customer_accounts to authenticated;
grant select, insert on public.customer_orders to authenticated;
