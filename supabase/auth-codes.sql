create table if not exists public.naive_auth_codes (
  kind text not null check (kind in ('signup', 'reset')),
  email text not null,
  code_hash text not null,
  expires_at timestamptz not null,
  sent_at timestamptz not null,
  attempts smallint not null default 0 check (attempts between 0 and 5),
  primary key (kind, email)
);

alter table public.naive_auth_codes enable row level security;
revoke all on table public.naive_auth_codes from anon, authenticated;
grant select, insert, update, delete on table public.naive_auth_codes to service_role;

create or replace function public.issue_naive_auth_code(
  p_kind text,
  p_email text,
  p_code_hash text,
  p_sent_at timestamptz,
  p_expires_at timestamptz
)
returns integer
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  previous_sent_at timestamptz;
  wait_seconds integer;
begin
  if p_kind not in ('signup', 'reset') then
    raise exception 'invalid verification kind';
  end if;

  perform pg_advisory_xact_lock(hashtextextended(p_kind || ':' || p_email, 0));
  select sent_at into previous_sent_at
  from public.naive_auth_codes
  where kind = p_kind and email = p_email
  for update;

  if found then
    wait_seconds := ceil(extract(epoch from (
      previous_sent_at + interval '45 seconds' - p_sent_at
    )))::integer;
    if wait_seconds > 0 then
      return wait_seconds;
    end if;
  end if;

  insert into public.naive_auth_codes (
    kind, email, code_hash, expires_at, sent_at, attempts
  )
  values (
    p_kind, p_email, p_code_hash, p_expires_at, p_sent_at, 0
  )
  on conflict (kind, email) do update set
    code_hash = excluded.code_hash,
    expires_at = excluded.expires_at,
    sent_at = excluded.sent_at,
    attempts = 0;

  return 0;
end;
$$;

create or replace function public.verify_naive_auth_code(
  p_kind text,
  p_email text,
  p_code_hash text
)
returns text
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  stored_hash text;
  stored_expiry timestamptz;
  stored_attempts smallint;
begin
  if p_kind not in ('signup', 'reset') then
    raise exception 'invalid verification kind';
  end if;

  perform pg_advisory_xact_lock(hashtextextended(p_kind || ':' || p_email, 0));
  select code_hash, expires_at, attempts
  into stored_hash, stored_expiry, stored_attempts
  from public.naive_auth_codes
  where kind = p_kind and email = p_email
  for update;

  if not found or stored_expiry <= now() then
    delete from public.naive_auth_codes
    where kind = p_kind and email = p_email;
    return 'expired';
  end if;

  if stored_attempts >= 5 then
    delete from public.naive_auth_codes
    where kind = p_kind and email = p_email;
    return 'locked';
  end if;

  if stored_hash = p_code_hash then
    return 'ok';
  end if;

  update public.naive_auth_codes
  set attempts = attempts + 1
  where kind = p_kind and email = p_email;

  if stored_attempts + 1 >= 5 then
    delete from public.naive_auth_codes
    where kind = p_kind and email = p_email;
    return 'locked';
  end if;

  return 'bad';
end;
$$;

revoke all on function public.issue_naive_auth_code(text, text, text, timestamptz, timestamptz)
  from public, anon, authenticated;
revoke all on function public.verify_naive_auth_code(text, text, text)
  from public, anon, authenticated;
grant execute on function public.issue_naive_auth_code(text, text, text, timestamptz, timestamptz)
  to service_role;
grant execute on function public.verify_naive_auth_code(text, text, text)
  to service_role;
