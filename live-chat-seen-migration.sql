-- COFFEEWAY Live Chat: Sent / Seen delivery indicators
-- Run once in Supabase Dashboard -> SQL Editor -> New query.

alter table public.cw_chat_conversations
  add column if not exists customer_last_seen_at timestamptz,
  add column if not exists admin_last_seen_at timestamptz;

-- Customer marks operator messages as seen only while the chat window is open.
create or replace function public.cw_chat_customer_mark_seen(p_token uuid)
returns void language plpgsql security definer set search_path=public,pg_temp as $$
begin
  update public.cw_chat_conversations
  set customer_last_seen_at=now()
  where access_token=p_token and folder <> 'trash';
end $$;

-- Include a read receipt for the sender's own messages.
create or replace function public.cw_chat_customer_history(p_token uuid)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare v_conv public.cw_chat_conversations%rowtype; v_messages jsonb;
begin
  select * into v_conv from public.cw_chat_conversations where access_token=p_token and folder <> 'trash';
  if not found then return null; end if;
  update public.cw_chat_conversations set customer_unread=false where id=v_conv.id;
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',m.id,'sender',m.sender,'body',m.body,'created_at',m.created_at,
    'seen',case when m.sender='customer' then coalesce(v_conv.admin_last_seen_at >= m.created_at,false) else false end
  ) order by m.created_at),'[]'::jsonb)
  into v_messages from public.cw_chat_messages m where m.conversation_id=v_conv.id;
  return jsonb_build_object('conversation',to_jsonb(v_conv),'messages',v_messages);
end $$;

-- Opening a conversation in the manager marks incoming customer messages as read.
create or replace function public.cw_chat_admin_history(p_conversation uuid)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare v_email text := lower(coalesce(auth.jwt()->>'email','')); v_conv public.cw_chat_conversations%rowtype; v_result jsonb;
begin
  if v_email <> 'v.zumbadze@icloud.com' then raise exception 'წვდომა აკრძალულია.'; end if;
  select * into v_conv from public.cw_chat_conversations where id=p_conversation;
  if not found then return '[]'::jsonb; end if;
  update public.cw_chat_conversations set admin_unread=false,admin_last_seen_at=now() where id=p_conversation;
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',m.id,'sender',m.sender,'body',m.body,'created_at',m.created_at,
    'seen',case when m.sender='admin' then coalesce(v_conv.customer_last_seen_at >= m.created_at,false) else false end
  ) order by m.created_at),'[]'::jsonb)
  into v_result from public.cw_chat_messages m where m.conversation_id=p_conversation;
  return v_result;
end $$;

revoke all on function public.cw_chat_customer_mark_seen(uuid) from public;
grant execute on function public.cw_chat_customer_mark_seen(uuid) to anon,authenticated;
revoke all on function public.cw_chat_customer_history(uuid) from public;
grant execute on function public.cw_chat_customer_history(uuid) to anon,authenticated;
revoke all on function public.cw_chat_admin_history(uuid) from public;
grant execute on function public.cw_chat_admin_history(uuid) to authenticated;
