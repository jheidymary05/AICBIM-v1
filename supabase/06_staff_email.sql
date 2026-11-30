alter table public.staff_profiles add column if not exists email text;

create or replace function public.sincronizar_email_staff()
returns trigger
language plpgsql
security definer
set search_path = public, auth
as $$
begin
  update public.staff_profiles s
     set email = new.email
   where s.id = new.id
     and s.email is distinct from new.email;
  return new;
end;
$$;

drop trigger if exists on_auth_user_email_sync on auth.users;
create trigger on_auth_user_email_sync
  after insert or update of email on auth.users
  for each row execute function public.sincronizar_email_staff();

update public.staff_profiles s
   set email = u.email
  from auth.users u
 where s.id = u.id
   and s.email is distinct from u.email;

notify pgrst, 'reload schema';

select column_name, data_type
  from information_schema.columns
 where table_schema = 'public'
   and table_name = 'staff_profiles'
   and column_name = 'email';
