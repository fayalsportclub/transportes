-- FSC Fisio — Pedido «Agendado» e prioridade só na triagem.
-- 1) Quando um atleta com pedido pendente é agendado (marcação «marcada», não proposta), o pedido sai da lista de
--    espera e fica «Agendado» (pedidos.marcacao_id). Continua 'pendente' por baixo, para a triagem, o «Aceitar»
--    e o «Já não precisa» funcionarem como antes, e mantém o criado_em → a ordem de entrada original.
-- 2) Se a marcação for cancelada, apagada, ou o atleta faltar/chegar tarde e não ser atendido, o pedido volta
--    à lista de espera na posição original.
-- 3) Todos os pedidos entram com prioridade normal: a prioridade clínica é definida só na triagem (triar_pedido).
set search_path = fisio, public;

alter table pedidos add column if not exists marcacao_id uuid references marcacoes(id) on delete set null;
alter table pedidos add column if not exists agendado_em timestamptz;
create index if not exists pedidos_marcacao_idx on pedidos (marcacao_id);

-- Antes de gravar a marcação: liga-a ao pedido pendente mais antigo do atleta ainda por agendar
create or replace function tg_marcacao_liga_pedido() returns trigger language plpgsql security definer set search_path = fisio, public as $$
begin
  if new.estado = 'marcada' and not coalesce(new.proposta, false) and new.pedido_id is null then
    select id into new.pedido_id from pedidos
     where atleta_id = new.atleta_id and estado = 'pendente' and (marcacao_id is null or marcacao_id = new.id)
     order by criado_em limit 1;
  end if;
  return new;
end $$;
drop trigger if exists marcacoes_liga_pedido on marcacoes;
create trigger marcacoes_liga_pedido before insert or update on marcacoes for each row execute function tg_marcacao_liga_pedido();

-- Depois de gravar/apagar: atualiza o estado «Agendado» do pedido
create or replace function tg_marcacao_agenda_pedido() returns trigger language plpgsql security definer set search_path = fisio, public as $$
declare v_rpc text := coalesce(current_setting('fisio.rpc', true), '');
begin
  perform set_config('fisio.rpc', '1', true);
  if tg_op in ('UPDATE','DELETE') then
    -- a marcação deixou de contar (cancelada, falta, apagada, voltou a proposta ou mudou de atleta): volta à lista
    if tg_op = 'DELETE' or new.estado in ('cancelada','faltou','atrasado_nao_atendido') or coalesce(new.proposta,false)
       or new.atleta_id <> old.atleta_id or new.pedido_id is distinct from old.pedido_id then
      update pedidos set marcacao_id = null, agendado_em = null where marcacao_id = old.id;
    end if;
  end if;
  if tg_op in ('INSERT','UPDATE') and new.pedido_id is not null and new.estado = 'marcada' and not coalesce(new.proposta,false) then
    update pedidos set marcacao_id = new.id, agendado_em = coalesce(agendado_em, now())
     where id = new.pedido_id and estado = 'pendente' and (marcacao_id is null or marcacao_id = new.id);
  end if;
  perform set_config('fisio.rpc', v_rpc, true);   -- repõe o valor anterior (pode estar dentro de outra RPC)
  return null;
end $$;
drop trigger if exists marcacoes_agenda_pedido on marcacoes;
create trigger marcacoes_agenda_pedido after insert or update or delete on marcacoes for each row execute function tg_marcacao_agenda_pedido();

-- Quem não é clínico não pode mexer no estado «Agendado»
create or replace function tg_pedido_agendado_guarda() returns trigger language plpgsql set search_path = fisio, public as $$
begin
  if not e_clinico() and coalesce(current_setting('fisio.rpc', true), '') <> '1'
     and (new.marcacao_id is distinct from old.marcacao_id or new.agendado_em is distinct from old.agendado_em) then
    raise exception 'Só o fisioterapeuta agenda pedidos';
  end if;
  return new;
end $$;
drop trigger if exists pedidos_agendado_guarda on pedidos;
create trigger pedidos_agendado_guarda before update on pedidos for each row execute function tg_pedido_agendado_guarda();

-- Prioridade: todos os pedidos novos entram como normais (a triagem define a prioridade)
create or replace function tg_pedido_prioridade_novo() returns trigger language plpgsql set search_path = fisio, public as $$
begin
  new.prioridade := 'normal'; new.prioridade_fundamento := null;
  return new;
end $$;

-- Acerto: marcações futuras já feitas (ex.: as de hoje) ligam-se aos pedidos pendentes desses atletas
do $$
declare m record; v_ped uuid;
begin
  perform set_config('fisio.rpc', '1', true);
  for m in select * from marcacoes where estado = 'marcada' and not coalesce(proposta,false) and inicio >= now() - interval '1 day' order by inicio loop
    v_ped := m.pedido_id;
    if v_ped is null then
      select id into v_ped from pedidos where atleta_id = m.atleta_id and estado = 'pendente' and marcacao_id is null order by criado_em limit 1;
    end if;
    if v_ped is not null then
      update pedidos set marcacao_id = m.id, agendado_em = now() where id = v_ped and estado = 'pendente' and marcacao_id is null;
      update marcacoes set pedido_id = v_ped where id = m.id and pedido_id is null;
    end if;
  end loop;
  perform set_config('fisio.rpc', '', true);
end $$;
