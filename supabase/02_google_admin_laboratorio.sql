-- PainelStudio — migração 02 (aplicada em 22/12/2026)
-- Rode DEPOIS de schema.sql.
--  * Login com Google livre: quem entra com Google cria a conta e vira editor do estúdio.
--  * Conta só com e-mail e senha continua restrita à lista private.allowed_emails.
--  * Um único admin (dono do estúdio): só ele vê a lista de acesso, remove e libera e-mails.
--  * Remover = tirar do estúdio e bloquear o e-mail (não volta, nem criando outra conta).
--  * Sem escolha de leitor/editor (set_member removida).
--  * Tabela do Laboratório (lab_items), só o admin lê e escreve.

-- 1) E-mails removidos pelo admin (bloqueados)
create table if not exists private.blocked_emails (
  email text primary key check (email = lower(email)),
  blocked_at timestamptz not null default now()
);
revoke all on private.blocked_emails from public, anon, authenticated;

-- 2) Criação de conta: Google livre; e-mail/senha só para a lista; bloqueados nunca
create or replace function private.check_allowed_email()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.email is null then
    raise exception 'Este e-mail não tem permissão para criar conta no painel.' using errcode = '42501';
  end if;
  if exists (select 1 from private.blocked_emails b where b.email = lower(new.email)) then
    raise exception 'Seu acesso foi removido pelo administrador.' using errcode = '42501';
  end if;
  if coalesce(new.raw_app_meta_data->>'provider','') <> 'google'
     and not exists (select 1 from private.allowed_emails a where a.email = lower(new.email)) then
    raise exception 'Este e-mail não tem permissão para criar conta no painel.' using errcode = '42501';
  end if;
  return new;
end $$;

-- 3) Entrada no estúdio: quem entra com Google vira editor do estúdio principal
create or replace function public.ensure_workspace()
returns table(workspace_id uuid, role text, name text)
language plpgsql security definer set search_path = '' as $$
declare uid uuid := auth.uid(); em text; ws uuid; via_google boolean;
begin
  if uid is null then
    raise exception 'Faça login primeiro.' using errcode = '42501';
  end if;
  select lower(u.email) into em from auth.users u where u.id = uid;
  if em is null then
    raise exception 'Conta sem e-mail.' using errcode = '42501';
  end if;
  if exists (select 1 from private.blocked_emails b where b.email = em) then
    delete from public.workspace_members m where m.user_id = uid and m.role <> 'owner';
    if not exists (select 1 from public.workspace_members m where m.user_id = uid) then
      raise exception 'Seu acesso foi removido pelo administrador.' using errcode = '42501';
    end if;
  end if;
  select m.workspace_id into ws from public.workspace_members m
    where m.user_id = uid
    order by (m.role = 'owner') desc, m.added_at asc limit 1;
  if ws is null then
    via_google := exists (select 1 from auth.identities i where i.user_id = uid and i.provider = 'google');
    if not via_google and not exists (select 1 from private.allowed_emails a where a.email = em) then
      raise exception 'Use o botão Entrar com Google.' using errcode = '42501';
    end if;
    select w.id into ws from public.workspaces w order by w.created_at asc limit 1;
    if ws is null then
      insert into public.workspaces(name, owner_id) values ('Estúdio', uid) returning id into ws;
      insert into public.workspace_members(workspace_id, user_id, role) values (ws, uid, 'owner');
    else
      insert into public.workspace_members(workspace_id, user_id, role) values (ws, uid, 'editor')
        on conflict do nothing;
    end if;
  end if;
  return query
    select w.id, m.role, w.name from public.workspaces w
    join public.workspace_members m on m.workspace_id = w.id and m.user_id = uid
    where w.id = ws;
end $$;

-- 4) Sem escolha de leitor/editor
drop function if exists public.set_member(uuid, text, text);

-- 5) Remover = tirar do estúdio e bloquear o e-mail
create or replace function public.remove_member(ws uuid, member_email text)
returns void language plpgsql security definer set search_path = '' as $$
declare em text := lower(trim(member_email));
begin
  if private.ws_role(ws) is distinct from 'owner' then
    raise exception 'Só o administrador gerencia o acesso.' using errcode = '42501';
  end if;
  if em is null or em = '' then
    raise exception 'Informe o e-mail.' using errcode = '22023';
  end if;
  if exists (select 1 from public.workspace_members m join auth.users u on u.id = m.user_id
             where m.workspace_id = ws and m.role = 'owner' and lower(u.email) = em) then
    raise exception 'O administrador não pode ser removido.' using errcode = '22023';
  end if;
  delete from public.workspace_members m using auth.users u
    where m.workspace_id = ws and m.user_id = u.id and lower(u.email) = em and m.role <> 'owner';
  insert into private.blocked_emails(email) values (em) on conflict (email) do nothing;
