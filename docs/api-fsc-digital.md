# Integração FSC Digital ↔ FSC Fisio — especificação para a equipa da FSC Digital

A FSC Fisio é a **única fonte clínica** do clube. A FSC Digital envia os dados do plantel e de contacto,
e recebe da FSC Fisio apenas o **estado genérico** de cada atleta (sem diagnóstico, zona do corpo, notas
clínicas ou dados de seguro).

- **Base:** `https://<projeto>.supabase.co/functions/v1/fsc-api`
- **Autenticação:** cabeçalho `x-api-key: <chave>` (a chave é entregue pelo clube; nunca deve ir para o browser —
  as chamadas são feitas pelo servidor da FSC Digital).
- **Formato:** JSON UTF-8. Datas `AAAA-MM-DD`.
- **Identificador comum:** o `jogadorId` da FSC Digital (o mesmo de `/api/jogadores/{id}`).

---

## 1. FSC Digital → FSC Fisio: `POST /atletas` (validação)

**Não importa plantéis.** Serve só para **validar e ligar** os atletas que já existem na FSC Fisio ao `jogadorId`
da FSC Digital. Os jogadores que não existem na FSC Fisio são ignorados (contam em `naoExistem`).
Enviar a lista dos jogadores ativos (pode ser o plantel todo: só os que existem na FSC Fisio são ligados),
uma vez para fazer a ligação inicial e depois quando um jogador é alterado. Os atletas novos na FSC Fisio são
criados apenas quando há um pedido de fisioterapia (`POST /pedidos` com os dados em `atleta`).

```json
[
  {
    "jogadorId": "abc123",
    "nome": "Nome Apelido",
    "dataNascimento": "2010-05-14",
    "sexo": "MASCULINO",
    "equipaId": "futebol-juvenis-masculinos-2026-2027",
    "ativo": true,
    "telefone": "912345678",
    "email": "atleta@exemplo.pt",
    "responsavel": { "nome": "Nome do EE", "parentesco": "Mãe", "telefone": "934567890", "email": "ee@exemplo.pt" },
    "peDominante": "DIREITO",
    "alturaCm": 172,
    "pesoKg": 61.5
  }
]
```

| Campo | Obrig. | Notas |
|---|---|---|
| `jogadorId`, `nome` | sim | |
| `dataNascimento` | recomendado | necessário para ligar com segurança a atletas que já existem na FSC Fisio |
| `sexo` | não | `MASCULINO` / `FEMININO` |
| `equipaId` | recomendado | a FSC Fisio deduz a modalidade e o escalão (futebol). Equipas de GR não mudam o escalão. Em alternativa podem enviar `modalidade` e `escalao` |
| `ativo` | não | `false` quando sai definitivamente do clube |
| `telefone`, `email` | não | do próprio atleta |
| `responsavel` | não | o responsável com `encarregadoEducacao: true` (ou o `principal`). Também é aceite a lista `responsaveis` tal como está na ficha |
| `peDominante`, `alturaCm`, `pesoKg` | não | `DIREITO` / `ESQUERDO` / `AMBOS` |

**Não enviar:** documento de identificação, NIF, morada, escola, documentos, avaliações ou dados de saúde
(minimização de dados — a fisioterapia não precisa deles).

**Regras do lado da FSC Fisio**
- Liga pelo `jogadorId`; na primeira vez, por nome + data de nascimento. Casos ambíguos voltam como `duvidoso`
  e são resolvidos no gabinete.
- Os contactos **só preenchem campos vazios**. Se forem diferentes do que está na FSC Fisio, ficam registados
  como divergência para o fisioterapeuta decidir.

**Resposta**
```json
{ "ligados": 30, "atualizados": 4, "naoExistem": 150, "duvidosos": 1, "erros": 0,
  "resultados": [ { "jogadorId": "abc123", "resultado": "ligado", "divergencias": ["ee_telefone"] } ] }
```

---

## 2. Botão «Pedir fisioterapia» na FSC Digital: `POST /pedidos`

Colocar um botão «Pedir fisioterapia» na ficha do jogador e no plantel. Ao carregar, **o servidor** da FSC Digital
chama este endpoint e abre (ou envia por WhatsApp/email ao atleta ou encarregado) o `url` devolvido.

```json
{
  "jogadorId": "abc123",
  "pedidoPor": { "nome": "Nome do treinador", "funcao": "Treinador Principal — Juvenis" },
  "descricao": "Queixa no joelho direito após o treino",
  "necessidadeCompetitiva": false,
  "proximoCompromisso": "Jogo sábado 15h",
  "atleta": { "...": "opcional — mesmos campos de POST /atletas; se vier, o atleta é sincronizado antes" }
}
```

