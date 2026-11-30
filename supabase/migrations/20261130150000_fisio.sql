-- =====================================================================
-- FSC Fisio — gabinete de fisioterapia (esquema próprio "fisio",
-- separado das tabelas dos transportes no esquema "public").
-- =====================================================================
create schema if not exists fisio;
set search_path = fisio, public;

-- =====================================================================
-- FSC Fisio — Plataforma de gestão de atletas em tratamento
-- Fayal Sport Club · futebol, basquetebol, voleibol
-- Base de dados Supabase (PostgreSQL). Executar no SQL Editor do projeto.
--
-- Perfis:
--   admin   — acesso total (gestão do clube)
--   fisio   — fisioterapeuta: pedidos, processos clínicos, sessões, altas
--   diretor — diretor de escalão(ões) de UMA modalidade: cria pedidos e vê
--             só a disponibilidade dos atletas dos SEUS escalões
--             (nunca vê diagnósticos nem notas clínicas).
--             Sem escalões atribuídos = coordenador (vê a modalidade toda).
--             Sem modalidade nem escalões = diretor geral (vê todas, sem dados clínicos).
-- =====================================================================


-- ---------- Tipos ----------
create type modalidade as enum ('futebol','basquetebol','voleibol');
create type papel as enum ('admin','fisio','diretor');
create type disponibilidade as enum ('por_avaliar','indisponivel','condicionado','apto');

-- ---------- Utilizadores da plataforma ----------
create table perfis (
  id          uuid primary key references auth.users(id) on delete cascade,
  nome        text not null,
  papel       papel not null,
  modalidade  modalidade,
  escaloes    text[] not null default '{}',   -- escalões a cargo do diretor (vazio = modalidade toda)
  telemovel   text,
  ativo       boolean not null default true,
  criado_em   timestamptz not null default now()
);

-- ---------- Atletas (sincronizados da FSC Digital ou criados aqui) ----------
create table atletas (
  id                 uuid primary key default gen_random_uuid(),
  fsc_digital_id     text unique,             -- id do atleta na FSC Digital
  nome               text not null,
  data_nascimento    date,
  genero             char(1) check (genero in ('M','F')),
  modalidade         modalidade,                 -- vazio = por confirmar (só clínicos veem)
  escalao            text not null default 'Por confirmar',
  equipa             text,
  contacto_ee        text,                    -- contacto do atleta ou encarregado de educação
  consentimento_data date,                    -- data do consentimento RGPD (dados de saúde)
  ativo              boolean not null default true,
  criado_em          timestamptz not null default now(),
  atualizado_em      timestamptz not null default now()
);
create index on atletas (modalidade, escalao);

-- ---------- Ficha clínica do atleta (anamnese — só clínicos) ----------
create table fichas_clinicas (
  atleta_id         uuid primary key references atletas(id) on delete cascade,
  membro_dominante  text check (membro_dominante in ('direito','esquerdo','ambos')),
  posicao           text,
  altura_cm         smallint,
  peso_kg           numeric(5,1),
  antecedentes      text,      -- lesões anteriores relevantes
  cirurgias         text,
  doencas           text,      -- condições de saúde relevantes
  medicacao         text,
  alergias          text,
  exame_medico_data date,      -- validade do exame médico-desportivo
  notas             text,
  atualizado_em     timestamptz not null default now(),
  atualizado_por    uuid default auth.uid()
);

-- ---------- Pedidos de fisioterapia (o formulário em papel, digital) ----------
create table pedidos (
  id                uuid primary key default gen_random_uuid(),
  atleta_id         uuid not null references atletas(id) on delete cascade,
  criado_por        uuid references perfis(id) default auth.uid(),
  criado_em         timestamptz not null default now(),
  prioridade        text not null default 'normal' check (prioridade in ('normal','urgente')),
  localizacao       text not null,                        -- localização da queixa
  data_inicio       date,
  como_surgiu       text,
  contexto          text check (contexto in ('treino','jogo','fora_clube','desconhecido')),
  dor               smallint check (dor between 0 and 10),
  edema             boolean,
  limitacao         text,                                 -- limitação do movimento
  capacidade        text check (capacidade in ('normal','limitado','nao_treina')),
  evolucao          text check (evolucao in ('melhorar','igual','piorar')),
  avaliado_antes    boolean,
  tratamento_previo text,
  observacoes       text,
  estado            text not null default 'pendente' check (estado in ('pendente','aceite','recusado')),
  resposta          text,
  respondido_por    uuid references perfis(id),
  respondido_em     timestamptz,
  episodio_id       uuid
);
create index on pedidos (estado, criado_em desc);

