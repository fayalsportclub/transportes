-- FSC Fisio — Fase 1: a prioridade clínica é atribuída exclusivamente pelos fisioterapeutas.
-- 1) O formulário público deixa de marcar pedidos como urgentes automaticamente.
-- 2) Quem não é fisioterapeuta não pode definir nem alterar a prioridade (garantido na base de dados).
-- 3) Novo: pedido de avaliação célere por necessidade competitiva e próximo compromisso,
--    apenas informativos — não alteram a posição na lista.
-- Os pedidos já marcados como urgentes NÃO são alterados: ficam para revisão do fisioterapeuta.
set search_path = fisio, public;

alter table pedidos add column if not exists pedido_celere boolean not null default false;
alter table pedidos add column if not exists proximo_compromisso text;

create or replace function formulario_submeter(p_token uuid, d jsonb) returns void
language plpgsql security definer set search_path = fisio, public as $$
declare v_id uuid; v_dor smallint;
begin
  select id into v_id from pedidos
   where form_token = p_token and form_preenchido_em is null and form_expira > now() and estado = 'pendente' for update;
  if v_id is null then raise exception 'Este link já não está disponível'; end if;
  v_dor := nullif(d->>'dor','')::smallint;
  if v_dor is not null and (v_dor < 0 or v_dor > 10) then raise exception 'Dor inválida'; end if;
  update pedidos set
    localizacao      = coalesce(nullif(left(d->>'localizacao', 200),''), localizacao),
    data_inicio      = coalesce(nullif(d->>'data_inicio','')::date, data_inicio),
    contexto         = coalesce(nullif(d->>'contexto','') , contexto),
    como_surgiu      = coalesce(nullif(left(d->>'como_surgiu', 1000),''), como_surgiu),
    dor              = coalesce(v_dor, dor),
    edema            = coalesce((d->>'edema')::boolean, edema),
    limitacao        = coalesce(nullif(left(d->>'limitacao', 500),''), limitacao),
    capacidade       = coalesce(nullif(d->>'capacidade',''), capacidade),
    evolucao         = coalesce(nullif(d->>'evolucao',''), evolucao),
    avaliado_antes   = coalesce((d->>'avaliado_antes')::boolean, avaliado_antes),
    tratamento_previo= coalesce(nullif(left(d->>'tratamento_previo', 500),''), tratamento_previo),
    observacoes      = concat_ws(E'\n', nullif(observacoes,''), nullif('Atleta/encarregado: ' || left(d->>'observacoes', 1000), 'Atleta/encarregado: ')),
    preenchido_por_atleta = true,
    form_preenchido_em = now(),
    form_token = null
  where id = v_id;
end $$;
revoke execute on function formulario_submeter(uuid, jsonb) from public;
grant execute on function formulario_submeter(uuid, jsonb) to anon, authenticated;

-- Guarda de atualização: acrescenta a prioridade às decisões reservadas ao fisioterapeuta
create or replace function tg_pedido_guarda() returns trigger language plpgsql set search_path = fisio, public as $$
begin
  if not e_clinico() then
    if new.estado <> old.estado or new.resposta is distinct from old.resposta
       or new.episodio_id is distinct from old.episodio_id or new.atleta_id <> old.atleta_id then
      raise exception 'Só o fisioterapeuta pode responder a pedidos';
    end if;
    if new.prioridade is distinct from old.prioridade then
      raise exception 'A prioridade clínica é definida apenas pelo fisioterapeuta';
    end if;
  end if;
  return new;
end $$;

-- Guarda de criação: pedidos criados por quem não é fisioterapeuta entram sempre com prioridade normal
create or replace function tg_pedido_prioridade_novo() returns trigger language plpgsql set search_path = fisio, public as $$
begin
  if not e_clinico() then new.prioridade := 'normal'; end if;
  return new;
end $$;
drop trigger if exists pedidos_prioridade_novo on pedidos;
create trigger pedidos_prioridade_novo before insert on pedidos for each row execute function tg_pedido_prioridade_novo();
