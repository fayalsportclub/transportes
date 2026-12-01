-- FSC Fisio — Fase 1: formulário de pedido curto (secção 6).
-- Novos campos estruturados; os pedidos antigos mantêm a «localização» em texto.
set search_path = fisio, public;

alter table pedidos add column if not exists regiao text;
alter table pedidos add column if not exists lado text check (lado in ('esquerdo','direito','bilateral','central','na'));
alter table pedidos add column if not exists mecanismo text check (mecanismo in ('contacto','sem_contacto','progressivo','recorrencia','desconhecido'));
alter table pedidos add column if not exists equimose boolean;
alter table pedidos add column if not exists apoio_dificuldade boolean;

alter table pedidos drop constraint if exists pedidos_capacidade_check;
alter table pedidos add constraint pedidos_capacidade_check
  check (capacidade in ('normal','limitado','nao_treina','diarias','desconhecido'));
alter table pedidos drop constraint if exists pedidos_evolucao_check;
alter table pedidos add constraint pedidos_evolucao_check
  check (evolucao in ('melhorar','igual','piorar','desconhecida'));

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
    regiao           = coalesce(nullif(left(d->>'regiao', 60),''), regiao),
    lado             = coalesce(nullif(d->>'lado',''), lado),
    localizacao      = coalesce(nullif(left(d->>'localizacao', 200),''), localizacao),
    data_inicio      = coalesce(nullif(d->>'data_inicio','')::date, data_inicio),
    contexto         = coalesce(nullif(d->>'contexto','') , contexto),
    mecanismo        = coalesce(nullif(d->>'mecanismo','') , mecanismo),
    como_surgiu      = coalesce(nullif(left(d->>'como_surgiu', 1000),''), como_surgiu),
    dor              = coalesce(v_dor, dor),
    edema            = coalesce((nullif(d->>'edema',''))::boolean, edema),
    equimose         = coalesce((nullif(d->>'equimose',''))::boolean, equimose),
    apoio_dificuldade= coalesce((nullif(d->>'apoio_dificuldade',''))::boolean, apoio_dificuldade),
    limitacao        = coalesce(nullif(left(d->>'limitacao', 500),''), limitacao),
    capacidade       = coalesce(nullif(d->>'capacidade',''), capacidade),
    evolucao         = coalesce(nullif(d->>'evolucao',''), evolucao),
    avaliado_antes   = coalesce((nullif(d->>'avaliado_antes',''))::boolean, avaliado_antes),
    tratamento_previo= coalesce(nullif(left(d->>'tratamento_previo', 500),''), tratamento_previo),
    observacoes      = concat_ws(E'\n', nullif(observacoes,''), nullif('Atleta/encarregado: ' || left(d->>'observacoes', 1000), 'Atleta/encarregado: ')),
    preenchido_por_atleta = true,
    form_preenchido_em = now(),
    form_token = null
  where id = v_id;
end $$;
revoke execute on function formulario_submeter(uuid, jsonb) from public;
grant execute on function formulario_submeter(uuid, jsonb) to anon, authenticated;