-- ---------- Episódios (cada lesão/queixa = um processo clínico) ----------
create table episodios (
  id                uuid primary key default gen_random_uuid(),
  atleta_id         uuid not null references atletas(id) on delete cascade,
  pedido_id         uuid references pedidos(id) on delete set null,
  aberto_em         date not null default current_date,
  aberto_por        uuid references perfis(id) default auth.uid(),
  data_lesao        date,
  regiao            text not null,           -- região corporal (lista IOC 2020)
  lado              text check (lado in ('esquerdo','direito','bilateral','central','na')),
  tecido            text,                    -- tecido/estrutura (categorias IOC 2020)
  diagnostico       text,
  mecanismo         text check (mecanismo in ('contacto','sem_contacto','sobrecarga','desconhecido')),
  inicio            text check (inicio in ('subito','gradual')),
  contexto          text check (contexto in ('treino','jogo','fora_clube','desconhecido')),
  recidiva          boolean not null default false,
  fase              text not null default 'avaliacao'
                    check (fase in ('avaliacao','tratamento','encaminhado','alta')),
  tratamento_tipos  text[] not null default '{}',   -- ex.: fisioterapia, reforço em ginásio, repouso, imobilização
  tratamento_descricao text,
  seguro_estado     text not null default 'nao_ativado'
                    check (seguro_estado in ('nao_ativado','a_participar','participado','aceite','recusado','encerrado')),
  seguro_data       date,                    -- data da participação à seguradora
  seguro_seguradora text,
  seguro_processo   text,                    -- n.º de processo/sinistro
  seguro_notas      text,
  disponibilidade   disponibilidade not null default 'indisponivel',
  previsao_regresso date,
  estado            text not null default 'ativo' check (estado in ('ativo','alta')),
  alta_em           date,
  alta_por          uuid references perfis(id),
  alta_criterios    text[] not null default '{}',
  alta_notas        text,
  criado_em         timestamptz not null default now(),
  atualizado_em     timestamptz not null default now()
);
create index on episodios (atleta_id, estado);
alter table pedidos add constraint pedidos_episodio_fk foreign key (episodio_id) references episodios(id) on delete set null;

-- ---------- Sessões / atendimentos (nota SOAP) ----------
create table sessoes (
  id               uuid primary key default gen_random_uuid(),
  episodio_id      uuid not null references episodios(id) on delete cascade,
  data             date not null default current_date,
  fisio_id         uuid references perfis(id) default auth.uid(),
  presenca         text not null default 'compareceu' check (presenca in ('compareceu','atrasado_atendido')),
  dor              smallint check (dor between 0 and 10),
  subjetivo        text,     -- S: o que o atleta refere
  objetivo         text,     -- O: avaliação/testes
  avaliacao        text,     -- A: análise do fisioterapeuta
  plano            text,     -- P: plano
  tecnicas         text[] not null default '{}',
  plano_casa       text,     -- exercícios para casa
  disponibilidade  disponibilidade,
  proxima_sessao   date,
  criado_em        timestamptz not null default now()
);
create index on sessoes (episodio_id, data desc);

-- ---------- Histórico de disponibilidade (para calcular dias de ausência) ----------
create table disponibilidade_log (
  id           bigserial primary key,
  episodio_id  uuid not null references episodios(id) on delete cascade,
  em           timestamptz not null default now(),
  estado       disponibilidade not null,
  por          uuid default auth.uid()
);

-- ---------- Registo de auditoria ----------
create table auditoria (
  id        bigserial primary key,
  em        timestamptz not null default now(),
  quem      uuid default auth.uid(),
  tabela    text not null,
  registo   uuid,
  acao      text not null
);

