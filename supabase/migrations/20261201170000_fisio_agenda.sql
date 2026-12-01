-- FSC Fisio — Fase 2: configuração da agenda, propostas, aprovação e notificações.
-- Configuração inicial (editável na app):
--   Inês Botelho: terça 18h30–21h30 (sem voleibol) · Carlos Garcia: quinta 19h15–21h30 (aprova as agendas)
--   Treinos: futebol Juvenis/Juniores ter/qua/sex 19h00; futebol Seniores Masc. ter 19h30, qui 20h00, sex 19h30;
--            basquetebol Seniores Fem. seg/ter/qui 20h00–21h30, sex 21h30–23h00.
set search_path = fisio, public;

-- ---------- Perfis: restrições e aprovação ----------
alter table perfis add column if not exists modalidades_excluidas modalidade[] not null default '{}';
alter table perfis add column if not exists aprova_agendas boolean not null default false;
update perfis set modalidades_excluidas = '{voleibol}' where papel = 'fisio' and nome ilike 'in%s botelho%';
update perfis set aprova_agendas = true where nome ilike 'carlos garcia%';

-- ---------- Horários dos fisioterapeutas ----------
create table if not exists horarios_fisio (
  id          uuid primary key default gen_random_uuid(),
  fisio_id    uuid not null references perfis(id) on delete cascade,
  dia_semana  smallint not null check (dia_semana between 0 and 6),   -- 0 = domingo
  inicio      time not null,
  fim         time not null check (fim > inicio),
  ativo       boolean not null default true
);
insert into horarios_fisio (fisio_id, dia_semana, inicio, fim)
select id, 2, '18:30', '21:30' from perfis where papel = 'fisio' and nome ilike 'in%s botelho%'
  and not exists (select 1 from horarios_fisio h where h.fisio_id = perfis.id);
insert into horarios_fisio (fisio_id, dia_semana, inicio, fim)
select id, 4, '19:15', '21:30' from perfis where nome ilike 'carlos garcia%'
  and not exists (select 1 from horarios_fisio h where h.fisio_id = perfis.id);

-- Dias adicionais, férias, feriados, ausências e alterações pontuais
create table if not exists agenda_excecoes (
  id        uuid primary key default gen_random_uuid(),
  tipo      text not null check (tipo in ('extra','ausencia')),
  fisio_id  uuid references perfis(id) on delete cascade,   -- vazio = todos (ex.: feriado)
  data_de   date not null,
  data_ate  date not null,
  inicio    time,            -- extra: obrigatório; ausência: vazio = dia inteiro
  fim       time,
  motivo    text,
  check (data_ate >= data_de),
  check (tipo = 'ausencia' or (fisio_id is not null and inicio is not null and fim is not null and fim > inicio))
);

-- ---------- Horários de treino por equipa ----------
create table if not exists treinos (
  id          uuid primary key default gen_random_uuid(),
  equipa_id   uuid not null references equipas(id) on delete cascade,
  dia_semana  smallint not null check (dia_semana between 0 and 6),
  inicio      time not null,
  fim         time not null
);
insert into treinos (equipa_id, dia_semana, inicio, fim)
select q.id, d, '19:00', '20:30' from equipas q, unnest(array[2,3,5]) d
 where q.modalidade = 'futebol' and q.escalao in ('Juvenis','Juniores')
   and not exists (select 1 from treinos t where t.equipa_id = q.id);
insert into treinos (equipa_id, dia_semana, inicio, fim)
select q.id, x.d, x.i::time, x.f::time from equipas q,
  (values (2,'19:30','21:00'),(4,'20:00','21:30'),(5,'19:30','21:00')) as x(d,i,f)
 where q.modalidade = 'futebol' and q.escalao = 'Seniores Masc.'
   and not exists (select 1 from treinos t where t.equipa_id = q.id);
insert into treinos (equipa_id, dia_semana, inicio, fim)
select q.id, x.d, x.i::time, x.f::time from equipas q,
  (values (1,'20:00','21:30'),(2,'20:00','21:30'),(4,'20:00','21:30'),(5,'21:30','23:00')) as x(d,i,f)
 where q.modalidade = 'basquetebol' and q.escalao = 'Seniores Fem.'
   and not exists (select 1 from treinos t where t.equipa_id = q.id);

