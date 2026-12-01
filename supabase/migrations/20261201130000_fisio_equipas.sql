-- FSC Fisio — Fase 1: equipas (A, B, …) e diretores associados a uma ou várias equipas.
-- Conversão segura dos dados atuais:
--   * cria uma equipa «A» por cada modalidade/escalão já usado (atletas e diretores);
--   * associa cada atleta à equipa «A» do seu escalão;
--   * cada diretor mantém exatamente o que via: as equipas dos seus escalões
--     (ou de toda a modalidade); quem via tudo (diretora geral) fica com «acesso a todas».
-- As colunas antigas (perfis.modalidade/escaloes) mantêm-se, mas deixam de dar acesso.
set search_path = fisio, public;

create table if not exists equipas (
  id          uuid primary key default gen_random_uuid(),
  modalidade  modalidade not null,
  escalao     text not null,
  nome        text not null default 'A',
  ativo       boolean not null default true,
  -- agenda: preferência de marcar antes do treino só quando o atleta consegue treinar
  antes_treino_so_se_treina boolean not null default true,
  criado_em   timestamptz not null default now(),
  unique (modalidade, escalao, nome)
);

create table if not exists diretor_equipas (
  perfil_id  uuid not null references perfis(id) on delete cascade,
  equipa_id  uuid not null references equipas(id) on delete cascade,
  criado_em  timestamptz not null default now(),
  primary key (perfil_id, equipa_id)
);

alter table perfis  add column if not exists acesso_global boolean not null default false;
alter table atletas add column if not exists equipa_id uuid references equipas(id) on delete set null;
create index if not exists atletas_equipa_idx on atletas(equipa_id);
create index if not exists diretor_equipas_equipa_idx on diretor_equipas(equipa_id);

-- ---------- Conversão dos dados atuais ----------
insert into equipas (modalidade, escalao, nome)
select distinct modalidade, escalao, 'A' from atletas
 where modalidade is not null and coalesce(escalao,'') <> ''
on conflict do nothing;

insert into equipas (modalidade, escalao, nome)
select distinct p.modalidade, e, 'A' from perfis p, unnest(p.escaloes) e
 where p.papel = 'diretor' and p.modalidade is not null and coalesce(e,'') <> ''
on conflict do nothing;

update atletas a set equipa_id = q.id
  from equipas q
 where a.equipa_id is null and q.modalidade = a.modalidade and q.escalao = a.escalao and q.nome = 'A';

update perfis set acesso_global = true
 where papel = 'diretor' and modalidade is null and cardinality(escaloes) = 0;

insert into diretor_equipas (perfil_id, equipa_id)
select p.id, q.id from perfis p join equipas q
    on (p.modalidade is null or q.modalidade = p.modalidade)
   and (cardinality(p.escaloes) = 0 or q.escalao = any(p.escaloes))
 where p.papel = 'diretor' and not p.acesso_global
on conflict do nothing;

-- ---------- Regras de acesso ----------
create or replace function meu_acesso_global() returns boolean
language sql stable security definer set search_path = fisio, public as $$
  select coalesce((select acesso_global from perfis where id = auth.uid() and ativo), false)
$$;

-- Versão com equipa: o diretor vê o atleta se tiver a equipa dele;
-- atletas ainda sem equipa ficam visíveis aos diretores de equipas do mesmo escalão.
create or replace function diretor_ve(p_modalidade modalidade, p_escalao text, p_equipa uuid) returns boolean
language sql stable security definer set search_path = fisio, public as $$
  select coalesce(meu_papel() = 'diretor' and (
           meu_acesso_global()
           or exists (select 1 from diretor_equipas de join equipas q on q.id = de.equipa_id
                       where de.perfil_id = auth.uid() and q.ativo
                         and ((p_equipa is not null and q.id = p_equipa)
                           or (p_equipa is null and q.modalidade = p_modalidade and q.escalao = p_escalao)))), false)
$$;

-- Versão antiga (sem equipa), usada por funções que só conhecem modalidade/escalão
create or replace function diretor_ve(p_modalidade modalidade, p_escalao text) returns boolean
language sql stable security definer set search_path = fisio, public as $$
  select coalesce(meu_papel() = 'diretor' and (
           meu_acesso_global()
           or exists (select 1 from diretor_equipas de join equipas q on q.id = de.equipa_id
                       where de.perfil_id = auth.uid() and q.ativo
                         and q.modalidade = p_modalidade and q.escalao = p_escalao)), false)
$$;

drop policy if exists atletas_ler on atletas;
create policy atletas_ler on atletas for select to authenticated
  using (e_clinico() or diretor_ve(modalidade, escalao, equipa_id));

drop policy if exists pedidos_ler on pedidos;
create policy pedidos_ler on pedidos for select to authenticated
  using (e_clinico() or exists (select 1 from atletas a where a.id = atleta_id and diretor_ve(a.modalidade, a.escalao, a.equipa_id)));

drop policy if exists pedidos_criar on pedidos;
create policy pedidos_criar on pedidos for insert to authenticated
  with check (
    e_clinico()
    or (meu_papel() = 'diretor' and criado_por = auth.uid()
        and exists (select 1 from atletas a where a.id = atleta_id and diretor_ve(a.modalidade, a.escalao, a.equipa_id))));

create or replace function estado_atletas()
returns table (atleta_id uuid, fsc_digital_id text, nome text, modalidade modalidade, escalao text,
               disponibilidade disponibilidade, previsao_regresso date, em_tratamento_desde date,
               episodio_id uuid, fase text, seguro_estado text, seguro_data date, seguro_seguradora text, seguro_processo text)
language sql stable security definer set search_path = fisio, public as $$
  select a.id, a.fsc_digital_id, a.nome, a.modalidade, a.escalao,
         e.disponibilidade, e.previsao_regresso, e.aberto_em,
         e.id, e.fase, e.seguro_estado, e.seguro_data, e.seguro_seguradora, e.seguro_processo
    from atletas a
    join lateral (
      select * from episodios x where x.atleta_id = a.id and x.estado = 'ativo'
      order by case x.disponibilidade when 'indisponivel' then 0 when 'por_avaliar' then 1 when 'condicionado' then 2 else 3 end, x.aberto_em
      limit 1) e on true
   where meu_papel() is not null
     and (e_clinico() or diretor_ve(a.modalidade, a.escalao, a.equipa_id))
$$;

-- ---------- Segurança das tabelas novas ----------
alter table equipas         enable row level security;
alter table diretor_equipas enable row level security;

create policy equipas_ler   on equipas for select to authenticated using (meu_papel() is not null);
create policy equipas_admin on equipas for all    to authenticated using (meu_papel() = 'admin') with check (meu_papel() = 'admin');
create policy dir_eq_ler    on diretor_equipas for select to authenticated using (meu_papel() = 'admin' or perfil_id = auth.uid());
create policy dir_eq_admin  on diretor_equipas for all    to authenticated using (meu_papel() = 'admin') with check (meu_papel() = 'admin');

grant select, insert, update, delete on equipas, diretor_equipas to authenticated;
grant all on equipas, diretor_equipas to service_role;
revoke all on equipas, diretor_equipas from anon;
revoke execute on function meu_acesso_global(), diretor_ve(modalidade, text, uuid) from public, anon;
grant execute on function meu_acesso_global(), diretor_ve(modalidade, text, uuid) to authenticated, service_role;

-- Histórico de alterações das equipas (registo na auditoria)
create trigger aud_equipas after insert or update or delete on equipas for each row execute function tg_auditoria();
