-- FSC Fisio — Escalões do futebol do clube: Petizes, Traquinas, Benjamins, Infantis, Iniciados,
-- Juvenis, Juniores e Seniores (masculinos) + Seniores femininos.
-- Garante uma equipa «A» por escalão (as que já existem ficam como estão).
set search_path = fisio, public;
insert into equipas (modalidade, escalao, nome)
select 'futebol', e, 'A'
  from unnest(array['Petizes','Traquinas','Benjamins','Infantis','Iniciados','Juvenis','Juniores','Seniores Masc.','Seniores Fem.']) e
on conflict (modalidade, escalao, nome) do nothing;
