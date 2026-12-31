begin;

create schema if not exists tasklens_private;
revoke all on schema tasklens_private from public, anon, authenticated;

create table if not exists tasklens_private.backup_accounts (
  user_id text primary key,
  created_at timestamptz not null default now(),
  disabled boolean not null default false
);
revoke all on tasklens_private.backup_accounts from public, anon, authenticated;

-- Upgrade from 1.1–1.3: retain existing users, suspension flags and backups.
-- Do not import unused codes or reset a previously migrated account.
do $migration$
begin
  if exists (
    select 1 from information_schema.columns
    where table_schema = 'tasklens_private' and table_name = 'invites'
      and column_name = 'bound_user_id'
  ) then
    insert into tasklens_private.backup_accounts(user_id, created_at, disabled)
      select bound_user_id, coalesce(bound_at, now()), disabled
      from tasklens_private.invites where bound_user_id is not null
      on conflict (user_id) do nothing;
  end if;
end;
$migration$;

drop function if exists public.tasklens_activate(text, text);
drop function if exists public.tasklens_bind_account(text, text);

create table if not exists tasklens_private.user_devices (
  user_id text not null,
  installation_hash text not null check (installation_hash ~ '^[0-9a-f]{64}$'),
  device_label text,
  created_at timestamptz not null default now(),
  last_seen_at timestamptz not null default now(),
  primary key (user_id, installation_hash)
);

create unique index if not exists idx_user_devices_installation_hash
  on tasklens_private.user_devices (installation_hash);

revoke all on table tasklens_private.user_devices from public, anon, authenticated;

create or replace function public.tasklens_has_active_account()
returns boolean language sql stable security definer set search_path = pg_catalog as $$
  select auth.uid() is not null and exists(
    select 1 from tasklens_private.backup_accounts
    where user_id = auth.uid() and not disabled
  );
$$;

revoke all on function public.tasklens_has_active_account() from public, anon, authenticated;
grant execute on function public.tasklens_has_active_account() to authenticated;

create or replace function public.tasklens_restore_device(
  installation text,
  device_label text default null
)
returns jsonb language plpgsql security definer set search_path = pg_catalog as $$
declare
  uid text := auth.uid();
  token text;
  account tasklens_private.backup_accounts%rowtype;
  clean_label text := nullif(left(btrim(coalesce(device_label, '')), 64), '');
begin
  if uid is null or uid = '' then
    return jsonb_build_object('ok', false, 'code', 'unauthenticated');
  end if;
  if installation is null or installation !~ '^[0-9a-f]{64}$' then
    return jsonb_build_object('ok', false, 'code', 'invalid_installation');
  end if;
  token := encode(sha256(convert_to(installation, 'UTF8')), 'hex');

  insert into tasklens_private.backup_accounts(user_id)
    values (uid) on conflict (user_id) do nothing;
  select * into strict account from tasklens_private.backup_accounts
    where user_id = uid for update;
  if account.disabled then
    return jsonb_build_object('ok', false, 'code', 'account_inactive');
  end if;

  delete from tasklens_private.user_devices
  where installation_hash = token and user_id <> uid;

  insert into tasklens_private.user_devices(user_id, installation_hash, device_label)
  values (uid, token, clean_label)
  on conflict (user_id, installation_hash) do update
    set last_seen_at = now(),
        device_label = coalesce(excluded.device_label, tasklens_private.user_devices.device_label);

  return jsonb_build_object('ok', true, 'code', 'restored', 'user_id', uid);
end;
$$;

revoke all on function public.tasklens_restore_device(text, text) from public, anon, authenticated;
grant execute on function public.tasklens_restore_device(text, text) to authenticated;

create or replace function public.tasklens_account_status(
  installation text default null
)
returns jsonb language plpgsql stable security definer set search_path = pg_catalog as $$
declare
  uid text := auth.uid();
  account tasklens_private.backup_accounts%rowtype;
  dev_count int := 0;
  token text;
  cur_registered boolean := false;
begin
  if uid is null or uid = '' then
    return jsonb_build_object('bound', false, 'disabled', false, 'device_count', 0);
  end if;

  select * into account
  from tasklens_private.backup_accounts
  where user_id = uid;

  if not found then
    return jsonb_build_object(
      'bound', false,
      'disabled', false,
      'device_count', 0,
      'user_id', uid
    );
  end if;

  select count(*)::int into dev_count
  from tasklens_private.user_devices
  where user_id = uid;

  if installation is not null and installation ~ '^[0-9a-f]{64}$' then
    token := encode(sha256(convert_to(installation, 'UTF8')), 'hex');
    cur_registered := exists(
      select 1 from tasklens_private.user_devices
      where user_id = uid and installation_hash = token
    );
  end if;

  return jsonb_build_object(
    'bound', true,
    'disabled', account.disabled,
    'bound_at', account.created_at,
    'device_count', dev_count,
    'current_device_registered', cur_registered,
    'user_id', uid
  );
