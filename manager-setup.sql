-- COFFEEWAY manager workspace migration
-- Run once in Supabase Dashboard -> SQL Editor.
-- Admin access is enforced by RLS using the authenticated email, not by hidden UI.

alter table public.product_catalog
 add column if not exists category text not null default 'outin',
 add column if not exists description text not null default '',
 add column if not exists keywords text not null default '',
 add column if not exists image_url text,
 add column if not exists featured boolean not null default false;

alter table public.product_catalog enable row level security;
drop policy if exists "Product catalog is publicly readable" on public.product_catalog;
create policy "Product catalog is publicly readable" on public.product_catalog for select using (true);
drop policy if exists "COFFEEWAY admin manages products" on public.product_catalog;
create policy "COFFEEWAY admin manages products" on public.product_catalog
 for all to authenticated
 using (lower(coalesce(auth.jwt()->>'email',''))='v.zumbadze@icloud.com')
 with check (lower(coalesce(auth.jwt()->>'email',''))='v.zumbadze@icloud.com');
grant select on public.product_catalog to anon,authenticated;
grant insert,update,delete on public.product_catalog to authenticated;

create table if not exists public.site_settings(
 key text primary key,
 value text not null default '',
 updated_at timestamptz not null default now()
);
alter table public.site_settings enable row level security;
drop policy if exists "Public can read site settings" on public.site_settings;
create policy "Public can read site settings" on public.site_settings for select using (true);
drop policy if exists "COFFEEWAY admin manages site settings" on public.site_settings;
create policy "COFFEEWAY admin manages site settings" on public.site_settings
 for all to authenticated
 using (lower(coalesce(auth.jwt()->>'email',''))='v.zumbadze@icloud.com')
 with check (lower(coalesce(auth.jwt()->>'email',''))='v.zumbadze@icloud.com');
grant select on public.site_settings to anon,authenticated;
grant insert,update,delete on public.site_settings to authenticated;

drop policy if exists "COFFEEWAY admin views paid orders" on public.customer_orders;
create policy "COFFEEWAY admin views paid orders" on public.customer_orders
 for select to authenticated
 using (lower(coalesce(auth.jwt()->>'email',''))='v.zumbadze@icloud.com' and payment_status='paid');
drop policy if exists "COFFEEWAY admin updates paid order status" on public.customer_orders;
create policy "COFFEEWAY admin updates paid order status" on public.customer_orders
 for update to authenticated
 using (lower(coalesce(auth.jwt()->>'email',''))='v.zumbadze@icloud.com' and payment_status='paid')
 with check (lower(coalesce(auth.jwt()->>'email',''))='v.zumbadze@icloud.com' and payment_status='paid');
grant select,update on public.customer_orders to authenticated;

insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('coffeeway-media','coffeeway-media',true,8388608,array['image/jpeg','image/png','image/webp','image/avif'])
on conflict(id) do update set public=true,file_size_limit=8388608,allowed_mime_types=array['image/jpeg','image/png','image/webp','image/avif'];

drop policy if exists "Public can view COFFEEWAY media" on storage.objects;
create policy "Public can view COFFEEWAY media" on storage.objects for select
 using(bucket_id='coffeeway-media');
drop policy if exists "COFFEEWAY admin uploads media" on storage.objects;
create policy "COFFEEWAY admin uploads media" on storage.objects for insert to authenticated
 with check(bucket_id='coffeeway-media' and lower(coalesce(auth.jwt()->>'email',''))='v.zumbadze@icloud.com');
drop policy if exists "COFFEEWAY admin updates media" on storage.objects;
create policy "COFFEEWAY admin updates media" on storage.objects for update to authenticated
 using(bucket_id='coffeeway-media' and lower(coalesce(auth.jwt()->>'email',''))='v.zumbadze@icloud.com')
 with check(bucket_id='coffeeway-media' and lower(coalesce(auth.jwt()->>'email',''))='v.zumbadze@icloud.com');
drop policy if exists "COFFEEWAY admin deletes media" on storage.objects;
create policy "COFFEEWAY admin deletes media" on storage.objects for delete to authenticated
 using(bucket_id='coffeeway-media' and lower(coalesce(auth.jwt()->>'email',''))='v.zumbadze@icloud.com');

-- Seed metadata for the existing featured product; preserve its current image if already set.
update public.product_catalog
set category='outin',
    description=coalesce(nullif(description,''),'პორტატული ესპრესოს აპარატი, რომელიც ყავის მომზადებას ნებისმიერ ადგილას გაძლევს.'),
    image_url=coalesce(image_url,'https://raw.githubusercontent.com/coffeewaywebsite/coffeeway/main/0E429C53-C753-4DE7-B9E1-C755000CCFBD.jpg?v=1')
where id='outin';

-- Until a real bank payment callback is integrated, prevent creation or display of unpaid orders.
drop policy if exists "Customers can view their own orders" on public.customer_orders;
create policy "Customers can view their own paid orders" on public.customer_orders
 for select to authenticated
 using (auth.uid()=user_id and payment_status='paid');
revoke all on function public.create_customer_order(jsonb,text,text,text,text,text) from public,anon,authenticated;
