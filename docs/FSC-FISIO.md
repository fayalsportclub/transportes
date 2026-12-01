# FSC Fisio — documentação técnica

Plataforma de gestão do departamento de fisioterapia do Fayal Sport Club.
Endereço: https://fayalsportclub.github.io/transportes/fisio/

> Este repositório é público. Não contém dados de atletas, chaves privadas nem palavras-passe.
> Os guias de utilização (fisioterapeutas, diretores, gestão) estão dentro da aplicação, em **Ajuda**.

## 1. Arquitetura

| Componente | Onde | Notas |
|---|---|---|
| Interface | GitHub Pages (`site/fisio/index.html`, `formulario.html`) | Página estática, sem dados embebidos. Sem service worker: nada é guardado no dispositivo para uso offline. |
| Base de dados | Supabase (Postgres), esquema `fisio`, região **eu-west-1 (Irlanda)** | Separado do esquema dos transportes. |
| Autenticação | Supabase Auth | Conta individual por pessoa; login por nome de utilizador. Registo público desligado. |
| Ficheiros | Supabase Storage, bucket **privado** `fisio-anexos` | PDF/imagem até 5 MB; abertura por link assinado de 2 minutos. |
| Funções de servidor | `supabase/functions/fisio-admin` (gestão de contas), `fsc-api` (integração FSC Digital) | `fsc-api` exige o segredo `FSC_API_KEY`. |
| Automação | `.github/workflows/` | `deploy.yml` (publicação), `backup.yml` (cópias), `auditoria.yml` (testes de segurança), `keepalive.yml` (evita pausa). |

## 2. Perfis e permissões (aplicadas na base de dados — RLS)

| Perfil | Vê | Não vê |
|---|---|---|
| Fisioterapeuta | Todos os atletas, pedidos, processos, sessões, notas, anexos clínicos | — |
| Responsável pelas agendas (`aprova_agendas`) | Igual + aprova/publica agendas, gere marcações de todos | — |
| Gestão (`admin`) | Tudo; gere utilizadores, equipas e regras | — |
| Diretor de equipa | Atletas das **suas equipas**: pedidos, estado do processo, disponibilidade, restrições, marcações aprovadas, seguro e documentos do seguro | Diagnósticos, notas, sessões, notas de triagem, exames/relatórios |
| Diretora geral (`acesso_global`) | Igual ao diretor, para todas as equipas | Idem |

Regras garantidas no servidor (não dependem do ecrã): prioridade clínica e triagem só por fisioterapeutas; confirmações só pela função própria; marcações vistas pelos diretores através de `agenda_diretor()` (sem notas); notas de triagem em tabela própria só clínica; ficheiros do bucket só acessíveis a quem pode ver o registo do anexo.

## 3. Cópias de segurança e restauro

**Quando:** todos os domingos (`backup.yml`) e **antes de cada publicação que altere a base de dados** (`deploy.yml` — a publicação pára se a cópia falhar).
**O quê:** dados e estrutura (`public`, `auth`, `fisio`) + documentos anexados.
**Como:** ficheiro encriptado AES-256 com a chave `BACKUP_KEY` (segredo do GitHub; cópia guardada pelo responsável nas suas palavras-passe). Cada cópia é desencriptada e conferida logo a seguir. Retenção: 90 dias.

### Restaurar
1. GitHub → Actions → «Cópia de segurança» (ou «Publicar») → execução pretendida → descarregar o artefacto `copia-transportes-AAAA-MM-DD` (ou `pre-migracao-…`).
2. Desencriptar e extrair:
   ```bash
   openssl enc -d -aes-256-cbc -pbkdf2 -iter 200000 -in copia-transportes-AAAA-MM-DD.tgz.enc -out copia.tgz -pass pass:'<BACKUP_KEY>'
   tar -xzf copia.tgz        # dados.sql, estrutura.sql, anexos/
   ```
3. Restaurar num projeto Supabase **de teste primeiro** (nunca diretamente em produção):
   ```bash
   psql "<ligação à base de dados>" -f estrutura.sql
   psql "<ligação à base de dados>" -f dados.sql
   ```
