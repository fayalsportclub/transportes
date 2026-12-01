-- FSC Fisio: criar atleta a partir de um pedido (clínicos e diretores, estes só nos seus escalões)
set search_path = fisio, public;
create or replace function criar_atleta(p_nome text, p_modalidade text, p_escalao text, p_contacto text)
returns uuid language plpgsql security definer set search_path = fisio, public as $$
declare v_id uuid; v_mod modalidade := nullif(p_modalidade,'')::modalidade;
begin
  if coalesce(btrim(p_nome),'') = '' then raise exception 'Indique o nome do atleta'; end if;
  if not (e_clinico() or (v_mod is not null and diretor_ve(v_mod, coalesce(nullif(p_escalao,''),'Por confirmar')))) then
    raise exception 'Sem permissão para criar atletas nesta modalidade/escalão';
  end if;
  insert into atletas (nome, modalidade, escalao, contacto_ee)
  values (btrim(regexp_replace(p_nome, '\s+', ' ', 'g')), v_mod, coalesce(nullif(btrim(p_escalao),''),'Por confirmar'), nullif(btrim(p_contacto),''))
  returning id into v_id;
  return v_id;
end $$;
revoke execute on function criar_atleta(text,text,text,text) from anon, public;
grant execute on function criar_atleta(text,text,text,text) to authenticated;
