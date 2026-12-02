-- FSC Fisio — Insistências: quando a FSC Digital volta a pedir fisioterapia para um atleta que já aguarda
-- avaliação (ou já está agendado), não se cria outro pedido; regista-se uma insistência no pedido existente.
set search_path = fisio, public;
alter table pedidos add column if not exists insistencias smallint not null default 0;
alter table pedidos add column if not exists ultima_insistencia_em timestamptz;
alter table pedidos add column if not exists ultima_insistencia_por text;