-- ---------- Regras gerais ----------
create table if not exists agenda_config (
  id              boolean primary key default true check (id),
  intervalo_min   smallint not null default 0 check (intervalo_min between 0 and 30)
);
insert into agenda_config (id) values (true) on conflict do nothing;

-- ---------- Marcações: propostas (rascunho) e aprovação ----------
alter table marcacoes add column if not exists proposta boolean not null default false;
alter table marcacoes add column if not exists pedido_id uuid references pedidos(id) on delete set null;
alter table marcacoes add column if not exists aprovada_por uuid references perfis(id);
alter table marcacoes add column if not exists aprovada_em timestamptz;
alter table marcacoes drop constraint if exists marcacoes_duracao_min_check;
alter table marcacoes add constraint marcacoes_duracao_min_check check (duracao_min between 5 and 240);

-- Próximo passo após atendimento (registo rápido) — alimenta as listas automaticamente
alter table episodios add column if not exists proximo_passo text
  check (proximo_passo in ('tratamento','reavaliacao','exercicio','monitorizacao','referenciacao','alta'));
alter table episodios add column if not exists proxima_data date;
alter table episodios add column if not exists proxima_duracao smallint check (proxima_duracao between 5 and 120);

-- ---------- Notificações internas (sem dados clínicos) ----------
create table if not exists notificacoes (
  id         uuid primary key default gen_random_uuid(),
  perfil_id  uuid not null references perfis(id) on delete cascade,
  tipo       text not null,
  texto      text not null,
  criado_em  timestamptz not null default now(),
  lida_em    timestamptz
);
create index if not exists notificacoes_perfil_idx on notificacoes(perfil_id, criado_em desc);

create or replace function pode_aprovar_agendas() returns boolean
language sql stable security definer set search_path = fisio, public as $$
  select coalesce((select aprova_agendas from perfis where id = auth.uid() and ativo), false)
$$;

-- Notifica os diretores que veem o atleta (por equipa ou acesso global)
create or replace function notificar_diretores(p_atleta uuid, p_tipo text, p_texto text)
returns void language plpgsql security definer set search_path = fisio, public as $$
begin
  insert into notificacoes (perfil_id, tipo, texto)
  select distinct p.id, p_tipo, p_texto
    from perfis p join atletas a on a.id = p_atleta
   where p.papel = 'diretor' and p.ativo
     and (p.acesso_global
          or exists (select 1 from diretor_equipas de join equipas q on q.id = de.equipa_id
                      where de.perfil_id = p.id and q.ativo
                        and ((a.equipa_id is not null and q.id = a.equipa_id)
                          or (a.equipa_id is null and q.modalidade = a.modalidade and q.escalao = a.escalao))));
end $$;

-- Aprovar e publicar a agenda de um dia (todas as propostas desse dia, ou só de um fisioterapeuta)
create or replace function aprovar_agenda(p_data date, p_fisio uuid)
returns int language plpgsql security definer set search_path = fisio, public as $$
declare r record; n int := 0;
begin
  if not pode_aprovar_agendas() then raise exception 'Só o fisioterapeuta responsável aprova as agendas'; end if;
  for r in select m.id, m.atleta_id, m.inicio, a.nome from marcacoes m join atletas a on a.id = m.atleta_id
            where m.proposta and (m.inicio at time zone 'Atlantic/Azores')::date = p_data
              and (p_fisio is null or m.fisio_id = p_fisio) loop
    update marcacoes set proposta = false, aprovada_por = auth.uid(), aprovada_em = now() where id = r.id;
    perform notificar_diretores(r.atleta_id, 'marcacao',
      'Fisioterapia: ' || r.nome || ' — ' || to_char(r.inicio at time zone 'Atlantic/Azores', 'DD/MM "às" HH24"h"MI'));
    n := n + 1;
  end loop;
  return n;
end $$;

-- Alterações e cancelamentos de marcações já publicadas notificam os diretores
create or replace function tg_marcacao_aviso() returns trigger
language plpgsql security definer set search_path = fisio, public as $$
declare v_nome text;
begin
  if old.proposta then return new; end if;
  select nome into v_nome from atletas where id = new.atleta_id;
  if new.estado = 'cancelada' and old.estado <> 'cancelada' then
    perform notificar_diretores(new.atleta_id, 'cancelamento',
      'Cancelada: fisioterapia de ' || v_nome || ' em ' || to_char(old.inicio at time zone 'Atlantic/Azores', 'DD/MM "às" HH24"h"MI'));
  elsif new.inicio <> old.inicio and new.estado = 'marcada' then
    perform notificar_diretores(new.atleta_id, 'alteracao',
      'Alterada: fisioterapia de ' || v_nome || ' passa para ' || to_char(new.inicio at time zone 'Atlantic/Azores', 'DD/MM "às" HH24"h"MI'));
  end if;
  return new;