-- ---------- Agenda dos fisioterapeutas ----------
create table marcacoes (
  id            uuid primary key default gen_random_uuid(),
  atleta_id     uuid not null references atletas(id) on delete cascade,
  episodio_id   uuid references episodios(id) on delete set null,
  fisio_id      uuid not null references perfis(id) default auth.uid(),
  inicio        timestamptz not null,
  duracao_min   smallint not null default 45 check (duracao_min between 10 and 240),
  local         text,
  estado        text not null default 'marcada'
                check (estado in ('marcada','compareceu','atrasado_atendido','atrasado_nao_atendido','faltou','cancelada')),
  notas         text,
  criado_em     timestamptz not null default now()
);
create index on marcacoes (inicio);

-- ---------- Material e encomendas do gabinete de fisioterapia ----------
create table materiais (
  id            uuid primary key default gen_random_uuid(),
  nome          text not null,
  categoria     text not null default 'consumivel'
                check (categoria in ('consumivel','ligaduras','medicacao_topica','equipamento','exercicio','outro')),
  unidade       text not null default 'un',
  stock         numeric(10,2) not null default 0,
  stock_minimo  numeric(10,2) not null default 0,
  fornecedor    text,
  preco_ref     numeric(10,2),
  ativo         boolean not null default true,
  criado_em     timestamptz not null default now()
);

create table encomendas (
  id            uuid primary key default gen_random_uuid(),
  numero        bigserial unique,
  criada_por    uuid references perfis(id) default auth.uid(),
  criada_em     timestamptz not null default now(),
  fornecedor    text,
  estado        text not null default 'rascunho'
                check (estado in ('rascunho','submetida','aprovada','recusada','encomendada','recebida')),
  justificacao  text,
  decisao_por   uuid references perfis(id),
  decisao_em    timestamptz,
  decisao_nota  text,
  recebida_em   date
);

create table encomenda_itens (
  id            uuid primary key default gen_random_uuid(),
  encomenda_id  uuid not null references encomendas(id) on delete cascade,
  material_id   uuid references materiais(id),
  descricao     text not null,
  quantidade    numeric(10,2) not null check (quantidade > 0),
  preco_unit    numeric(10,2)
);

-- =====================================================================
-- Funções auxiliares
-- =====================================================================
create or replace function meu_papel() returns papel
language sql stable security definer set search_path = fisio, public as $$
  select papel from perfis where id = auth.uid() and ativo
$$;

create or replace function minha_modalidade() returns modalidade
language sql stable security definer set search_path = fisio, public as $$
  select modalidade from perfis where id = auth.uid() and ativo
$$;

create or replace function meus_escaloes() returns text[]
language sql stable security definer set search_path = fisio, public as $$
  select coalesce(escaloes,'{}') from perfis where id = auth.uid() and ativo
$$;

-- o diretor vê este atleta? (mesma modalidade e, se tiver escalões, um deles)
create or replace function diretor_ve(p_modalidade modalidade, p_escalao text) returns boolean
language sql stable security definer set search_path = fisio, public as $$
  select coalesce(meu_papel() = 'diretor'
         and (minha_modalidade() is null or p_modalidade = minha_modalidade())
         and (cardinality(meus_escaloes()) = 0 or p_escalao = any(meus_escaloes())), false)
$$;

create or replace function e_clinico() returns boolean
language sql stable security definer set search_path = fisio, public as $$
  select coalesce(meu_papel() in ('admin','fisio'), false)
$$;

-- updated_at
create or replace function tg_atualizado() returns trigger language plpgsql set search_path = fisio, public as $$
begin new.atualizado_em := now(); return new; end $$;
create trigger atletas_upd before update on atletas for each row execute function tg_atualizado();
create trigger episodios_upd before update on episodios for each row execute function tg_atualizado();
create or replace function tg_ficha_upd() returns trigger language plpgsql set search_path = fisio, public as $$
begin new.atualizado_em := now(); new.atualizado_por := auth.uid(); return new; end $$;
create trigger fichas_upd before update on fichas_clinicas for each row execute function tg_ficha_upd();

-- log de disponibilidade
create or replace function tg_disp_log() returns trigger
language plpgsql security definer set search_path = fisio, public as $$
begin
  if tg_op = 'INSERT' or new.disponibilidade is distinct from old.disponibilidade then
    insert into disponibilidade_log (episodio_id, estado) values (new.id, new.disponibilidade);
  end if;
  return new;
end $$;
create trigger episodios_disp after insert or update of disponibilidade on episodios
  for each row execute function tg_disp_log();

