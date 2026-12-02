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

## 1. FSC Digital → FSC Fisio: `POST /atletas`

Enviar quando um jogador é criado, alterado, entra/sai de um plantel ou muda um responsável.
Também pode ser enviado em lote (até 500 por pedido), por exemplo uma vez por noite.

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
{ "criados": 3, "ligados": 120, "atualizados": 55, "duvidosos": 2, "erros": 0,
  "resultados": [ { "jogadorId": "abc123", "resultado": "ligado", "divergencias": ["ee_telefone"] } ] }
```

---

## 2. FSC Fisio → FSC Digital: `GET /estado`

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

## 3. Segurança e RGPD
- Mesmo responsável pelo tratamento (Fayal Sport Club) e finalidade compatível (acompanhamento desportivo).
- A FSC Digital só recebe o estado genérico; nenhum dado clínico sai da FSC Fisio.
- A chave pode ser revogada a qualquer momento pelo clube.
