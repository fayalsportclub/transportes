-- FSC Fisio: a secretaria (ex.: Selma) envia as encomendas aprovadas aos fornecedores
set search_path = fisio, public;
alter table perfis add column if not exists gere_encomendas boolean not null default false;
alter table encomendas
  add column if not exists fornecedor_email text,
  add column if not exists encomendada_em timestamptz,
  add column if not exists encomendada_por uuid references perfis(id);

create or replace function pode_encomendas() returns boolean
language sql stable security definer set search_path = fisio, public as $$
  select e_clinico() or coalesce((select gere_encomendas from perfis where id = auth.uid() and ativo), false)
$$;

create policy encomendas_secretaria on encomendas for select to authenticated using (pode_encomendas());
create policy itens_secretaria on encomenda_itens for select to authenticated using (pode_encomendas());
create policy materiais_secretaria on materiais for select to authenticated using (pode_encomendas());

create or replace function marcar_encomendada(p_encomenda uuid, p_email text)
returns void language plpgsql security definer set search_path = fisio, public as $$
begin
  if not (meu_papel() = 'admin' or coalesce((select gere_encomendas from perfis where id = auth.uid() and ativo), false)) then
    raise exception 'Só a gestão ou a secretaria podem fazer encomendas';
  end if;
  update encomendas set estado = 'encomendada', encomendada_em = now(), encomendada_por = auth.uid(),
         fornecedor_email = coalesce(nullif(p_email,''), fornecedor_email)
   where id = p_encomenda and estado = 'aprovada';
  if not found then raise exception 'A encomenda não está aprovada'; end if;
end $$;

revoke execute on function pode_encomendas(), marcar_encomendada(uuid,text) from anon, public;
grant execute on function pode_encomendas(), marcar_encomendada(uuid,text) to authenticated;
