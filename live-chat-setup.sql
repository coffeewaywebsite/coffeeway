-- Run this file once in Supabase Dashboard -> SQL Editor -> New query.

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
