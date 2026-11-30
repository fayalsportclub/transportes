-- FSC Fisio: obrigar a mudar a palavra-passe no primeiro acesso (exceto contas de gestão/admin)
alter table fisio.perfis add column if not exists mudar_password boolean not null default true;
update fisio.perfis set mudar_password = false where papel = 'admin';

create or replace function fisio.password_alterada() returns void
language sql security definer set search_path = fisio, public as $$
  update fisio.perfis set mudar_password = false where id = auth.uid()
$$;
revoke execute on function fisio.password_alterada() from anon, public;
grant execute on function fisio.password_alterada() to authenticated;