end $$;

create or replace function public.unblock_member(ws uuid, member_email text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if private.ws_role(ws) is distinct from 'owner' then
    raise exception 'Só o administrador gerencia o acesso.' using errcode = '42501';
  end if;
  delete from private.blocked_emails b where b.email = lower(trim(member_email));
end $$;

-- 6) Lista de acesso: só o admin vê (inclui removidos)
create or replace function public.list_members(ws uuid)
returns table(email text, role text, added_at timestamptz)
language plpgsql stable security definer set search_path = '' as $$
begin
  if private.ws_role(ws) is distinct from 'owner' then
    raise exception 'Só o administrador vê a lista de acesso.' using errcode = '42501';
  end if;
  return query
    select x.email, x.role, x.added_at from (
      select u.email::text as email, m.role, m.added_at
        from public.workspace_members m join auth.users u on u.id = m.user_id
        where m.workspace_id = ws
      union all
      select b.email, 'removido'::text, b.blocked_at from private.blocked_emails b
    ) x order by x.added_at;
end $$;

revoke all on function public.remove_member(uuid, text) from public, anon;
revoke all on function public.unblock_member(uuid, text) from public, anon;
revoke all on function public.list_members(uuid) from public, anon;
revoke all on function public.ensure_workspace() from public, anon;
grant execute on function public.remove_member(uuid, text) to authenticated;
grant execute on function public.unblock_member(uuid, text) to authenticated;
grant execute on function public.list_members(uuid) to authenticated;
grant execute on function public.ensure_workspace() to authenticated;
revoke all on function private.check_allowed_email() from public, anon, authenticated;

-- 7) Laboratório (só o admin)
create table if not exists public.lab_items (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  url text not null check (url ~* '^https?://' and char_length(url) <= 2000),
  nota text check (nota is null or char_length(nota) <= 4000),
  status text not null default 'aguardando'
    check (status in ('aguardando','analisando','para_aprovar','concluido','descartado')),
  analise jsonb check (analise is null or pg_column_size(analise) <= 300000),
  created_by uuid default auth.uid() references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists lab_items_ws_created on public.lab_items(workspace_id, created_at desc);

create or replace function private.lab_touch()
returns trigger language plpgsql set search_path = '' as $$
begin new.updated_at := now(); return new; end $$;
drop trigger if exists lab_touch on public.lab_items;
create trigger lab_touch before update on public.lab_items
  for each row execute function private.lab_touch();

alter table public.lab_items enable row level security;
revoke all on public.lab_items from public, anon;
grant select, insert, update, delete on public.lab_items to authenticated;

drop policy if exists lab_admin_select on public.lab_items;
drop policy if exists lab_admin_insert on public.lab_items;
drop policy if exists lab_admin_update on public.lab_items;
drop policy if exists lab_admin_delete on public.lab_items;
create policy lab_admin_select on public.lab_items for select to authenticated
  using (private.ws_role(workspace_id) = 'owner');
create policy lab_admin_insert on public.lab_items for insert to authenticated
  with check (private.ws_role(workspace_id) = 'owner');
create policy lab_admin_update on public.lab_items for update to authenticated
  using (private.ws_role(workspace_id) = 'owner') with check (private.ws_role(workspace_id) = 'owner');
create policy lab_admin_delete on public.lab_items for delete to authenticated
  using (private.ws_role(workspace_id) = 'owner');

do $$ begin
  alter publication supabase_realtime add table public.lab_items;
exception when duplicate_object then null; end $$;

-- 8) Membros veem só a contagem do Laboratório (para o aviso "Em andamento")
create or replace function public.lab_status(ws uuid)
returns table(na_fila int, para_aprovar int)
language plpgsql stable security definer set search_path = '' as $$
begin
  if private.ws_role(ws) is null then
    raise exception 'Sem acesso a este estúdio.' using errcode = '42501';
  end if;
  return query
    select count(*) filter (where l.status in ('aguardando','analisando'))::int,
           count(*) filter (where l.status = 'para_aprovar')::int
    from public.lab_items l where l.workspace_id = ws;
end $$;
revoke all on function public.lab_status(uuid) from public, anon;
grant execute on function public.lab_status(uuid) to authenticated;
