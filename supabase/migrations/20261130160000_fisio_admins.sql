-- FSC Fisio: todas as contas administradoras dos transportes têm perfil de gestão na fisioterapia
insert into fisio.perfis (id, nome, papel)
select p.id, coalesce(nullif(p.nome,''), 'Administração FSC'), 'admin'
  from public.profiles p
 where p.role = 'admin'
on conflict (id) do update set ativo = true where fisio.perfis.papel = 'admin';
