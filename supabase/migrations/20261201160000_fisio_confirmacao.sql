-- FSC Fisio — Fase 1: confirmação periódica da necessidade de fisioterapia (secção 9).
-- Os diretores atualizam os pedidos pendentes sem contactar os fisioterapeutas.
-- «Já não apresenta queixas» fecha o pedido como resolução comunicada (≠ alta clínica).
-- Nunca se fecha ou elimina um pedido por falta de resposta.
set search_path = fisio, public;

alter table pedidos add column if not exists confirmacao text
  check (confirmacao in ('mantem','melhorar','sem_queixas','indisponivel','aguarda'));
alter table pedidos add column if not exists confirmacao_nota text;
alter table pedidos add column if not exists confirmado_em timestamptz;
alter table pedidos add column if not exists confirmado_por uuid references perfis(id);
alter table pedidos add column if not exists confirmacao_pedida_em timestamptz;
alter table pedidos add column if not exists fecho_tipo text
  check (fecho_tipo in ('resolucao_comunicada','desistencia','clinico'));

-- Guarda: estes campos só mudam através das funções abaixo (ou por fisioterapeutas)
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
    if new.confirmacao is distinct from old.confirmacao or new.confirmado_em is distinct from old.confirmado_em
       or new.confirmacao_pedida_em is distinct from old.confirmacao_pedida_em or new.fecho_tipo is distinct from old.fecho_tipo then
      raise exception 'Use «Atualizar estado» para confirmar o pedido';
    end if;
  end if;
  return new;
end $$;

create or replace function confirmar_pedido(p_pedido uuid, p_opcao text, p_nota text)
returns void language plpgsql security definer set search_path = fisio, public as $$
declare v_mod modalidade; v_esc text; v_eq uuid;
begin
  select a.modalidade, a.escalao, a.equipa_id into v_mod, v_esc, v_eq
    from pedidos p join atletas a on a.id = p.atleta_id where p.id = p_pedido;
  if not found then raise exception 'Pedido inexistente'; end if;
  if not (e_clinico() or diretor_ve(v_mod, v_esc, v_eq)) then raise exception 'Sem permissão'; end if;
  if p_opcao not in ('mantem','melhorar','sem_queixas','indisponivel','aguarda') then raise exception 'Opção inválida'; end if;
  perform set_config('fisio.rpc', '1', true);
  update pedidos set confirmacao = p_opcao, confirmacao_nota = nullif(left(trim(coalesce(p_nota,'')), 1000),''),
         confirmado_em = now(), confirmado_por = auth.uid()
   where id = p_pedido and estado = 'pendente';
  if not found then perform set_config('fisio.rpc', '', true); raise exception 'Este pedido já não está pendente'; end if;
  if p_opcao = 'sem_queixas' then
    update pedidos set estado = 'sem_necessidade', fecho_tipo = 'resolucao_comunicada',
           resposta = 'Resolução comunicada: já não apresenta queixas' || coalesce(' — ' || nullif(trim(p_nota),''), ''),
           respondido_por = auth.uid(), respondido_em = now()
     where id = p_pedido;
  end if;
  perform set_config('fisio.rpc', '', true);
end $$;

-- Pedir atualização: marca os pedidos pendentes que não foram confirmados nos últimos p_dias
create or replace function pedir_confirmacao(p_dias int)
returns int language plpgsql security definer set search_path = fisio, public as $$
declare n int;
begin
  if not e_clinico() then raise exception 'Sem permissão'; end if;
  update pedidos set confirmacao_pedida_em = now()
   where estado = 'pendente'
     and coalesce(confirmado_em, criado_em) < now() - make_interval(days => greatest(coalesce(p_dias,0),0));
  get diagnostics n = row_count;
  return n;
end $$;

-- Os fechos existentes passam a indicar o tipo
create or replace function fechar_pedido(p_pedido uuid, p_motivo text)
returns void language plpgsql security definer set search_path = fisio, public as $$
begin
  if not e_clinico() then raise exception 'Sem permissão'; end if;
  update pedidos set estado = 'sem_necessidade', fecho_tipo = 'clinico', resposta = p_motivo, respondido_por = auth.uid(), respondido_em = now()
   where id = p_pedido and estado = 'pendente';
  if not found then raise exception 'Pedido inexistente ou já respondido'; end if;
end $$;

revoke execute on function confirmar_pedido(uuid,text,text), pedir_confirmacao(int) from anon, public;
grant execute on function confirmar_pedido(uuid,text,text), pedir_confirmacao(int) to authenticated;
