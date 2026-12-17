-- FSC Fisio · Disponibilidade: data e autor da última decisão (pedido dos fisioterapeutas, 17/12/2026)
-- O diretor passa a ver, além do estado e das restrições de treino, desde quando vale e quem decidiu.
-- Sem dados clínicos: só o nome do profissional e a data.

set search_path = fisio, public;

drop function if exists estado_atletas();
create function estado_atletas()
returns table (atleta_id uuid, fsc_digital_id text, nome text, modalidade modalidade, escalao text,
               disponibilidade disponibilidade, previsao_regresso date, em_tratamento_desde date,
               episodio_id uuid, fase text, seguro_estado text, seguro_data date, seguro_seguradora text, seguro_processo text,
               restricoes text, proximo_passo text, proxima_data date,
               disp_desde timestamptz, disp_por text)
language sql stable security definer set search_path = fisio, public as $$
  select a.id, a.fsc_digital_id, a.nome, a.modalidade, a.escalao,
         e.disponibilidade, e.previsao_regresso, e.aberto_em,
         e.id, e.fase, e.seguro_estado, e.seguro_data, e.seguro_seguradora, e.seguro_processo,
         e.restricoes, e.proximo_passo, e.proxima_data,
         d.em, p.nome
    from atletas a
    join lateral (
      select * from episodios x where x.atleta_id = a.id and x.estado = 'ativo'
      order by case x.disponibilidade when 'indisponivel' then 0 when 'por_avaliar' then 1 when 'condicionado' then 2 else 3 end, x.aberto_em
      limit 1) e on true
    left join lateral (
      select l.em, l.por from disponibilidade_log l where l.episodio_id = e.id
      order by l.em desc, l.id desc limit 1) d on true
    left join perfis p on p.id = d.por
   where meu_papel() is not null
     and (e_clinico() or diretor_ve(a.modalidade, a.escalao, a.equipa_id))
$$;
revoke execute on function estado_atletas() from public, anon;
grant execute on function estado_atletas() to authenticated, service_role;
