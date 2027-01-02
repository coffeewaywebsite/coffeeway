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


-- COFFEEWAY secure customer support messenger (v1)
-- Customer access uses a per-browser unguessable token via SECURITY DEFINER RPCs.
-- Admin access is restricted to the authenticated email v.zumbadze@icloud.com.
create table if not exists public.cw_chat_conversations (
  id uuid primary key default gen_random_uuid(),
  access_token uuid not null unique,
  customer_name text not null,
  phone text not null,
  status text not null default 'open' check (status in ('open','closed')),
  folder text not null default 'inbox' check (folder in ('inbox','archive','trash')),
  admin_unread boolean not null default false,
  customer_unread boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  last_message_at timestamptz not null default now()
);
create index if not exists cw_chat_conversations_folder_recent_idx
  on public.cw_chat_conversations(folder,last_message_at desc);
create table if not exists public.cw_chat_messages (
  id uuid primary key default gen_random_uuid(),
  conversation_id uuid not null references public.cw_chat_conversations(id) on delete cascade,
  sender text not null check (sender in ('customer','admin')),
  body text not null check (length(trim(body)) between 1 and 2000),
  created_at timestamptz not null default now()
);
create index if not exists cw_chat_messages_conversation_created_idx
  on public.cw_chat_messages(conversation_id,created_at);

alter table public.cw_chat_conversations enable row level security;
alter table public.cw_chat_messages enable row level security;
revoke all on public.cw_chat_conversations from anon, authenticated;
revoke all on public.cw_chat_messages from anon, authenticated;
grant usage on schema public to anon, authenticated;

create or replace function public.cw_chat_start(p_token uuid,p_name text,p_phone text)
returns uuid language plpgsql security definer set search_path=public,pg_temp as $$
declare v_id uuid;
begin
  if p_token is null or length(trim(coalesce(p_name,''))) not between 2 and 80
     or length(trim(coalesce(p_phone,''))) not between 8 and 30 then
    raise exception 'მონაცემები არასწორია.';
  end if;
  select id into v_id from public.cw_chat_conversations where access_token=p_token and folder <> 'trash';
  if v_id is null then
    insert into public.cw_chat_conversations(access_token,customer_name,phone)
    values(p_token,trim(p_name),trim(p_phone)) returning id into v_id;
  else
    update public.cw_chat_conversations set customer_name=trim(p_name),phone=trim(p_phone),updated_at=now()
    where id=v_id;
  end if;
  return v_id;
end $$;

create or replace function public.cw_chat_customer_history(p_token uuid)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare v_conv public.cw_chat_conversations%rowtype; v_messages jsonb;
begin
  select * into v_conv from public.cw_chat_conversations where access_token=p_token and folder <> 'trash';
  if not found then return null; end if;
  update public.cw_chat_conversations set customer_unread=false where id=v_conv.id;
  select coalesce(jsonb_agg(jsonb_build_object('id',m.id,'sender',m.sender,'body',m.body,'created_at',m.created_at) order by m.created_at),'[]'::jsonb)
  into v_messages from public.cw_chat_messages m where m.conversation_id=v_conv.id;
  return jsonb_build_object('conversation',to_jsonb(v_conv),'messages',v_messages);
end $$;

create or replace function public.cw_chat_customer_send(p_token uuid,p_body text)
returns uuid language plpgsql security definer set search_path=public,pg_temp as $$
declare v_conv public.cw_chat_conversations%rowtype; v_id uuid;
begin
  if length(trim(coalesce(p_body,''))) not between 1 and 2000 then raise exception 'შეტყობინება ცარიელია ან ზედმეტად გრძელია.'; end if;
  select * into v_conv from public.cw_chat_conversations where access_token=p_token and folder <> 'trash' for update;
  if not found then raise exception 'საუბარი ვერ მოიძებნა.'; end if;
  insert into public.cw_chat_messages(conversation_id,sender,body) values(v_conv.id,'customer',trim(p_body)) returning id into v_id;
  update public.cw_chat_conversations set status='open',folder='inbox',admin_unread=true,updated_at=now(),last_message_at=now() where id=v_conv.id;
  return v_id;
end $$;

