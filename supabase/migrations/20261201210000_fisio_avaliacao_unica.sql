-- FSC Fisio — Triagem: «Avaliação presencial focalizada» e «complexa» passam a uma única opção «Avaliação presencial».
-- Os pedidos já triados com qualquer das duas são convertidos; a duração prevista registada mantém-se.
set search_path = fisio, public;
alter table pedidos drop constraint if exists pedidos_triagem_check;
update pedidos set triagem = 'aval_presencial' where triagem in ('aval_focalizada','aval_complexa');
alter table pedidos add constraint pedidos_triagem_check
  check (triagem in ('info','aval_presencial','continuidade','reavaliacao','monitorizacao','exercicio','referenciacao'));