-- uma sessão com disponibilidade atualiza o episódio
create or replace function tg_sessao_disp() returns trigger
language plpgsql security definer set search_path = fisio, public as $$
begin
  if new.disponibilidade is not null then
    update episodios set disponibilidade = new.disponibilidade
     where id = new.episodio_id and estado = 'ativo';
  end if;
  return new;
end $$;
create trigger sessoes_disp after insert on sessoes for each row execute function tg_sessao_disp();

-- auditoria
create or replace function tg_auditoria() returns trigger
language plpgsql security definer set search_path = fisio, public as $$
begin
  insert into auditoria (tabela, registo, acao)
  values (tg_table_name, coalesce(new.id, old.id), lower(tg_op));
  return coalesce(new, old);
end $$;
create trigger aud_pedidos   after insert or update or delete on pedidos   for each row execute function tg_auditoria();
create trigger aud_episodios after insert or update or delete on episodios for each row execute function tg_auditoria();
create trigger aud_sessoes   after insert or update or delete on sessoes   for each row execute function tg_auditoria();

-- =====================================================================
-- Operações (RPC) — chamadas pela aplicação
-- =====================================================================

-- Fisioterapeuta aceita um pedido e abre o processo clínico (atómico)
create or replace function aceitar_pedido(p_pedido uuid, p_episodio jsonb, p_resposta text default null)
returns uuid language plpgsql security definer set search_path = fisio, public as $$
declare v_ep uuid; v_atleta uuid;
begin
  if not e_clinico() then raise exception 'Sem permissão'; end if;
  select atleta_id into v_atleta from pedidos where id = p_pedido and estado = 'pendente' for update;
  if v_atleta is null then raise exception 'Pedido inexistente ou já respondido'; end if;
  v_ep := abrir_episodio(v_atleta, p_episodio, p_pedido);
  update pedidos set estado = 'aceite', episodio_id = v_ep, resposta = p_resposta,
         respondido_por = auth.uid(), respondido_em = now()
   where id = p_pedido;
  return v_ep;
end $$;

-- Abre um processo clínico (com ou sem pedido)
create or replace function abrir_episodio(p_atleta uuid, p_dados jsonb, p_pedido uuid default null)
returns uuid language plpgsql security definer set search_path = fisio, public as $$
declare v_ep uuid;
begin
  if not e_clinico() then raise exception 'Sem permissão'; end if;
  insert into episodios (atleta_id, pedido_id, data_lesao, regiao, lado, tecido, diagnostico,
                         mecanismo, inicio, contexto, recidiva, disponibilidade, previsao_regresso,
                         fase, tratamento_tipos, tratamento_descricao)
  values (p_atleta, p_pedido,
          nullif(p_dados->>'data_lesao','')::date,
          p_dados->>'regiao',
          nullif(p_dados->>'lado',''),
          nullif(p_dados->>'tecido',''),
          nullif(p_dados->>'diagnostico',''),
          nullif(p_dados->>'mecanismo',''),
          nullif(p_dados->>'inicio',''),
          nullif(p_dados->>'contexto',''),
          coalesce((p_dados->>'recidiva')::boolean, false),
          coalesce(nullif(p_dados->>'disponibilidade','')::disponibilidade, 'indisponivel'),
          nullif(p_dados->>'previsao_regresso','')::date,
          coalesce(nullif(p_dados->>'fase',''), 'avaliacao'),
          coalesce(array(select jsonb_array_elements_text(p_dados->'tratamento_tipos')), '{}'),
          nullif(p_dados->>'tratamento_descricao',''))
  returning id into v_ep;
  return v_ep;
end $$;

-- Recusar / encaminhar um pedido
create or replace function recusar_pedido(p_pedido uuid, p_resposta text)
returns void language plpgsql security definer set search_path = fisio, public as $$
begin
  if not e_clinico() then raise exception 'Sem permissão'; end if;
  update pedidos set estado = 'recusado', resposta = p_resposta,
         respondido_por = auth.uid(), respondido_em = now()
   where id = p_pedido and estado = 'pendente';
  if not found then raise exception 'Pedido inexistente ou já respondido'; end if;
end $$;

