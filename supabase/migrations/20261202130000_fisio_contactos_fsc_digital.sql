-- FSC Fisio — Contactos do atleta e do encarregado de educação + ligação à FSC Digital
-- Os dados que chegam da FSC Digital só preenchem campos vazios; diferenças ficam em divergencias_fsc
-- para o fisioterapeuta decidir.
set search_path = fisio, public;

alter table atletas add column if not exists telefone        text;
alter table atletas add column if not exists email           text;
alter table atletas add column if not exists ee_nome         text;
alter table atletas add column if not exists ee_parentesco   text;
alter table atletas add column if not exists ee_telefone     text;
alter table atletas add column if not exists ee_email        text;
alter table atletas add column if not exists divergencias_fsc jsonb;      -- {campo: {fisio, fsc_digital}}
alter table atletas add column if not exists sincronizado_fsc_em timestamptz;
create index if not exists atletas_nome_nasc_idx on atletas (lower(nome), data_nascimento);
