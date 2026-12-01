-- FSC Fisio — Fase 3: seguro desportivo (estados da secção 15), tipo de episódio (nova lesão/recidiva),
-- próximo passo visível no estado (sem dados clínicos) e movimentos de material automáticos.
set search_path = fisio, public;

-- ---------- Seguro desportivo: novos estados (conversão sem perda de informação) ----------
alter table episodios drop constraint if exists episodios_seguro_estado_check;
update episodios set seguro_estado = case seguro_estado
  when 'a_participar' then 'ativacao_solicitada'
  when 'participado'  then 'ativado'
  when 'aceite'       then 'autorizado'
  else seguro_estado end;
alter table episodios add constraint episodios_seguro_estado_check check (seguro_estado in
  ('nao_ativado','ativacao_solicitada','ativado','em_analise','autorizado','recusado','encerrado'));

-- ---------- Tipo de episódio (consenso COI 2020: lesão nova vs recidiva vs exacerbação) ----------
alter table episodios add column if not exists tipo_episodio text not null default 'nova'
  check (tipo_episodio in ('nova','recidiva','exacerbacao'));
update episodios set tipo_episodio = 'recidiva' where recidiva and tipo_episodio = 'nova';

-- ---------- Estado dos atletas: acrescenta o próximo passo (administrativo, sem diagnóstico) ----------
drop function if exists estado_atletas();
create function estado_atletas()
returns table (atleta_id uuid, fsc_digital_id text, nome text, modalidade modalidade, escalao text,
               disponibilidade disponibilidade, previsao_regresso date, em_tratamento_desde date,
               episodio_id uuid, fase text, seguro_estado text, seguro_data date, seguro_seguradora text, seguro_processo text,
               restricoes text, proximo_passo text, proxima_data date)
language sql stable security definer set search_path = fisio, public as $$
  select a.id, a.fsc_digital_id, a.nome, a.modalidade, a.escalao,
         e.disponibilidade, e.previsao_regresso, e.aberto_em,
         e.id, e.fase, e.seguro_estado, e.seguro_data, e.seguro_seguradora, e.seguro_processo,
         e.restricoes, e.proximo_passo, e.proxima_data
    from atletas a
    join lateral (
      select * from episodios x where x.atleta_id = a.id and x.estado = 'ativo'
      order by case x.disponibilidade when 'indisponivel' then 0 when 'por_avaliar' then 1 when 'condicionado' then 2 else 3 end, x.aberto_em
      limit 1) e on true
   where meu_papel() is not null
     and (e_clinico() or diretor_ve(a.modalidade, a.escalao, a.equipa_id))
$$;
revoke execute on function estado_atletas() from public, anon;
grant execute on function estado_atletas() to authenticated, service_role;

-- ---------- Movimentos de material: registados automaticamente a cada alteração de stock ----------
create table if not exists movimentos_material (
  id           uuid primary key default gen_random_uuid(),
  material_id  uuid not null references materiais(id) on delete cascade,
  quantidade   numeric(10,2) not null,            -- positivo = entrada, negativo = saída
  stock_final  numeric(10,2) not null,
  origem       text not null default 'ajuste',    -- ajuste | encomenda | inventario
  encomenda_id uuid references encomendas(id) on delete set null,
  custo_unit   numeric(10,2),
  autor        uuid references perfis(id) default auth.uid(),
  criado_em    timestamptz not null default now()
);
create index if not exists movimentos_material_idx on movimentos_material(material_id, criado_em desc);

create or replace function tg_material_movimento() returns trigger
language plpgsql security definer set search_path = fisio, public as $$
declare v_enc uuid := nullif(current_setting('fisio.mov_encomenda', true), '')::uuid; v_custo numeric;
begin
  if tg_op = 'INSERT' then
    if coalesce(new.stock,0) <> 0 then
      insert into movimentos_material (material_id, quantidade, stock_final, origem, custo_unit)
      values (new.id, new.stock, new.stock, 'inventario', new.preco_ref);
    end if;
  elsif new.stock is distinct from old.stock then
    if v_enc is not null then
      select i.preco_unit into v_custo from encomenda_itens i where i.encomenda_id = v_enc and i.material_id = new.id limit 1;
    end if;
    insert into movimentos_material (material_id, quantidade, stock_final, origem, encomenda_id, custo_unit)
    values (new.id, new.stock - old.stock, new.stock, case when v_enc is null then 'ajuste' else 'encomenda' end, v_enc,
            coalesce(v_custo, new.preco_ref));
  end if;
  return new;
end $$;
drop trigger if exists materiais_movimento on materiais;
create trigger materiais_movimento after insert or update of stock on materiais
  for each row execute function tg_material_movimento();

create or replace function receber_encomenda(p_encomenda uuid, p_data date)
returns void language plpgsql security definer set search_path = fisio, public as $$
begin
  if not e_clinico() then raise exception 'Sem permissão'; end if;
  update encomendas set estado = 'recebida', recebida_em = coalesce(p_data, current_date)
   where id = p_encomenda and estado in ('aprovada','encomendada');
  if not found then raise exception 'Encomenda não está aprovada'; end if;
  perform set_config('fisio.mov_encomenda', p_encomenda::text, true);
  update materiais m set stock = m.stock + i.quantidade
    from encomenda_itens i where i.encomenda_id = p_encomenda and i.material_id = m.id;
  perform set_config('fisio.mov_encomenda', '', true);
end $$;

alter table movimentos_material enable row level security;
create policy movimentos_ler on movimentos_material for select to authenticated using (e_clinico() or pode_encomendas());
grant select on movimentos_material to authenticated;
grant all on movimentos_material to service_role;
revoke all on movimentos_material from anon;
