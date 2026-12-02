-- FSC Fisio — Pedido de fisioterapia feito a partir da FSC Digital (API) + contactos em falta no formulário
-- O formulário (link de 48 h) passa a pedir só os contactos que faltam na ficha; nunca mostra os que já existem.
set search_path = fisio, public;

alter table pedidos add column if not exists origem text not null default 'fisio' check (origem in ('fisio','fsc_digital'));
alter table pedidos add column if not exists pedido_externo_por text;   -- quem pediu na FSC Digital (nome e função)

create or replace function formulario_publico(p_token uuid) returns jsonb
language sql stable security definer set search_path = fisio, public as $$
  select jsonb_build_object(
      'atleta', split_part(a.nome, ' ', 1), 'localizacao', p.localizacao, 'expira', p.form_expira,
      'por_descrever', p.origem = 'fsc_digital' and p.form_preenchido_em is null,
      -- só diz QUAIS campos faltam, nunca o seu conteúdo
      'menor', case when a.data_nascimento is null then null else a.data_nascimento > (current_date - interval '18 years') end,
      'faltam', (select coalesce(jsonb_agg(k), '[]'::jsonb) from (values
          ('telefone', a.telefone), ('email', a.email), ('ee_nome', a.ee_nome), ('ee_parentesco', a.ee_parentesco),
          ('ee_telefone', coalesce(a.ee_telefone, case when a.telefone is null then a.contacto_ee end)), ('ee_email', a.ee_email)) v(k, val)
        where nullif(trim(val), '') is null))
    from pedidos p join atletas a on a.id = p.atleta_id
   where p.form_token = p_token and p.form_preenchido_em is null and p.form_expira > now() and p.estado = 'pendente'
$$;

create or replace function formulario_submeter(p_token uuid, d jsonb) returns void
language plpgsql security definer set search_path = fisio, public as $$
declare v_id uuid; v_dor smallint; v_at uuid; c jsonb := coalesce(d->'contactos','{}'::jsonb);
begin
  select id, atleta_id into v_id, v_at from pedidos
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
  -- Contactos: só preenchem campos que ainda estão vazios na ficha do atleta
  update atletas set
    telefone      = coalesce(nullif(telefone,''),      nullif(left(c->>'telefone', 30),'')),
    email         = coalesce(nullif(email,''),         nullif(left(c->>'email', 120),'')),
    ee_nome       = coalesce(nullif(ee_nome,''),       nullif(left(c->>'ee_nome', 120),'')),
    ee_parentesco = coalesce(nullif(ee_parentesco,''), nullif(left(c->>'ee_parentesco', 40),'')),
    ee_telefone   = coalesce(nullif(ee_telefone,''),   nullif(left(c->>'ee_telefone', 30),'')),
    ee_email      = coalesce(nullif(ee_email,''),      nullif(left(c->>'ee_email', 120),''))
  where id = v_at and c <> '{}'::jsonb;
end $$;
revoke execute on function formulario_submeter(uuid, jsonb) from public;
grant execute on function formulario_publico(uuid), formulario_submeter(uuid, jsonb) to anon, authenticated;
