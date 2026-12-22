-- =====================================================================
-- Painel dos Canais · banco de dados (Supabase / Postgres)
-- Rode este arquivo inteiro no SQL Editor de um projeto novo.
-- Pode rodar de novo sem quebrar nada (idempotente).
--
-- Modelo:
--   workspaces          um estúdio (o painel de uma equipe)
--   workspace_members   quem acessa cada estúdio e com qual papel
--   documents           o estado salvo de cada parte do painel
--                       (painel, golpini, polark), com número de versão
--   document_history    cópia automática das últimas versões (backup)
--   private.allowed_emails  só esses e-mails conseguem criar conta
--
-- Segurança:
--   * RLS ligado em todas as tabelas; nenhuma permissão para "anon".
--   * Quem não é membro de um estúdio não vê nem altera nada dele.
--   * viewer só lê; editor lê e salva; owner também gerencia membros.
--   * Salvar exige a versão certa (sem sobrescrever trabalho de outro
--     sem perceber); toda versão antiga vai para o histórico.
--   * Funções auxiliares ficam no schema "private", fora da API.
-- =====================================================================

create schema if not exists private;
revoke all on schema private from public, anon, authenticated;
grant usage on schema private to authenticated;

-- ---------- quem pode criar conta ----------
create table if not exists private.allowed_emails (
  email text primary key check (email = lower(email)),
  added_at timestamptz not null default now()
);
revoke all on private.allowed_emails from public, anon, authenticated;

create or replace function private.check_allowed_email()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.email is null or not exists (
    select 1 from private.allowed_emails a where a.email = lower(new.email)
  ) then
    raise exception 'Este e-mail não tem permissão para criar conta no painel.'
      using errcode = '42501';
  end if;
  return new;
end $$;

drop trigger if exists only_allowed_emails on auth.users;
create trigger only_allowed_emails
  before insert on auth.users
  for each row execute function private.check_allowed_email();

-- ---------- tabelas ----------
create table if not exists public.workspaces (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(name) between 1 and 80),
  owner_id uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now()
);

create table if not exists public.workspace_members (
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  role text not null check (role in ('owner','editor','viewer')),
  added_at timestamptz not null default now(),
  primary key (workspace_id, user_id)
);
create index if not exists workspace_members_user_idx on public.workspace_members(user_id);

create table if not exists public.documents (
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  key text not null check (key in ('painel','golpini','polark')),
  data jsonb not null default '{}'::jsonb,
  version bigint not null default 1,
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id) on delete set null,
  primary key (workspace_id, key),
  constraint documents_size check (pg_column_size(data) < 20 * 1024 * 1024)
);

create table if not exists public.document_history (
  id bigint generated always as identity primary key,
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  key text not null,
  version bigint not null,
  data jsonb not null,
  saved_at timestamptz not null,
  saved_by uuid references auth.users(id) on delete set null
);
create index if not exists document_history_doc_idx
  on public.document_history(workspace_id, key, version desc);

alter table public.workspaces        enable row level security;
alter table public.workspace_members enable row level security;
alter table public.documents         enable row level security;
alter table public.document_history  enable row level security;

-- ---------- papel do usuário atual num estúdio ----------
create or replace function private.ws_role(ws uuid)
returns text language sql stable security definer set search_path = '' as $$
  select m.role from public.workspace_members m
  where m.workspace_id = ws and m.user_id = auth.uid()
$$;
revoke all on function private.ws_role(uuid) from public, anon;
grant execute on function private.ws_role(uuid) to authenticated;

-- ---------- regras de acesso (RLS) ----------
drop policy if exists ws_select on public.workspaces;
create policy ws_select on public.workspaces for select to authenticated
  using (private.ws_role(id) is not null);
drop policy if exists ws_update on public.workspaces;
create policy ws_update on public.workspaces for update to authenticated
  using (private.ws_role(id) = 'owner') with check (private.ws_role(id) = 'owner');
-- criar estúdio: só pela função public.ensure_workspace(); apagar: só pelo dono
drop policy if exists ws_delete on public.workspaces;
create policy ws_delete on public.workspaces for delete to authenticated
  using (owner_id = auth.uid());

drop policy if exists wm_select on public.workspace_members;
create policy wm_select on public.workspace_members for select to authenticated
  using (private.ws_role(workspace_id) is not null);
-- membros só são adicionados/alterados pelas funções do dono (abaixo);
-- o próprio membro pode sair do estúdio (menos o dono)
drop policy if exists wm_leave on public.workspace_members;
create policy wm_leave on public.workspace_members for delete to authenticated
  using (user_id = auth.uid() and role <> 'owner');

drop policy if exists doc_select on public.documents;
create policy doc_select on public.documents for select to authenticated
  using (private.ws_role(workspace_id) is not null);
drop policy if exists doc_insert on public.documents;
create policy doc_insert on public.documents for insert to authenticated
  with check (private.ws_role(workspace_id) in ('owner','editor'));
drop policy if exists doc_update on public.documents;
create policy doc_update on public.documents for update to authenticated
  using (private.ws_role(workspace_id) in ('owner','editor'))
  with check (private.ws_role(workspace_id) in ('owner','editor'));
drop policy if exists doc_delete on public.documents;
create policy doc_delete on public.documents for delete to authenticated
  using (private.ws_role(workspace_id) = 'owner');

drop policy if exists hist_select on public.document_history;
create policy hist_select on public.document_history for select to authenticated
  using (private.ws_role(workspace_id) is not null);

-- ---------- permissões da API (nada para anon) ----------
revoke all on public.workspaces, public.workspace_members, public.documents, public.document_history from anon, public;
grant select, update, delete on public.workspaces to authenticated;
grant select, delete on public.workspace_members to authenticated;
grant select, insert, update, delete on public.documents to authenticated;
grant select on public.document_history to authenticated;

