-- FSC Fisio — Escalões do basquetebol e do voleibol segundo as equipas dos contratos-programa 2026/27
-- (ATCEF, Portaria 148/2015) + seniores femininos e masculinos.
--   Basquetebol: Sub-10 Misto, Sub-12 Fem., Sub-14 Fem./Masc., Sub-16 Fem./Masc., Sub-18 Fem./Masc., Seniores Fem./Masc.
--   Voleibol:    Sub-10, Sub-14 Fem., Sub-18 Fem./Masc., Seniores Fem./Masc.
-- Cria a equipa «A» de cada escalão. As equipas antigas (Sub-14, Sub-15, Sub-16, Sub-17, Sub-18, Sub-19
-- sem género) só são desativadas se não tiverem atletas nem diretores — nada com dados é alterado.
set search_path = fisio, public;

insert into equipas (modalidade, escalao, nome)
select 'basquetebol', e, 'A'
  from unnest(array['Sub-10 Misto','Sub-12 Fem.','Sub-14 Fem.','Sub-14 Masc.','Sub-16 Fem.','Sub-16 Masc.','Sub-18 Fem.','Sub-18 Masc.','Seniores Fem.','Seniores Masc.']) e
on conflict (modalidade, escalao, nome) do nothing;

insert into equipas (modalidade, escalao, nome)
select 'voleibol', e, 'A'
  from unnest(array['Sub-10','Sub-14 Fem.','Sub-18 Fem.','Sub-18 Masc.','Seniores Fem.','Seniores Masc.']) e
on conflict (modalidade, escalao, nome) do nothing;

update equipas q set ativo = false
 where q.ativo
   and ((q.modalidade = 'basquetebol' and q.escalao in ('Sub-14','Sub-16','Sub-18'))
     or (q.modalidade = 'voleibol'    and q.escalao in ('Sub-15','Sub-17','Sub-19')))
   and not exists (select 1 from atletas a where a.equipa_id = q.id)
   and not exists (select 1 from diretor_equipas d where d.equipa_id = q.id);
