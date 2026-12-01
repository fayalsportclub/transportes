-- FSC Fisio: link de uso único (48 h) para o atleta/encarregado completar o pedido
set search_path = fisio, public;
alter table pedidos
  add column if not exists form_token uuid unique,
  add column if not exists form_expira timestamptz,
  add column if not exists form_enviado_em timestamptz,
  add column if not exists form_preenchido_em timestamptz,
  add column if not exists preenchido_por_atleta boolean not null default false;

create or replace function gerar_link_pedido(p_pedido uuid) returns uuid
language plpgsql security definer set search_path = fisio, public as $$
declare v_tok uuid := gen_random_uuid(); v_mod modalidade; v_esc text;
begin
  select a.modalidade, a.escalao into v_mod, v_esc from pedidos p join atletas a on a.id = p.atleta_id
   where p.id = p_pedido and p.estado = 'pendente';
  if not found then raise exception 'Só é possível enviar o formulário de pedidos pendentes'; end if;
  if not (e_clinico() or diretor_ve(v_mod, v_esc)) then raise exception 'Sem permissão'; end if;
  update pedidos set form_token = v_tok, form_expira = now() + interval '48 hours', form_enviado_em = now(), form_preenchido_em = null
   where id = p_pedido;
  return v_tok;
end $$;

create or replace function formulario_publico(p_token uuid) returns jsonb
language sql stable security definer set search_path = fisio, public as $$
  select jsonb_build_object('atleta', split_part(a.nome, ' ', 1), 'localizacao', p.localizacao, 'expira', p.form_expira)
    from pedidos p join atletas a on a.id = p.atleta_id
   where p.form_token = p_token and p.form_preenchido_em is null and p.form_expira > now() and p.estado = 'pendente'
$$;

create or replace function formulario_submeter(p_token uuid, d jsonb) returns void
language plpgsql security definer set search_path = fisio, public as $$
declare v_id uuid; v_dor smallint; v_urg boolean;
begin
  select id into v_id from pedidos
   where form_token = p_token and form_preenchido_em is null and form_expira > now() and estado = 'pendente' for update;
  if v_id is null then raise exception 'Este link já não está disponível'; end if;
  v_dor := nullif(d->>'dor','')::smallint;
  if v_dor is not null and (v_dor < 0 or v_dor > 10) then raise exception 'Dor inválida'; end if;
  v_urg := coalesce(v_dor >= 8, false) or d->>'evolucao' = 'piorar' or d->>'capacidade' = 'nao_treina';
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
    prioridade       = case when v_urg then 'urgente' else prioridade end,
    preenchido_por_atleta = true,
    form_preenchido_em = now(),
    form_token = null
  where id = v_id;
end $$;

revoke execute on function gerar_link_pedido(uuid), formulario_publico(uuid), formulario_submeter(uuid, jsonb) from public;
grant execute on function gerar_link_pedido(uuid) to authenticated;
grant usage on schema fisio to anon;
grant execute on function formulario_publico(uuid), formulario_submeter(uuid, jsonb) to anon, authenticated;
