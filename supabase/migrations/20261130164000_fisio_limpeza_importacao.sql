-- FSC Fisio: remover duplicados criados pela importação da lista de espera (30/11/2026).
-- Só toca em registos importados: atletas sem id da FSC Digital criados a 30/11, processos
-- "por atualizar" sem sessões, pedidos pendentes marcados como importados. Mantém o mais antigo.
create temp table _dup_at as
select id, keep from (
  select id, first_value(id) over (partition by lower(btrim(nome)) order by criado_em, id) as keep
    from fisio.atletas
   where fsc_digital_id is null and criado_em::date = date '2026-11-30'
) x where id <> keep;

alter table fisio.pedidos disable trigger pedidos_guarda;
update fisio.pedidos   p set atleta_id = d.keep from _dup_at d where p.atleta_id = d.id;
alter table fisio.pedidos enable trigger pedidos_guarda;
update fisio.episodios e set atleta_id = d.keep from _dup_at d where e.atleta_id = d.id;
update fisio.marcacoes m set atleta_id = d.keep from _dup_at d where m.atleta_id = d.id;
delete from fisio.fichas_clinicas f using _dup_at d where f.atleta_id = d.id;
delete from fisio.atletas a using _dup_at d where a.id = d.id;

delete from fisio.episodios e using (
  select id, first_value(id) over (partition by atleta_id order by criado_em, id) as keep
    from fisio.episodios
   where estado = 'ativo' and diagnostico = 'Em tratamento — região e diagnóstico por atualizar'
) x
where e.id = x.id and x.id <> x.keep
  and not exists (select 1 from fisio.sessoes s where s.episodio_id = e.id)
  and not exists (select 1 from fisio.pedidos p where p.episodio_id = e.id);

delete from fisio.pedidos p using (
  select id, first_value(id) over (partition by atleta_id, lower(btrim(localizacao)) order by criado_em, id) as keep
    from fisio.pedidos
   where estado = 'pendente' and observacoes like 'Importado da lista de espera%'
) x
where p.id = x.id and x.id <> x.keep;
drop table if exists _dup_at;