| Campo | Obrig. | Notas |
|---|---|---|
| `jogadorId` | sim | o atleta tem de estar sincronizado, ou enviar os dados em `atleta` |
| `pedidoPor.nome`, `pedidoPor.funcao` | sim | fica registado no pedido |
| `descricao` | não | uma linha; o detalhe é dado pelo atleta no formulário |
| `necessidadeCompetitiva`, `proximoCompromisso` | não | só informativos — **não** definem prioridade (é dada na triagem) |

**Resposta `201`** (pedido novo):
```json
{ "pedidoId": "…", "reutilizado": false, "url": "https://…/fisio/formulario.html?t=…", "expira": "2026-12-04T13:00:00Z" }
```
- O link é **de uso único e válido 48 h**. O formulário pede a descrição da queixa e, **opcionalmente**, os contactos que faltam
  na ficha (telemóvel/email do atleta e, se for menor, do encarregado de educação). Nenhum contacto é obrigatório:
  o pedido segue normalmente sem eles. Nunca mostra contactos já guardados.
- **`409` — não cria pedido** quando o atleta já está no gabinete. A FSC Digital deve mostrar a mensagem `erro`:
  - `estado: "EM_TRATAMENTO"` — «O atleta já está em tratamento no gabinete de fisioterapia.»
  - `estado: "AGUARDA_AVALIACAO"` — «O atleta já aguarda avaliação…»
  - `estado: "AGENDADO"` — «O atleta já tem avaliação marcada (dd/mm hh:mm).»
  Nos dois últimos casos fica registada uma **insistência** no pedido existente (`insistenciaRegistada: true`,
  `insistencias` = total), visível ao fisioterapeuta. Se o formulário desse pedido ainda não tiver sido preenchido,
  a resposta traz também um `url` novo (48 h) para o completar.
- **`404`** — atleta ainda não sincronizado.

---

## 3. FSC Fisio → FSC Digital: `GET /estado`

Consultar periodicamente (por exemplo de 15 em 15 minutos) ou ao abrir o plantel / a folha de presenças.
Parâmetros opcionais: `jogadorId` (um só atleta) e `desde` (data a partir da qual incluir altas; por defeito 30 dias).

```json
{
  "geradoEm": "2026-12-02T13:00:00Z",
  "atletas": [
    {
      "jogadorId": "abc123",
      "estado": "EM_TRATAMENTO",
      "disponibilidade": "INDISPONIVEL",
      "presencaSugerida": "LESIONADO",
      "restricoes": "",
      "resumoPublico": "Em tratamento no gabinete de fisioterapia.",
      "dataRegressoPrevista": "2026-12-20",
      "dataRegressoReal": null,
      "atualizadoEm": "2026-12-02T10:15:00Z"
    }
  ]
}
```

Os valores coincidem com os enums que a FSC Digital já usa:

| Campo | Valores |
|---|---|
| `estado` | `EM_AVALIACAO`, `EM_TRATAMENTO`, `CONDICIONADO`, `REINTEGRACAO`, `RECUPERADO` |
| `disponibilidade` | `APTO`, `CONDICIONADO`, `INDISPONIVEL`, ou `null` (aguarda avaliação — manter o que a FSC Digital tem) |
| `presencaSugerida` | `LESIONADO`, `LIMITADO` ou `null` — valor por defeito na folha de presenças do treino |

Atletas que não aparecem na lista não têm nada ativo na fisioterapia → `APTO`.

**Pedidos à FSC Digital**
1. Mostrar este estado no plantel, na ficha do jogador e na folha de presenças (pré-preencher «Lesionado»/«Limitado»).
2. O módulo «Fisioterapia» da FSC Digital passa a **só leitura**, alimentado por esta API. Retirar ou esconder os
   campos `diagnostico`, `planoTratamento`, `observacoesClinicas`, `zonaCorporal`, `tipoLesao` e `mecanismo`:
   os dados clínicos ficam só na FSC Fisio.
3. Não usar a «saída provisória do plantel» para lesões — o atleta lesionado continua no plantel.
4. Guardar a chave da API só no servidor e registar as chamadas que falham.

---

## 4. Segurança e RGPD
- Mesmo responsável pelo tratamento (Fayal Sport Club) e finalidade compatível (acompanhamento desportivo).
- A FSC Digital só recebe o estado genérico; nenhum dado clínico sai da FSC Fisio.
- A chave pode ser revogada a qualquer momento pelo clube.