-- Alta clínica
create or replace function dar_alta(p_episodio uuid, p_data date, p_criterios text[], p_notas text)
returns void language plpgsql security definer set search_path = fisio, public as $$
begin
  if not e_clinico() then raise exception 'Sem permissão'; end if;
  update episodios set estado = 'alta', fase = 'alta', disponibilidade = 'apto', alta_em = coalesce(p_data, current_date),
         alta_por = auth.uid(), alta_criterios = coalesce(p_criterios,'{}'), alta_notas = p_notas
   where id = p_episodio and estado = 'ativo';
  if not found then raise exception 'Processo inexistente ou já com alta'; end if;
end $$;

-- Encomenda: decisão (admin) e receção (fisio/admin) — a receção soma ao stock
create or replace function decidir_encomenda(p_encomenda uuid, p_aprovar boolean, p_nota text)
returns void language plpgsql security definer set search_path = fisio, public as $$
begin
  if meu_papel() <> 'admin' then raise exception 'Só a gestão do clube aprova encomendas'; end if;
  update encomendas set estado = case when p_aprovar then 'aprovada' else 'recusada' end,
         decisao_por = auth.uid(), decisao_em = now(), decisao_nota = p_nota
   where id = p_encomenda and estado = 'submetida';
  if not found then raise exception 'Encomenda não está submetida'; end if;
end $$;

create or replace function receber_encomenda(p_encomenda uuid, p_data date)
returns void language plpgsql security definer set search_path = fisio, public as $$
begin
  if not e_clinico() then raise exception 'Sem permissão'; end if;
  update encomendas set estado = 'recebida', recebida_em = coalesce(p_data, current_date)
   where id = p_encomenda and estado in ('aprovada','encomendada');
  if not found then raise exception 'Encomenda não está aprovada'; end if;
  update materiais m set stock = m.stock + i.quantidade
    from encomenda_itens i where i.encomenda_id = p_encomenda and i.material_id = m.id;
end $$;

-- Seguro desportivo: atualizável pelos clínicos e pelos diretores/secretaria que veem o atleta
create or replace function atualizar_seguro(p_episodio uuid, p_estado text, p_data date,
                                            p_seguradora text, p_processo text, p_notas text)
returns void language plpgsql security definer set search_path = fisio, public as $$
declare v_mod modalidade; v_esc text;
begin
  select a.modalidade, a.escalao into v_mod, v_esc
    from episodios e join atletas a on a.id = e.atleta_id where e.id = p_episodio;
  if not found then raise exception 'Processo inexistente'; end if;
  if not (e_clinico() or diretor_ve(v_mod, v_esc)) then raise exception 'Sem permissão'; end if;
  update episodios set seguro_estado = p_estado, seguro_data = p_data, seguro_seguradora = p_seguradora,
         seguro_processo = p_processo, seguro_notas = p_notas
   where id = p_episodio;
end $$;

-- Disponibilidade dos atletas SEM dados clínicos (para diretores e para a FSC Digital)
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
     and (e_clinico() or diretor_ve(a.modalidade, a.escalao))
$$;

-- =====================================================================
-- Segurança por linha (RLS)
-- =====================================================================
alter table perfis              enable row level security;
alter table atletas             enable row level security;
alter table pedidos             enable row level security;
alter table episodios           enable row level security;
alter table sessoes             enable row level security;
alter table disponibilidade_log enable row level security;
alter table auditoria           enable row level security;
alter table fichas_clinicas     enable row level security;
alter table marcacoes           enable row level security;
alter table materiais           enable row level security;
alter table encomendas          enable row level security;
alter table encomenda_itens     enable row level security;

-- perfis: todos os utilizadores ativos veem nomes; só admin gere
create policy perfis_ler   on perfis for select to authenticated using (meu_papel() is not null);
create policy perfis_admin on perfis for all    to authenticated using (meu_papel() = 'admin') with check (meu_papel() = 'admin');

-- atletas: clínicos veem todos; diretor só a sua modalidade; escrita admin/fisio
create policy atletas_ler on atletas for select to authenticated
  using (e_clinico() or diretor_ve(modalidade, escalao));
create policy atletas_escrever on atletas for all to authenticated
  using (e_clinico()) with check (e_clinico());

-- pedidos
create policy pedidos_ler on pedidos for select to authenticated
  using (e_clinico() or exists (select 1 from atletas a where a.id = atleta_id and diretor_ve(a.modalidade, a.escalao)));