-- ---------- gatilhos dos documentos ----------
create or replace function private.documents_before_write()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'INSERT' then
    new.version := 1;
  else
    if new.workspace_id <> old.workspace_id or new.key <> old.key then
      raise exception 'Não é permitido mover um documento.' using errcode = '42501';
    end if;
    if new.version <> old.version + 1 then
      raise exception 'Conflito de versão: o documento foi alterado por outra pessoa.'
        using errcode = '40001';
    end if;
    insert into public.document_history(workspace_id, key, version, data, saved_at, saved_by)
      values (old.workspace_id, old.key, old.version, old.data, old.updated_at, old.updated_by);
    -- guarda só as 30 versões mais recentes de cada documento
    delete from public.document_history h
      where h.workspace_id = old.workspace_id and h.key = old.key
        and h.version <= old.version - 30;
  end if;
  new.updated_at := now();
  new.updated_by := auth.uid();
  return new;
end $$;

drop trigger if exists documents_before_write on public.documents;
create trigger documents_before_write
  before insert or update on public.documents
  for each row execute function private.documents_before_write();

-- o dono do estúdio não pode ser trocado por update
create or replace function private.workspaces_before_update()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.owner_id <> old.owner_id then
    raise exception 'O dono do estúdio não pode ser trocado.' using errcode = '42501';
  end if;
  return new;
end $$;
drop trigger if exists workspaces_before_update on public.workspaces;
create trigger workspaces_before_update
  before update on public.workspaces
  for each row execute function private.workspaces_before_update();

-- ---------- funções chamadas pelo painel ----------
-- devolve o estúdio do usuário; na primeira vez cria um (e ele vira dono)
create or replace function public.ensure_workspace()
returns table (workspace_id uuid, role text, name text)
language plpgsql security definer set search_path = '' as $$
declare uid uuid := auth.uid(); ws uuid;
begin
  if uid is null then
    raise exception 'Faça login primeiro.' using errcode = '42501';
  end if;
  select m.workspace_id into ws from public.workspace_members m
    where m.user_id = uid
    order by (m.role = 'owner') desc, m.added_at asc limit 1;
  if ws is null then
    insert into public.workspaces(name, owner_id) values ('Estúdio', uid) returning id into ws;
    insert into public.workspace_members(workspace_id, user_id, role) values (ws, uid, 'owner');
  end if;
  return query
    select w.id, m.role, w.name from public.workspaces w
    join public.workspace_members m on m.workspace_id = w.id and m.user_id = uid
    where w.id = ws;
end $$;
revoke all on function public.ensure_workspace() from public, anon;
grant execute on function public.ensure_workspace() to authenticated;

-- dono adiciona ou muda o papel de alguém (a pessoa já precisa ter conta)
create or replace function public.set_member(ws uuid, member_email text, member_role text)
returns void language plpgsql security definer set search_path = '' as $$
declare target uuid;
begin
  if private.ws_role(ws) is distinct from 'owner' then
    raise exception 'Só o dono do estúdio gerencia membros.' using errcode = '42501';
  end if;
  if member_role not in ('editor','viewer') then
    raise exception 'Papel inválido (use editor ou viewer).' using errcode = '22023';
  end if;
  select u.id into target from auth.users u where lower(u.email) = lower(trim(member_email));
  if target is null then
    raise exception 'Essa pessoa ainda não tem conta no painel.' using errcode = 'P0002';
  end if;
  if target = auth.uid() then
    raise exception 'Você já é o dono.' using errcode = '22023';
  end if;
  insert into public.workspace_members(workspace_id, user_id, role)
    values (ws, target, member_role)
    on conflict (workspace_id, user_id) do update set role = excluded.role
    where public.workspace_members.role <> 'owner';
end $$;
revoke all on function public.set_member(uuid, text, text) from public, anon;
grant execute on function public.set_member(uuid, text, text) to authenticated;

-- dono remove alguém
create or replace function public.remove_member(ws uuid, member_email text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if private.ws_role(ws) is distinct from 'owner' then
    raise exception 'Só o dono do estúdio gerencia membros.' using errcode = '42501';
  end if;
  delete from public.workspace_members m
    using auth.users u
    where m.workspace_id = ws and m.user_id = u.id
      and lower(u.email) = lower(trim(member_email)) and m.role <> 'owner';
end $$;
revoke all on function public.remove_member(uuid, text) from public, anon;
grant execute on function public.remove_member(uuid, text) to authenticated;

-- lista membros com e-mail (só para quem é membro do estúdio)
create or replace function public.list_members(ws uuid)
returns table (email text, role text, added_at timestamptz)
language plpgsql stable security definer set search_path = '' as $$
begin
  if private.ws_role(ws) is null then
    raise exception 'Sem acesso a este estúdio.' using errcode = '42501';
  end if;
  return query select u.email::text, m.role, m.added_at
    from public.workspace_members m join auth.users u on u.id = m.user_id
    where m.workspace_id = ws order by m.added_at;
end $$;
revoke all on function public.list_members(uuid) from public, anon;
grant execute on function public.list_members(uuid) to authenticated;

-- ---------- função criada pela opção "Enable RLS automatically" do Supabase ----------
-- é um gatilho de evento; ninguém de fora precisa executá-la
do $$ begin
  if exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
             where n.nspname = 'public' and p.proname = 'rls_auto_enable') then
    revoke execute on function public.rls_auto_enable() from public, anon, authenticated;
  end if;
end $$;

-- ---------- tempo real (sincroniza entre quem está com o painel aberto) ----------
do $$ begin
  if not exists (select 1 from pg_publication_tables
                 where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'documents') then
    alter publication supabase_realtime add table public.documents;
  end if;
end $$;
