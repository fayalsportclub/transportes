-- FSC Fisio — Anexos (exames, relatórios médicos, documentos do seguro desportivo).
-- Ficheiros num bucket PRIVADO; acesso só por links temporários assinados.
--   * exame / relatorio / outro  -> só fisioterapeutas (dados clínicos)
--   * seguro                     -> fisioterapeutas + diretores/secretaria que veem o atleta (administrativo)
set search_path = fisio, public;

create table if not exists anexos (
  id           uuid primary key default gen_random_uuid(),
  episodio_id  uuid references episodios(id) on delete cascade,
  atleta_id    uuid not null references atletas(id) on delete cascade,
  tipo         text not null check (tipo in ('exame','relatorio','seguro','outro')),
  nome         text not null,
  descricao    text,
  caminho      text not null unique,
  tamanho      integer not null check (tamanho > 0 and tamanho <= 5242880),
  mime         text not null check (mime in ('application/pdf','image/jpeg','image/png','image/heic','image/heif','image/webp')),
  autor        uuid references perfis(id) default auth.uid(),
  criado_em    timestamptz not null default now()
);
create index if not exists anexos_atleta_idx on anexos(atleta_id);
create index if not exists anexos_episodio_idx on anexos(episodio_id);

create or replace function pode_anexo(p_atleta uuid, p_tipo text) returns boolean
language sql stable security definer set search_path = fisio, public as $$
  select coalesce(e_clinico() or (p_tipo = 'seguro' and exists (
           select 1 from atletas a where a.id = p_atleta and diretor_ve(a.modalidade, a.escalao, a.equipa_id))), false)
$$;

create or replace function pode_ficheiro(p_caminho text) returns boolean
language sql stable security definer set search_path = fisio, public as $$
  select coalesce((select pode_anexo(x.atleta_id, x.tipo) from anexos x where x.caminho = p_caminho), false)
$$;

create or replace function pode_apagar_ficheiro(p_caminho text) returns boolean
language sql stable security definer set search_path = fisio, public as $$
  select coalesce((select e_clinico() or (x.tipo = 'seguro' and x.autor = auth.uid()) from anexos x where x.caminho = p_caminho), false)
$$;

alter table anexos enable row level security;
create policy anexos_ler    on anexos for select to authenticated using (pode_anexo(atleta_id, tipo));
create policy anexos_criar  on anexos for insert to authenticated with check (pode_anexo(atleta_id, tipo) and autor = auth.uid());
create policy anexos_apagar on anexos for delete to authenticated using (e_clinico() or (tipo = 'seguro' and autor = auth.uid()));
grant select, insert, delete on anexos to authenticated;
grant all on anexos to service_role;
revoke all on anexos from anon;
revoke execute on function pode_anexo(uuid,text), pode_ficheiro(text), pode_apagar_ficheiro(text) from public, anon;
grant execute on function pode_anexo(uuid,text), pode_ficheiro(text), pode_apagar_ficheiro(text) to authenticated, service_role;

create trigger aud_anexos after insert or update or delete on anexos for each row execute function tg_auditoria();

-- ---------- Armazenamento (bucket privado) ----------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('fisio-anexos', 'fisio-anexos', false, 5242880,
        array['application/pdf','image/jpeg','image/png','image/heic','image/heif','image/webp'])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists fisio_anexos_ler on storage.objects;
create policy fisio_anexos_ler on storage.objects for select to authenticated
  using (bucket_id = 'fisio-anexos' and fisio.pode_ficheiro(name));
drop policy if exists fisio_anexos_enviar on storage.objects;
create policy fisio_anexos_enviar on storage.objects for insert to authenticated
  with check (bucket_id = 'fisio-anexos' and fisio.pode_ficheiro(name));
drop policy if exists fisio_anexos_apagar on storage.objects;
create policy fisio_anexos_apagar on storage.objects for delete to authenticated
  using (bucket_id = 'fisio-anexos' and fisio.pode_apagar_ficheiro(name));