end;
$$;

revoke all on function public.tasklens_account_status(text) from public, anon, authenticated;
grant execute on function public.tasklens_account_status(text) to authenticated;

create table if not exists public.user_backups (
  user_id text primary key default auth.uid(),
  schema_version int not null check (schema_version >= 1),
  backup_revision int not null default 1 check (backup_revision >= 1),
  payload jsonb not null,
  payload_sha256 text not null check (payload_sha256 ~ '^[0-9a-f]{64}$'),
  summary jsonb not null default '{}'::jsonb,
  device_label text,
  updated_at timestamptz not null default now()
);

alter table public.user_backups enable row level security;
alter table public.user_backups force row level security;
revoke all on table public.user_backups from public, anon, authenticated;
grant select, insert, update on table public.user_backups to authenticated;

drop policy if exists user_backups_owner_policy on public.user_backups;
create policy user_backups_owner_policy on public.user_backups
  for all
  to authenticated
  using (user_id = auth.uid() and public.tasklens_has_active_account())
  with check (user_id = auth.uid() and public.tasklens_has_active_account());

create or replace function public.tasklens_enforce_backup_owner()
returns trigger language plpgsql set search_path = pg_catalog as $$
begin
  new.user_id := auth.uid();
  new.updated_at := now();
  return new;
end;
$$;

drop trigger if exists trg_user_backups_owner on public.user_backups;
create trigger trg_user_backups_owner
  before insert or update on public.user_backups
  for each row execute function public.tasklens_enforce_backup_owner();

create or replace function public.tasklens_save_backup(
  p_schema_version int,
  p_expected_revision int,
  p_force boolean,
  p_payload jsonb,
  p_payload_sha256 text,
  p_summary jsonb,
  p_device_label text default null
)
returns jsonb language plpgsql security invoker set search_path = pg_catalog as $$
declare
  uid text := auth.uid();
  existing_rev int;
  existing_at timestamptz;
  next_rev int;
  saved_at timestamptz;
  clean_label text := nullif(left(btrim(coalesce(p_device_label, '')), 64), '');
begin
  if uid is null or uid = '' then
    return jsonb_build_object('ok', false, 'code', 'unauthenticated');
  end if;
  if not public.tasklens_has_active_account() then
    return jsonb_build_object('ok', false, 'code', 'account_inactive');
  end if;
  if p_schema_version is null or p_schema_version < 1 then
    return jsonb_build_object('ok', false, 'code', 'invalid_schema');
  end if;
  if p_payload is null or pg_column_size(p_payload) > 4194304 then
    return jsonb_build_object('ok', false, 'code', 'payload_too_large');
  end if;
  if p_payload_sha256 is null or p_payload_sha256 !~ '^[0-9a-f]{64}$' then
    return jsonb_build_object('ok', false, 'code', 'invalid_checksum');
  end if;

  select backup_revision, updated_at
  into existing_rev, existing_at
  from public.user_backups
  where user_id = uid
  for update;

  if not found then
    insert into public.user_backups (
      user_id,
      schema_version,
      backup_revision,
      payload,
      payload_sha256,
      summary,
      device_label
    )
    values (
      uid,
      p_schema_version,
      1,
      p_payload,
      p_payload_sha256,
      coalesce(p_summary, '{}'::jsonb),
      clean_label
    )
    returning backup_revision, updated_at into next_rev, saved_at;

    return jsonb_build_object(
      'ok', true,
      'backup_revision', next_rev,
      'updated_at', saved_at
    );
  end if;

  if not coalesce(p_force, false) and p_expected_revision is distinct from existing_rev then
    return jsonb_build_object(
      'ok', false,
      'code', 'revision_conflict',
      'current_revision', existing_rev,
      'updated_at', existing_at
    );
  end if;

  update public.user_backups
    set schema_version = p_schema_version,
        backup_revision = existing_rev + 1,
        payload = p_payload,
        payload_sha256 = p_payload_sha256,
        summary = coalesce(p_summary, '{}'::jsonb),
        device_label = clean_label
  where user_id = uid
  returning backup_revision, updated_at into next_rev, saved_at;

  return jsonb_build_object(
    'ok', true,
    'backup_revision', next_rev,
    'updated_at', saved_at
  );
end;
$$;

revoke all on function public.tasklens_save_backup(int, int, boolean, jsonb, text, jsonb, text) from public, anon, authenticated;
grant execute on function public.tasklens_save_backup(int, int, boolean, jsonb, text, jsonb, text) to authenticated;

notify pgrst, 'reload schema';

commit;
