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


-- COFFEEWAY checkout: server-side product pricing and payment-method selection.
-- Online payment remains inactive. Run this updated SQL in Supabase SQL Editor.

create table if not exists public.product_catalog (
  id text primary key,
  name text not null,
  price numeric(12,2) not null check (price >= 0),
  active boolean not null default true,
  updated_at timestamptz not null default now()
);

insert into public.product_catalog (id, name, price, active)
values ('outin', 'OutIn Nano', 499.00, true)
on conflict (id) do update
set name = excluded.name,
    price = excluded.price,
    active = excluded.active,
    updated_at = now();

alter table public.product_catalog enable row level security;
drop policy if exists "Product catalog is publicly readable" on public.product_catalog;
create policy "Product catalog is publicly readable"
  on public.product_catalog for select
  using (true);

revoke all on table public.product_catalog from anon, authenticated;
grant select on table public.product_catalog to anon, authenticated;

alter table public.customer_orders
  add column if not exists payment_method text,
  add column if not exists payment_status text not null default 'inactive',
  add column if not exists order_status text not null default 'new';

alter table public.customer_orders
  drop constraint if exists customer_orders_payment_method_check;
alter table public.customer_orders
  add constraint customer_orders_payment_method_check
  check (payment_method is null or payment_method in ('tbc', 'bog'));

alter table public.customer_orders
  drop constraint if exists customer_orders_payment_status_check;
alter table public.customer_orders
  add constraint customer_orders_payment_status_check
  check (payment_status in ('inactive', 'pending', 'paid', 'failed', 'refunded'));

alter table public.customer_orders
  drop constraint if exists customer_orders_order_status_check;
alter table public.customer_orders
  add constraint customer_orders_order_status_check
  check (order_status in ('new', 'processing', 'with_courier', 'delivered', 'cancelled'));

drop policy if exists "Customers can create their own orders" on public.customer_orders;
revoke insert, update, delete on table public.customer_orders from anon, authenticated;
grant select on table public.customer_orders to authenticated;

create or replace function public.create_customer_order(
  p_items jsonb,
  p_customer_name text,
  p_phone text,
  p_address text,
  p_note text,
  p_payment_method text
)
returns public.customer_orders
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user_id uuid := auth.uid();
  v_item jsonb;
  v_product public.product_catalog%rowtype;
  v_quantity integer;
  v_items jsonb := '[]'::jsonb;
  v_total numeric(12,2) := 0;
  v_order public.customer_orders%rowtype;
begin
  if v_user_id is null then
    raise exception 'შეკვეთის გასაფორმებლად საჭიროა ანგარიშში შესვლა.';
  end if;

  if p_payment_method not in ('tbc', 'bog') then
    raise exception 'აირჩიე გადახდის სწორი მეთოდი.';
  end if;

  if length(trim(coalesce(p_customer_name, ''))) < 2
     or length(trim(p_customer_name)) > 80 then
    raise exception 'შეიყვანე სწორი სახელი და გვარი.';
  end if;

  if length(trim(coalesce(p_phone, ''))) < 8
     or length(trim(p_phone)) > 30 then
    raise exception 'შეიყვანე სწორი საკონტაქტო ნომერი.';
  end if;

  if length(trim(coalesce(p_address, ''))) < 5
     or length(trim(p_address)) > 240 then
    raise exception 'შეიყვანე მიწოდების სრული მისამართი.';
  end if;

  if p_note is not null and length(p_note) > 1000 then
    raise exception 'დამატებითი ინფორმაცია ზედმეტად გრძელია.';
  end if;

  if jsonb_typeof(p_items) <> 'array'
     or jsonb_array_length(p_items) = 0
     or jsonb_array_length(p_items) > 30 then
    raise exception 'კალათა ცარიელია ან შეიცავს ზედმეტ პროდუქტებს.';
  end if;

  for v_item in select value from jsonb_array_elements(p_items)
  loop
    if jsonb_typeof(v_item) <> 'object' then
      raise exception 'შეკვეთის პროდუქტის მონაცემები არასწორია.';
    end if;

    select * into v_product
    from public.product_catalog
    where id = v_item->>'id' and active = true;

    if not found then
      raise exception 'კალათაში არის მიუწვდომელი პროდუქტი.';
    end if;

    if coalesce(v_item->>'quantity', '') !~ '^[0-9]{1,2}$' then
      raise exception 'პროდუქტის რაოდენობა არასწორია.';
    end if;

    v_quantity := (v_item->>'quantity')::integer;
    if v_quantity < 1 or v_quantity > 20 then
      raise exception 'პროდუქტის რაოდენობა უნდა იყოს 1-დან 20-მდე.';
    end if;

    v_items := v_items || jsonb_build_array(jsonb_build_object(
      'id', v_product.id,
      'name', v_product.name,
      'price', v_product.price,
      'quantity', v_quantity
    ));
    v_total := v_total + (v_product.price * v_quantity);
  end loop;

  insert into public.customer_orders (
    user_id, items, total, customer_name, phone, address, note,
    payment_method, payment_status, order_status, status
  )
  values (
    v_user_id, v_items, v_total, trim(p_customer_name), trim(p_phone),
    trim(p_address), nullif(trim(coalesce(p_note, '')), ''),
    p_payment_method, 'inactive', 'new', 'მიღებულია'
  )
  returning * into v_order;

  return v_order;
end;
$$;

revoke all on function public.create_customer_order(jsonb, text, text, text, text, text) from public, anon;
grant execute on function public.create_customer_order(jsonb, text, text, text, text, text) to authenticated;