4. Documentos: carregar a pasta `anexos/` para o bucket `fisio-anexos` mantendo os caminhos (`<atleta>/<id>-<nome>`).
5. Verificar contagens e acessos com a auditoria (`auditoria.yml` → Run workflow) antes de apontar a aplicação.

## 4. Manutenção

- **Alterações à base de dados:** só por migração em `supabase/migrations/` com data posterior à última. A publicação faz cópia, aplica e falha de forma visível se algo correr mal.
- **Testar antes de publicar:** Postgres local com dados fictícios e a página em modo demonstração (`site/fisio/index.html` sem `config.js`).
- **Segredos do GitHub necessários:** `SUPABASE_ACCESS_TOKEN`, `SUPABASE_DB_PASSWORD`, `SUPABASE_PROJECT_REF`, `BACKUP_KEY` (e `FSC_API_KEY` nas funções do Supabase quando a integração FSC Digital for ativada).
- **Verificações automáticas:** auditoria às segundas; cópia aos domingos; ping de 3 em 3 dias. Uma falha aparece como execução vermelha em Actions.
- **Plano gratuito do Supabase:** sem cópias automáticas próprias e com pausa após 7 dias sem atividade (mitigado pelo ping). O plano Pro (25 USD/mês) acrescenta cópias diárias e elimina a pausa.

## 5. Relatório de testes (01/12/2026, dados fictícios)

| Teste (secção 23) | Resultado | Como |
|---|---|---|
| Referenciação direta por diretor; entrada automática na triagem | OK | BD local + navegador |
| Isolamento entre equipas (A vs B, outra modalidade) | OK | BD local |
| Diretor com várias equipas; diretora geral | OK | BD local + navegador |
| Proteção das notas clínicas e notas de triagem | OK | BD local (diretor lê 0) |
| Prioridade sem automatismos (formulário público, diretor) | OK | BD local |
| Ordem da lista (continuidade, reavaliação, prioridade, entrada) | OK | Navegador |
| Restrição voleibol/Inês; durações variáveis; sem sobreposições | OK | Navegador (gerador) |
| Aprovação de agendas só pelo responsável; notificações aos diretores | OK | BD local + navegador |
| Exportação WhatsApp sem dados clínicos | OK | Navegador |
| Atualização automática após atendimento (próximo passo) | OK | Navegador |
| Confirmação periódica; resolução comunicada ≠ alta | OK | BD local + navegador |
| Anexos: permissões por tipo, limite 5 MB | OK | BD local + navegador |
| Acesso indevido pela API sem sessão (tabelas, funções, ficheiros, registo) | OK | Produção (`auditoria.yml`) |
| Cópias: criação e desencriptação | OK | Produção (`backup.yml`) |
| Restauro completo numa base nova | **Não testado** | Falta um projeto de teste no Supabase do clube |
| iPhone/Android reais | **Parcial** | Testado em ecrã de 390 px (emulação); falta teste em aparelhos reais |
| Pedido em menos de 2 minutos; triagem em poucos cliques | **Por medir** | Requer utilizadores reais |

## 6. Limitações conhecidas

- Acesso de gestão total por decisão do clube (contraria a secção 4.3 do caderno de requisitos); o dono do projeto Supabase tem sempre acesso técnico a tudo.
- Recuperação de palavra-passe só pelo administrador (os emails das contas são internos; o envio de email do Supabase gratuito não serve utilizadores reais).
- Notificações só dentro da plataforma (sem push nem email).
- Taxa de incidência por exposição não calculada (faltam horas de treino/jogo).
- Integração FSC Digital por concluir (identificador `fsc_digital_id` e chave `FSC_API_KEY`).
- Pedidos manuscritos colados em conversas com IA envolvem um terceiro: devem ser substituídos por pedidos diretos dos diretores.

## 7. Custos

0 € no funcionamento atual (Supabase gratuito, GitHub Pages e Actions em repositório público). Opcional recomendado: Supabase Pro (25 USD/mês) pelas cópias diárias geridas e ausência de pausa.