create or replace function public.cw_chat_admin_list(p_folder text default 'inbox')
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare v_email text := lower(coalesce(auth.jwt()->>'email','')); v_result jsonb;
begin
  if v_email <> 'v.zumbadze@icloud.com' then raise exception 'წვდომა აკრძალულია.'; end if;
  if p_folder not in ('inbox','archive','trash') then raise exception 'საქაღალდე არასწორია.'; end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',c.id,'customer_name',c.customer_name,'phone',c.phone,'status',c.status,'folder',c.folder,
    'admin_unread',c.admin_unread,'customer_unread',c.customer_unread,
    'last_message_at',c.last_message_at,'last_message',coalesce((select m.body from public.cw_chat_messages m where m.conversation_id=c.id order by m.created_at desc limit 1),'')
  ) order by c.last_message_at desc),'[]'::jsonb)
  into v_result from public.cw_chat_conversations c where c.folder=p_folder;
  return v_result;
end $$;

create or replace function public.cw_chat_admin_history(p_conversation uuid)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare v_email text := lower(coalesce(auth.jwt()->>'email','')); v_result jsonb;
begin
  if v_email <> 'v.zumbadze@icloud.com' then raise exception 'წვდომა აკრძალულია.'; end if;
  update public.cw_chat_conversations set admin_unread=false where id=p_conversation;
  select coalesce(jsonb_agg(jsonb_build_object('id',m.id,'sender',m.sender,'body',m.body,'created_at',m.created_at) order by m.created_at),'[]'::jsonb)
  into v_result from public.cw_chat_messages m where m.conversation_id=p_conversation;
  return v_result;
end $$;

create or replace function public.cw_chat_admin_send(p_conversation uuid,p_body text)
returns uuid language plpgsql security definer set search_path=public,pg_temp as $$
declare v_email text := lower(coalesce(auth.jwt()->>'email','')); v_id uuid;
begin
  if v_email <> 'v.zumbadze@icloud.com' then raise exception 'წვდომა აკრძალულია.'; end if;
  if length(trim(coalesce(p_body,''))) not between 1 and 2000 then raise exception 'შეტყობინება ცარიელია ან ზედმეტად გრძელია.'; end if;
  if not exists(select 1 from public.cw_chat_conversations where id=p_conversation and folder <> 'trash') then raise exception 'საუბარი ვერ მოიძებნა.'; end if;
  insert into public.cw_chat_messages(conversation_id,sender,body) values(p_conversation,'admin',trim(p_body)) returning id into v_id;
  update public.cw_chat_conversations set status='open',customer_unread=true,updated_at=now(),last_message_at=now() where id=p_conversation;
  return v_id;
end $$;

create or replace function public.cw_chat_admin_action(p_conversation uuid,p_action text)
returns boolean language plpgsql security definer set search_path=public,pg_temp as $$
declare v_email text := lower(coalesce(auth.jwt()->>'email',''));
begin
  if v_email <> 'v.zumbadze@icloud.com' then raise exception 'წვდომა აკრძალულია.'; end if;
  if p_action='close' then update public.cw_chat_conversations set status='closed',updated_at=now() where id=p_conversation and folder <> 'trash';
  elsif p_action='reopen' then update public.cw_chat_conversations set status='open',folder='inbox',updated_at=now() where id=p_conversation;
  elsif p_action='archive' then update public.cw_chat_conversations set folder='archive',updated_at=now() where id=p_conversation and folder <> 'trash';
  elsif p_action='unarchive' then update public.cw_chat_conversations set folder='inbox',updated_at=now() where id=p_conversation and folder='archive';
  elsif p_action='trash' then update public.cw_chat_conversations set folder='trash',updated_at=now() where id=p_conversation;
  elsif p_action='purge' then delete from public.cw_chat_conversations where id=p_conversation and folder='trash';
  else raise exception 'მოქმედება არასწორია.'; end if;
  return found;
end $$;

revoke all on function public.cw_chat_start(uuid,text,text) from public;
revoke all on function public.cw_chat_customer_history(uuid) from public;
revoke all on function public.cw_chat_customer_send(uuid,text) from public;
revoke all on function public.cw_chat_admin_list(text) from public;
revoke all on function public.cw_chat_admin_history(uuid) from public;
revoke all on function public.cw_chat_admin_send(uuid,text) from public;
revoke all on function public.cw_chat_admin_action(uuid,text) from public;
grant execute on function public.cw_chat_start(uuid,text,text) to anon,authenticated;
grant execute on function public.cw_chat_customer_history(uuid) to anon,authenticated;
grant execute on function public.cw_chat_customer_send(uuid,text) to anon,authenticated;
grant execute on function public.cw_chat_admin_list(text) to authenticated;
grant execute on function public.cw_chat_admin_history(uuid) to authenticated;
grant execute on function public.cw_chat_admin_send(uuid,text) to authenticated;
grant execute on function public.cw_chat_admin_action(uuid,text) to authenticated;


