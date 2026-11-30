-- FSC Fisio: guardar o nome de utilizador (para mostrar na lista de utilizadores)
alter table fisio.perfis add column if not exists username text;
