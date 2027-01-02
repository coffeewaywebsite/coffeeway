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
