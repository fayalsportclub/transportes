-- FSC Fisio — Fase 1: triagem clínica.
-- Aceitar um pedido deixa de implicar marcação presencial: o fisioterapeuta tria primeiro.
-- Nenhuma decisão é automática; nada é apagado; a data de entrada original mantém-se sempre.
set search_path = fisio, public;

alter table pedidos add column if not exists triagem text
  check (triagem in ('info','aval_focalizada','aval_complexa','continuidade','reavaliacao','monitorizacao','exercicio','referenciacao'));
alter table pedidos add column if not exists triado_em timestamptz;
alter table pedidos add column if not exists triado_por uuid references perfis(id);
alter table pedidos add column if not exists prioridade_fundamento text;
alter table pedidos add column if not exists duracao_prevista smallint check (duracao_prevista between 5 and 120);
alter table pedidos add column if not exists fisio_responsavel uuid references perfis(id);
alter table pedidos add column if not exists data_prevista_de date;
alter table pedidos add column if not exists data_prevista_ate date;
alter table pedidos add column if not exists info_pedida text;
alter table pedidos add column if not exists info_pedida_em timestamptz;
alter table pedidos add column if not exists info_resposta text;
alter table pedidos add column if not exists info_respondida_em timestamptz;

-- Observações clínicas confidenciais da triagem: só fisioterapeutas/gestão clínica
create table if not exists triagem_notas (
  pedido_id     uuid primary key references pedidos(id) on delete cascade,
  notas         text not null default '',
  autor         uuid references perfis(id) default auth.uid(),
  atualizado_em timestamptz not null default now()
);
alter table triagem_notas enable row level security;
create policy triagem_notas_clinico on triagem_notas for all to authenticated using (e_clinico()) with check (e_clinico());
grant select, insert, update, delete on triagem_notas to authenticated;
grant all on triagem_notas to service_role;
revoke all on triagem_notas from anon;

-- Guarda: só o fisioterapeuta decide a triagem (as funções abaixo abrem exceções controladas)
create or replace function tg_pedido_guarda() returns trigger language plpgsql set search_path = fisio, public as $$
begin
  if not e_clinico() and coalesce(current_setting('fisio.rpc', true), '') <> '1' then
    if new.estado <> old.estado or new.resposta is distinct from old.resposta
       or new.episodio_id is distinct from old.episodio_id or new.atleta_id <> old.atleta_id then
      raise exception 'Só o fisioterapeuta pode responder a pedidos';
    end if;
    if new.prioridade is distinct from old.prioridade then
      raise exception 'A prioridade clínica é definida apenas pelo fisioterapeuta';
    end if;
    if new.triagem is distinct from old.triagem or new.triado_em is distinct from old.triado_em
       or new.prioridade_fundamento is distinct from old.prioridade_fundamento
       or new.duracao_prevista is distinct from old.duracao_prevista
       or new.fisio_responsavel is distinct from old.fisio_responsavel
       or new.data_prevista_de is distinct from old.data_prevista_de or new.data_prevista_ate is distinct from old.data_prevista_ate
       or new.info_pedida is distinct from old.info_pedida or new.info_resposta is distinct from old.info_resposta then
      raise exception 'A triagem é feita apenas pelo fisioterapeuta';
    end if;
  end if;
  return new;
end $$;

create or replace function triar_pedido(p_pedido uuid, p_decisao text, p_prioridade text, p_fundamento text,
                                        p_duracao smallint, p_fisio uuid, p_de date, p_ate date,
                                        p_info text, p_notas text)
returns void language plpgsql security definer set search_path = fisio, public as $$
begin
  if not e_clinico() then raise exception 'Sem permissão'; end if;
  if p_decisao is null then raise exception 'Escolha a decisão de triagem'; end if;
  if p_decisao = 'info' and coalesce(trim(p_info),'') = '' then raise exception 'Indique que informação falta'; end if;
  if p_prioridade not in ('normal','urgente') then raise exception 'Prioridade inválida'; end if;
  if p_de is not null and p_ate is not null and p_ate < p_de then raise exception 'Intervalo de datas inválido'; end if;
  update pedidos set
    triagem = p_decisao, triado_em = now(), triado_por = auth.uid(),
    prioridade = p_prioridade, prioridade_fundamento = nullif(trim(p_fundamento),''),
    duracao_prevista = p_duracao, fisio_responsavel = p_fisio,
    data_prevista_de = p_de, data_prevista_ate = p_ate,
    info_pedida    = case when p_decisao = 'info' then trim(p_info) else info_pedida end,
    info_pedida_em = case when p_decisao = 'info' then now() else info_pedida_em end
  where id = p_pedido and estado = 'pendente';
  if not found then raise exception 'Pedido inexistente ou já fechado'; end if;
  if coalesce(trim(p_notas),'') <> '' then
    insert into triagem_notas (pedido_id, notas, autor, atualizado_em) values (p_pedido, trim(p_notas), auth.uid(), now())
    on conflict (pedido_id) do update set notas = excluded.notas, autor = excluded.autor, atualizado_em = now();
  end if;
end $$;

-- O diretor (ou quem vê o atleta) responde ao pedido de informação; o pedido volta a «por triar»
-- mantendo a data de entrada original.
create or replace function responder_info(p_pedido uuid, p_texto text)
returns void language plpgsql security definer set search_path = fisio, public as $$
declare v_mod modalidade; v_esc text; v_eq uuid;
begin
  select a.modalidade, a.escalao, a.equipa_id into v_mod, v_esc, v_eq
    from pedidos p join atletas a on a.id = p.atleta_id where p.id = p_pedido;
  if not found then raise exception 'Pedido inexistente'; end if;
  if not (e_clinico() or diretor_ve(v_mod, v_esc, v_eq)) then raise exception 'Sem permissão'; end if;
  if coalesce(trim(p_texto),'') = '' then raise exception 'Escreva a resposta'; end if;
  perform set_config('fisio.rpc', '1', true);
  update pedidos set info_resposta = left(trim(p_texto), 2000), info_respondida_em = now(), triagem = null
   where id = p_pedido and estado = 'pendente' and triagem = 'info';
  if not found then raise exception 'Este pedido já não aguarda informação'; end if;
  perform set_config('fisio.rpc', '', true);
end $$;

revoke execute on function triar_pedido(uuid,text,text,text,smallint,uuid,date,date,text,text), responder_info(uuid,text) from anon, public;
grant execute on function triar_pedido(uuid,text,text,text,smallint,uuid,date,date,text,text), responder_info(uuid,text) to authenticated;