-- Manager inbox refinements: separate closed/unread folders and invalidate guest token on trash.
create or replace function public.cw_chat_admin_list(p_folder text default 'inbox')
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare v_email text := lower(coalesce(auth.jwt()->>'email','')); v_result jsonb;
begin
  if v_email <> 'v.zumbadze@icloud.com' then raise exception 'წვდომა აკრძალულია.'; end if;
  if p_folder not in ('inbox','unread','closed','archive','trash') then raise exception 'საქაღალდე არასწორია.'; end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',c.id,'customer_name',c.customer_name,'phone',c.phone,'status',c.status,'folder',c.folder,
    'admin_unread',c.admin_unread,'customer_unread',c.customer_unread,
    'last_message_at',c.last_message_at,'last_message',coalesce((select m.body from public.cw_chat_messages m where m.conversation_id=c.id order by m.created_at desc limit 1),'')
  ) order by c.last_message_at desc),'[]'::jsonb)
  into v_result from public.cw_chat_conversations c
  where (p_folder='archive' and c.folder='archive')
     or (p_folder='trash' and c.folder='trash')
     or (p_folder='inbox' and c.folder='inbox' and c.status='open')
     or (p_folder='closed' and c.folder='inbox' and c.status='closed')
     or (p_folder='unread' and c.folder='inbox' and c.admin_unread=true);
  return v_result;
end $$;

create or replace function public.cw_chat_admin_action(p_conversation uuid,p_action text)
returns boolean language plpgsql security definer set search_path=public,pg_temp as $$
declare v_email text := lower(coalesce(auth.jwt()->>'email',''));
begin
  if v_email <> 'v.zumbadze@icloud.com' then raise exception 'წვდომა აკრძალულია.'; end if;
  if p_action='close' then update public.cw_chat_conversations set status='closed',updated_at=now() where id=p_conversation and folder <> 'trash';
  elsif p_action='reopen' then update public.cw_chat_conversations set status='open',folder='inbox',updated_at=now() where id=p_conversation;
  elsif p_action='archive' then update public.cw_chat_conversations set folder='archive',updated_at=now() where id=p_conversation and folder <> 'trash';
  elsif p_action='unarchive' then update public.cw_chat_conversations set folder='inbox',updated_at=now() where id=p_conversation and folder='archive';
  elsif p_action='trash' then update public.cw_chat_conversations set folder='trash',access_token=gen_random_uuid(),updated_at=now() where id=p_conversation;
  elsif p_action='purge' then delete from public.cw_chat_conversations where id=p_conversation and folder='trash';
  else raise exception 'მოქმედება არასწორია.'; end if;
  return found;
end $$;


-- COFFEEWAY: secure admin-only registered customer directory.
-- Run once in Supabase Dashboard -> SQL Editor.
create or replace function public.cw_admin_customer_list()
returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_email text := lower(coalesce(auth.jwt()->>'email',''));
  v_result jsonb;
begin
  if v_email <> 'v.zumbadze@icloud.com' then
    raise exception 'წვდომა აკრძალულია.';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', u.id,
    'full_name', coalesce(a.full_name, u.raw_user_meta_data->>'full_name'),
    'email', u.email,
    'phone', coalesce(a.phone, u.raw_user_meta_data->>'contact_phone', u.phone),
    'created_at', u.created_at,
    'addresses', coalesce(a.addresses, '[]'::jsonb),
    'orders', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', o.id,
        'order_number', o.order_number,
        'status', o.status,
        'payment_status', o.payment_status,
        'payment_method', o.payment_method,
        'total', o.total,
        'address', o.address,
        'created_at', o.created_at
      ) order by o.created_at desc)
      from public.customer_orders o where o.user_id = u.id
    ), '[]'::jsonb)
  ) order by u.created_at desc), '[]'::jsonb)
  into v_result
  from auth.users u
  left join public.customer_accounts a on a.user_id = u.id;
  return v_result;
end;
$$;
revoke all on function public.cw_admin_customer_list() from public, anon;
grant execute on function public.cw_admin_customer_list() to authenticated;
