-- FSC Fisio — Fase 2: registo rápido após atendimento.
-- O próximo passo (episodios.proximo_passo/proxima_data) alimenta automaticamente as listas e a agenda.
-- Restrições/orientações para os treinadores ficam visíveis aos diretores (sem diagnóstico).
set search_path = fisio, public;

alter table sessoes add column if not exists tipo_atendimento text
  check (tipo_atendimento in ('avaliacao','tratamento','reavaliacao'));
alter table sessoes add column if not exists evolucao text check (evolucao in ('melhor','igual','pior'));
alter table episodios add column if not exists restricoes text;

drop function if exists estado_atletas();
create function estado_atletas()
returns table (atleta_id uuid, fsc_digital_id text, nome text, modalidade modalidade, escalao text,
               disponibilidade disponibilidade, previsao_regresso date, em_tratamento_desde date,
               episodio_id uuid, fase text, seguro_estado text, seguro_data date, seguro_seguradora text, seguro_processo text,
               restricoes text)
language sql stable security definer set search_path = fisio, public as $$
  select a.id, a.fsc_digital_id, a.nome, a.modalidade, a.escalao,
         e.disponibilidade, e.previsao_regresso, e.aberto_em,
         e.id, e.fase, e.seguro_estado, e.seguro_data, e.seguro_seguradora, e.seguro_processo,
         e.restricoes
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
