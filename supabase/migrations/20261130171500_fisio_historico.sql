-- FSC Fisio: desfecho "já não precisa" nos pedidos e motivo da alta nos processos
set search_path = fisio, public;
alter table pedidos drop constraint if exists pedidos_estado_check;
alter table pedidos add constraint pedidos_estado_check check (estado in ('pendente','aceite','recusado','sem_necessidade'));
alter table episodios add column if not exists alta_motivo text
  check (alta_motivo in ('recuperado','sem_necessidade','encaminhado_externo','abandonou'));

create or replace function fechar_pedido(p_pedido uuid, p_motivo text)
returns void language plpgsql security definer set search_path = fisio, public as $$
begin
  if not e_clinico() then raise exception 'Sem permissão'; end if;
  update pedidos set estado = 'sem_necessidade', resposta = p_motivo, respondido_por = auth.uid(), respondido_em = now()
   where id = p_pedido and estado = 'pendente';
  if not found then raise exception 'Pedido inexistente ou já respondido'; end if;
end $$;

-- alta com motivo: só fica "apto" se recuperou ou deixou de precisar
create or replace function dar_alta(p_episodio uuid, p_data date, p_criterios text[], p_notas text, p_motivo text)
returns void language plpgsql security definer set search_path = fisio, public as $$
begin
  if not e_clinico() then raise exception 'Sem permissão'; end if;
  update episodios set estado = 'alta', fase = 'alta',
         disponibilidade = case when coalesce(p_motivo,'recuperado') in ('recuperado','sem_necessidade') then 'apto'::disponibilidade else disponibilidade end,
         alta_em = coalesce(p_data, current_date), alta_por = auth.uid(), alta_criterios = coalesce(p_criterios,'{}'),
         alta_notas = p_notas, alta_motivo = coalesce(p_motivo,'recuperado')
   where id = p_episodio and estado = 'ativo';
  if not found then raise exception 'Processo inexistente ou já com alta'; end if;
end $$;

revoke execute on function fechar_pedido(uuid,text), dar_alta(uuid,date,text[],text,text) from anon, public;
grant execute on function fechar_pedido(uuid,text), dar_alta(uuid,date,text[],text,text) to authenticated;
