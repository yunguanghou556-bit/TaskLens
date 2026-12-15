begin;
create schema if not exists tasklens_private;
revoke all on schema tasklens_private from public, anon, authenticated;
create table if not exists tasklens_private.invites (
  code_hash text primary key check (code_hash ~ '^[0-9a-f]{64}$'),
  installation_hash text unique,
  activated_at timestamptz,
  redeem_before timestamptz,
  disabled boolean not null default false
);
revoke all on tasklens_private.invites from public, anon, authenticated;
create or replace function public.tasklens_activate(invite text, installation text)
returns boolean language plpgsql security definer set search_path = pg_catalog as $$
declare
  token text;
begin
  if installation is null or installation !~ '^[0-9a-f]{64}$' then return false; end if;
  token := encode(sha256(convert_to(installation, 'UTF8')), 'hex');
  if invite is null then
    return exists(select 1 from tasklens_private.invites where installation_hash = token and not disabled);
  end if;
  if invite !~ '^[A-Z2-7]{24}$' then return false; end if;
  update tasklens_private.invites set installation_hash = token, activated_at = coalesce(activated_at, now())
    where code_hash = encode(sha256(convert_to(invite, 'UTF8')), 'hex')
    and not disabled and (installation_hash = token or
      (installation_hash is null and (redeem_before is null or redeem_before > now())));
  return found;
exception when unique_violation then return false;
end;
$$;
revoke all on function public.tasklens_activate(text,text) from public, anon, authenticated;
grant execute on function public.tasklens_activate(text,text) to anon;
notify pgrst, 'reload schema';
commit;