end $$;
drop trigger if exists marcacoes_aviso on marcacoes;
create trigger marcacoes_aviso after update on marcacoes for each row execute function tg_marcacao_aviso();

-- Agenda para diretores: só marcações publicadas dos seus atletas, sem notas
create or replace function agenda_diretor()
returns table (id uuid, atleta_id uuid, inicio timestamptz, duracao_min smallint, fisio text, estado text)
language sql stable security definer set search_path = fisio, public as $$
  select m.id, m.atleta_id, m.inicio, m.duracao_min, p.nome, m.estado
    from marcacoes m join atletas a on a.id = m.atleta_id join perfis p on p.id = m.fisio_id
   where not m.proposta and m.inicio > now() - interval '30 days'
     and (e_clinico() or diretor_ve(a.modalidade, a.escalao, a.equipa_id))
$$;

-- ---------- Segurança ----------
alter table horarios_fisio  enable row level security;
alter table agenda_excecoes enable row level security;
alter table treinos         enable row level security;
alter table agenda_config   enable row level security;
alter table notificacoes    enable row level security;

create policy horarios_ler   on horarios_fisio  for select to authenticated using (meu_papel() is not null);
create policy horarios_gerir on horarios_fisio  for all to authenticated using (e_clinico()) with check (e_clinico());
create policy excecoes_ler   on agenda_excecoes for select to authenticated using (meu_papel() is not null);
create policy excecoes_gerir on agenda_excecoes for all to authenticated using (e_clinico()) with check (e_clinico());
create policy treinos_ler    on treinos         for select to authenticated using (meu_papel() is not null);
create policy treinos_gerir  on treinos         for all to authenticated using (e_clinico()) with check (e_clinico());
create policy config_ler     on agenda_config   for select to authenticated using (meu_papel() is not null);
create policy config_gerir   on agenda_config   for update to authenticated using (e_clinico()) with check (e_clinico());
create policy notif_ler      on notificacoes    for select to authenticated using (perfil_id = auth.uid());
create policy notif_marcar   on notificacoes    for update to authenticated using (perfil_id = auth.uid()) with check (perfil_id = auth.uid());

grant select, insert, update, delete on horarios_fisio, agenda_excecoes, treinos to authenticated;
grant select, update on agenda_config to authenticated;
grant select, update on notificacoes to authenticated;
grant all on horarios_fisio, agenda_excecoes, treinos, agenda_config, notificacoes to service_role;
revoke all on horarios_fisio, agenda_excecoes, treinos, agenda_config, notificacoes from anon;

revoke execute on function pode_aprovar_agendas(), notificar_diretores(uuid,text,text), aprovar_agenda(date,uuid), agenda_diretor() from anon, public;
grant execute on function pode_aprovar_agendas(), aprovar_agenda(date,uuid), agenda_diretor() to authenticated;
-- notificar_diretores é interna: não é exposta a ninguém

-- O responsável pelas agendas (Carlos) cria, edita e apaga marcações de todos os fisioterapeutas
drop policy if exists marcacoes_criar on marcacoes;
create policy marcacoes_criar on marcacoes for insert to authenticated
  with check (e_clinico() and (fisio_id = auth.uid() or meu_papel() = 'admin' or pode_aprovar_agendas()));
drop policy if exists marcacoes_editar on marcacoes;
create policy marcacoes_editar on marcacoes for update to authenticated
  using (fisio_id = auth.uid() or meu_papel() = 'admin' or pode_aprovar_agendas())
  with check (fisio_id = auth.uid() or meu_papel() = 'admin' or pode_aprovar_agendas());
drop policy if exists marcacoes_apagar on marcacoes;
create policy marcacoes_apagar on marcacoes for delete to authenticated
  using (fisio_id = auth.uid() or meu_papel() = 'admin' or pode_aprovar_agendas());
