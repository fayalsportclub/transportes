-- FSC Fisio — Marcações sem fisioterapeuta definido (lista de horários colada do WhatsApp).
-- (mantém a regra do responsável pelas agendas — pode_aprovar_agendas())
-- fisio_id passa a opcional; qualquer clínico pode editar/registar presença numa marcação sem fisioterapeuta.
set search_path = fisio, public;
alter table marcacoes alter column fisio_id drop not null;

drop policy if exists marcacoes_criar  on marcacoes;
drop policy if exists marcacoes_editar on marcacoes;
drop policy if exists marcacoes_apagar on marcacoes;
create policy marcacoes_criar on marcacoes for insert to authenticated
  with check (e_clinico() and (fisio_id is null or fisio_id = auth.uid() or meu_papel() = 'admin' or pode_aprovar_agendas()));
create policy marcacoes_editar on marcacoes for update to authenticated
  using      (fisio_id = auth.uid() or meu_papel() = 'admin' or pode_aprovar_agendas() or (fisio_id is null and e_clinico()))
  with check (fisio_id = auth.uid() or meu_papel() = 'admin' or pode_aprovar_agendas() or (fisio_id is null and e_clinico()));
create policy marcacoes_apagar on marcacoes for delete to authenticated
  using (fisio_id = auth.uid() or meu_papel() = 'admin' or pode_aprovar_agendas() or (fisio_id is null and e_clinico()));