create policy pedidos_criar on pedidos for insert to authenticated
  with check (
    e_clinico()
    or (meu_papel() = 'diretor' and criado_por = auth.uid()
        and exists (select 1 from atletas a where a.id = atleta_id and diretor_ve(a.modalidade, a.escalao))));
create policy pedidos_editar_clinico on pedidos for update to authenticated
  using (e_clinico()) with check (e_clinico());
create policy pedidos_editar_diretor on pedidos for update to authenticated
  using (meu_papel() = 'diretor' and criado_por = auth.uid() and estado = 'pendente')
  with check (criado_por = auth.uid() and estado = 'pendente');
create policy pedidos_apagar on pedidos for delete to authenticated using (meu_papel() = 'admin');

-- dados clínicos: só admin e fisio
create policy episodios_clinico on episodios for all to authenticated using (e_clinico()) with check (e_clinico());
create policy sessoes_clinico   on sessoes   for all to authenticated using (e_clinico()) with check (e_clinico());
create policy displog_clinico   on disponibilidade_log for select to authenticated using (e_clinico());
create policy auditoria_admin   on auditoria for select to authenticated using (meu_papel() = 'admin');
-- agenda: clínicos veem a lista global; cada fisio só mexe nas suas marcações (admin em todas)
create policy marcacoes_ler on marcacoes for select to authenticated using (e_clinico());
create policy marcacoes_criar on marcacoes for insert to authenticated
  with check (e_clinico() and (fisio_id = auth.uid() or meu_papel() = 'admin'));
create policy marcacoes_editar on marcacoes for update to authenticated
  using (fisio_id = auth.uid() or meu_papel() = 'admin')
  with check (fisio_id = auth.uid() or meu_papel() = 'admin');
create policy marcacoes_apagar on marcacoes for delete to authenticated
  using (fisio_id = auth.uid() or meu_papel() = 'admin');
create policy fichas_clinico    on fichas_clinicas for all to authenticated using (e_clinico()) with check (e_clinico());
create policy materiais_clinico on materiais for all to authenticated using (e_clinico()) with check (e_clinico());
create policy encomendas_clinico on encomendas for all to authenticated using (e_clinico()) with check (e_clinico());
create policy itens_clinico     on encomenda_itens for all to authenticated using (e_clinico()) with check (e_clinico());

-- Diretores não podem alterar o estado de um pedido (só o conteúdo enquanto pendente)
create or replace function tg_pedido_guarda() returns trigger language plpgsql set search_path = fisio, public as $$
begin
  if not e_clinico() then
    if new.estado <> old.estado or new.resposta is distinct from old.resposta
       or new.episodio_id is distinct from old.episodio_id or new.atleta_id <> old.atleta_id then
      raise exception 'Só o fisioterapeuta pode responder a pedidos';
    end if;
  end if;
  return new;
end $$;
create trigger pedidos_guarda before update on pedidos for each row execute function tg_pedido_guarda();

-- Só a gestão (admin) aprova ou recusa encomendas
create or replace function tg_encomenda_guarda() returns trigger language plpgsql set search_path = fisio, public as $$
begin
  if coalesce(meu_papel()::text,'') <> 'admin' and new.estado in ('aprovada','recusada')
     and new.estado is distinct from old.estado then
    raise exception 'Só a gestão do clube aprova encomendas';
  end if;
  return new;
end $$;
create trigger encomendas_guarda before update on encomendas for each row execute function tg_encomenda_guarda();

-- ---------- Acessos ao esquema ----------
grant usage on schema fisio to authenticated, service_role;
grant select, insert, update, delete on all tables in schema fisio to authenticated;
grant all on all tables in schema fisio to service_role;
grant usage, select on all sequences in schema fisio to authenticated, service_role;
revoke all on schema fisio from anon;
revoke execute on all functions in schema fisio from anon, public;
grant execute on all functions in schema fisio to authenticated, service_role;

-- ---------- Primeiro administrador: a conta de administração já existente no clube ----------
insert into fisio.perfis (id, nome, papel)
select id, 'Sandro Pereira', 'admin' from public.profiles where username = 'admin' and role = 'admin'
on conflict (id) do nothing;
