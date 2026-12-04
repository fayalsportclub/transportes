// FSC Fisio — API de integração com a FSC Digital (Supabase Edge Function)
// Especificação completa: docs/api-fsc-digital.md
//
// Autenticação: cabeçalho  x-api-key: <FSC_API_KEY>
//
// POST /fsc-api/atletas        FSC Digital → FSC Fisio: validação — liga os atletas que JÁ existem na FSC Fisio (não importa os outros)
// POST /fsc-api/pedidos        FSC Digital → FSC Fisio: pedido de fisioterapia; devolve o link do formulário (48 h)
// GET  /fsc-api/estado         FSC Fisio → FSC Digital: estado genérico (sem dados clínicos) no formato da FSC Digital
// GET  /fsc-api/disponibilidade  (antigo; mantido por compatibilidade)

import { createClient } from "npm:@supabase/supabase-js@2";

const db = createClient(
  Deno.env.get("SUPABASE_URL")!,
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
  { auth: { persistSession: false }, db: { schema: "fisio" } },
);
const API_KEY = Deno.env.get("FSC_API_KEY") ?? "";
const FORM_URL = Deno.env.get("FISIO_FORM_URL") ?? "https://fayalsportclub.github.io/transportes/fisio/formulario.html";
const MODALIDADES = ["futebol", "basquetebol", "voleibol"];

const json = (body: any, status = 200) =>
  new Response(JSON.stringify(body && typeof body === "object" && !Array.isArray(body) && body.erro && !body.mensagem ? { mensagem: body.erro, ...body } : body), { status, headers: { "content-type": "application/json; charset=utf-8" } });

function seguro(a: string, b: string) {
  if (!a || a.length !== b.length) return false;
  let r = 0;
  for (let i = 0; i < a.length; i++) r |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return r === 0;
}
const norm = (s: string) => (s || "").normalize("NFD").replace(/[̀-ͯ]/g, "").toLowerCase().replace(/\s+/g, " ").trim();
const tel = (s: string) => (s || "").replace(/[^\d+]/g, "");
const vazio = (v: unknown) => v === null || v === undefined || String(v).trim() === "";

// Equipa da FSC Digital (ex.: "futebol-juvenis-masculinos-2026-2027") → modalidade + escalão da FSC Fisio
const ESC_FUT: [RegExp, string][] = [
  [/petizes/, "Petizes"], [/traquinas/, "Traquinas"], [/benjamins/, "Benjamins"], [/infantis/, "Infantis"],
  [/iniciados/, "Iniciados"], [/juvenis/, "Juvenis"], [/juniores/, "Juniores"],
  [/seniores-femininos/, "Seniores Fem."], [/seniores/, "Seniores Masc."],
];
function escalaoDe(equipaId?: string): { modalidade?: string; escalao?: string } {
  const e = (equipaId || "").toLowerCase();
  const modalidade = MODALIDADES.find((m) => e.startsWith(m));
  if (!modalidade || /-gr-/.test(e)) return { modalidade };          // equipas de GR juntam vários escalões
  if (modalidade === "futebol") { const f = ESC_FUT.find(([r]) => r.test(e)); return { modalidade, escalao: f?.[1] }; }
  return { modalidade };                                             // basquetebol/voleibol: escalão confirmado na FSC Fisio
}
const PE: Record<string, string> = { DIREITO: "direito", ESQUERDO: "esquerdo", AMBOS: "ambos", direito: "direito", esquerdo: "esquerdo", ambos: "ambos" };

async function sincronizar(a: any, criar = false) {
  const id = String(a.jogadorId ?? a.fsc_digital_id ?? "");
  const nome = String(a.nome ?? "").trim().replace(/\s+/g, " ");
  const nasc = a.dataNascimento ?? a.data_nascimento ?? null;
  if (!id || !nome) return { jogadorId: id || null, resultado: "erro", erro: "faltam jogadorId ou nome" };

  // 1) pelo código da FSC Digital; 2) primeira ligação: nome + data de nascimento (só atletas ainda sem código)
  let { data: at } = await db.from("atletas").select("*").eq("fsc_digital_id", id).maybeSingle();
  let ligado = false;
  if (!at && nasc) {
    const { data: cand } = await db.from("atletas").select("*").is("fsc_digital_id", null).eq("data_nascimento", nasc);
    const iguais = (cand || []).filter((x: any) => norm(x.nome) === norm(nome));
    if (iguais.length === 1) { at = iguais[0]; ligado = true; }
    else if (iguais.length > 1) return { jogadorId: id, resultado: "duvidoso", erro: "mais de um atleta com o mesmo nome e data de nascimento" };
  }
  if (!at && !nasc) {
    const { data: cand } = await db.from("atletas").select("id,nome").is("fsc_digital_id", null);
    if ((cand || []).some((x: any) => norm(x.nome) === norm(nome)))
      return { jogadorId: id, resultado: "duvidoso", erro: "há um atleta com o mesmo nome mas falta a data de nascimento para confirmar" };
  }

  const ee = a.responsavel ?? (Array.isArray(a.responsaveis)
    ? (a.responsaveis.find((r: any) => r.encarregadoEducacao) ?? a.responsaveis.find((r: any) => r.principal) ?? a.responsaveis[0])
    : null);
  const { modalidade, escalao } = { ...escalaoDe(a.equipaId), ...(a.modalidade ? { modalidade: a.modalidade } : {}), ...(a.escalao ? { escalao: a.escalao } : {}) };
  const sexo = a.sexo === "MASCULINO" || a.genero === "M" ? "M" : a.sexo === "FEMININO" || a.genero === "F" ? "F" : null;
  const vindos: Record<string, unknown> = {
    data_nascimento: nasc, genero: sexo,
    telefone: a.telefone ?? null, email: a.email ?? null,
    ee_nome: ee?.nome ?? null, ee_parentesco: ee?.parentesco ?? null, ee_telefone: ee?.telefone ?? null, ee_email: ee?.email ?? null,
  };

  if (!at && !criar) return { jogadorId: id, resultado: "nao_existe" };   // validação: não importa atletas novos
  if (!at) {
    const novo = { fsc_digital_id: id, nome, ...vindos, modalidade: modalidade ?? null, escalao: escalao ?? "Por confirmar",
      ativo: a.ativo ?? true, sincronizado_fsc_em: new Date().toISOString() };
    const { data, error } = await db.from("atletas").insert(novo).select("id").single();
    if (error) return { jogadorId: id, resultado: "erro", erro: error.message };
    await fichaFisica(data.id, a);
    return { jogadorId: id, resultado: "criado" };
  }

  // Só preenche o que está vazio; o que for diferente fica registado para o fisioterapeuta decidir
  const upd: Record<string, unknown> = { fsc_digital_id: id, sincronizado_fsc_em: new Date().toISOString() };
  const div: Record<string, unknown> = {};
  for (const [k, v] of Object.entries(vindos)) {
    if (vazio(v)) continue;
    if (vazio(at[k])) upd[k] = v;
    else {
      const igual = k.includes("telefone") ? tel(String(at[k])) === tel(String(v)) : norm(String(at[k])) === norm(String(v));
      if (!igual) div[k] = { fisio: at[k], fsc_digital: v };
    }
  }
  // Plantel: modalidade/escalão vêm da FSC Digital (exceto quando não se consegue deduzir)
  if (modalidade && vazio(at.modalidade)) upd.modalidade = modalidade;
  if (escalao && escalao !== at.escalao) upd.escalao = escalao;
  if (typeof a.ativo === "boolean") upd.ativo = a.ativo;
  upd.divergencias_fsc = Object.keys(div).length ? div : null;
  const { error } = await db.from("atletas").update(upd).eq("id", at.id);
  if (error) return { jogadorId: id, resultado: "erro", erro: error.message };
  await fichaFisica(at.id, a);
  return { jogadorId: id, resultado: ligado ? "ligado" : "atualizado", divergencias: Object.keys(div) };
}

// Pé dominante, altura e peso: só preenchem a ficha se ainda estiverem vazios
async function fichaFisica(atletaId: string, a: any) {
  const v = { membro_dominante: PE[a.peDominante ?? ""] ?? null, altura_cm: a.alturaCm ?? null, peso_kg: a.pesoKg ?? null };
  if (Object.values(v).every(vazio)) return;
  const { data: f } = await db.from("fichas_clinicas").select("membro_dominante,altura_cm,peso_kg").eq("atleta_id", atletaId).maybeSingle();
  const upd: Record<string, unknown> = {};
  for (const [k, x] of Object.entries(v)) if (!vazio(x) && vazio((f as any)?.[k])) upd[k] = x;
  if (!Object.keys(upd).length) return;
  if (f) await db.from("fichas_clinicas").update(upd).eq("atleta_id", atletaId);
  else await db.from("fichas_clinicas").insert({ atleta_id: atletaId, ...upd });
}

// Estado genérico para a FSC Digital — nunca envia diagnóstico, zona, notas ou dados de seguro
const DISP: Record<string, string> = { apto: "APTO", condicionado: "CONDICIONADO", indisponivel: "INDISPONIVEL", por_avaliar: "INDISPONIVEL" };
function estadoEp(e: any) {
  if (e.estado === "alta") return "RECUPERADO";
  if (e.fase === "avaliacao") return "EM_AVALIACAO";
  if (e.disponibilidade === "apto") return "REINTEGRACAO";
  if (e.disponibilidade === "condicionado") return "CONDICIONADO";
  return "EM_TRATAMENTO";
}
const RESUMO: Record<string, string> = {
  EM_AVALIACAO: "Em avaliação no gabinete de fisioterapia.", EM_TRATAMENTO: "Em tratamento no gabinete de fisioterapia.",
  CONDICIONADO: "Em tratamento; pode treinar com restrições.", REINTEGRACAO: "Em reintegração progressiva no treino.",
  RECUPERADO: "Alta da fisioterapia.",
};

Deno.serve(async (req) => {
  if (!API_KEY || !seguro(req.headers.get("x-api-key") ?? "", API_KEY)) return json({ erro: "Não autorizado" }, 401);
  const url = new URL(req.url);
  const rota = url.pathname.replace(/^.*\/fsc-api/, "") || "/";

  if (req.method === "POST" && rota === "/atletas") {
    let corpo: any;
    try { corpo = await req.json(); } catch { return json({ erro: "JSON inválido" }, 400); }
    const lista = Array.isArray(corpo) ? corpo : (Array.isArray(corpo?.jogadores) ? corpo.jogadores : [corpo]);
    if (lista.length > 500) return json({ erro: "Máximo 500 atletas por pedido" }, 400);
    const resultados = [];
    for (const a of lista) resultados.push(await sincronizar(a));
    const conta = (r: string) => resultados.filter((x: any) => x.resultado === r).length;
    return json({ ligados: conta("ligado"), atualizados: conta("atualizado"), naoExistem: conta("nao_existe"),
      duvidosos: conta("duvidoso"), erros: conta("erro"),
      resultados: resultados.filter((x: any) => x.resultado !== "nao_existe") });
  }

  if (req.method === "POST" && rota === "/pedidos") {
    let b: any;
    try { b = await req.json(); } catch { return json({ erro: "JSON inválido" }, 400); }
    const id = String(b?.jogadorId ?? b?.atleta?.jogadorId ?? "");
    const quem = [b?.pedidoPor?.nome, b?.pedidoPor?.funcao].filter(Boolean).join(" — ");
    if (!id) return json({ erro: "Falta jogadorId" }, 400);
    if (!quem) return json({ erro: "Falta pedidoPor (nome e função de quem pede)" }, 400);
    // Se vierem os dados do atleta, sincroniza primeiro (cria ou liga)
    if (b.atleta) {
      const r: any = await sincronizar({ ...b.atleta, jogadorId: id }, true);
      if (r.resultado === "duvidoso" || r.resultado === "erro") return json({ erro: "Não foi possível identificar o atleta", detalhe: r.erro }, 409);
    }
    const { data: at } = await db.from("atletas").select("id, nome, ativo").eq("fsc_digital_id", id).maybeSingle();
    if (!at) return json({ erro: "Atleta ainda não sincronizado: enviar os dados em 'atleta' ou chamar antes POST /atletas" }, 404);

    const expira = new Date(Date.now() + 48 * 3600e3).toISOString();
    const token = crypto.randomUUID();
    const agora = new Date().toISOString();

    // Já em tratamento no gabinete → não cria pedido
    const { data: ep } = await db.from("episodios").select("id").eq("atleta_id", at.id).eq("estado", "ativo").limit(1);
    if (ep?.length) return json({ criado: false, mensagem: "O atleta já está em tratamento no gabinete de fisioterapia.", erro: "O atleta já está em tratamento no gabinete de fisioterapia.", estado: "EM_TRATAMENTO" }, 409);

    // Já tem pedido em espera ou agendado → não cria; regista uma insistência no pedido existente
    const { data: pend } = await db.from("pedidos")
      .select("id, form_preenchido_em, form_expira, marcacao_id, insistencias, marcacoes:marcacao_id(inicio)")
      .eq("atleta_id", at.id).eq("estado", "pendente").order("criado_em").limit(1);
    const p0: any = pend?.[0];
    if (p0) {
      const upd: Record<string, unknown> = { insistencias: (p0.insistencias ?? 0) + 1, ultima_insistencia_em: agora, ultima_insistencia_por: quem.slice(0, 160) };
      let url: string | null = null;
      if (!p0.form_preenchido_em) {                     // formulário ainda por preencher: renova o link
        Object.assign(upd, { form_token: token, form_expira: expira, form_enviado_em: agora }); url = `${FORM_URL}?t=${token}`;
      }
      const { error } = await db.from("pedidos").update(upd).eq("id", p0.id);
      if (error) return json({ erro: error.message }, 500);
      const ini = p0.marcacoes?.inicio ? new Date(p0.marcacoes.inicio) : null;
      const quando = ini ? ini.toLocaleString("pt-PT", { timeZone: "Atlantic/Azores", day: "2-digit", month: "2-digit", hour: "2-digit", minute: "2-digit" }) : "";
      const msg = ini ? `O atleta já tem avaliação marcada (${quando}).` : "O atleta já aguarda avaliação no gabinete de fisioterapia.";
      return json({ criado: false, mensagem: msg,
        erro: ini ? `O atleta já tem avaliação marcada (${quando}).` : "O atleta já aguarda avaliação no gabinete de fisioterapia.",
        estado: ini ? "AGENDADO" : "AGUARDA_AVALIACAO", pedidoId: p0.id, insistenciaRegistada: true,
        insistencias: upd.insistencias, ...(url ? { url, expira } : {}),
      }, 409);
    }

    const { data, error } = await db.from("pedidos").insert({
      atleta_id: at.id, origem: "fsc_digital", pedido_externo_por: quem.slice(0, 160),
      localizacao: String(b.descricao ?? "").trim().slice(0, 200) || "Por descrever (pedido da FSC Digital)",
      pedido_celere: !!b.necessidadeCompetitiva, proximo_compromisso: b.proximoCompromisso ? String(b.proximoCompromisso).slice(0, 200) : null,
      observacoes: `Pedido feito na FSC Digital por ${quem}.`,
      form_token: token, form_expira: expira, form_enviado_em: agora,
    }).select("id").single();
    if (error) return json({ erro: error.message }, 500);
    const pedidoId = data.id, reutilizado = false;
    return json({ criado: true, mensagem: "Pedido enviado ao gabinete de fisioterapia.", pedidoId, reutilizado, url: `${FORM_URL}?t=${token}`, expira }, 201);
  }

  if (req.method === "GET" && rota === "/estado") {
    const desde = url.searchParams.get("desde");                      // ISO; por defeito últimos 30 dias de altas
    const limiteAlta = desde ?? new Date(Date.now() - 30 * 864e5).toISOString().slice(0, 10);
    const sel = "id, atleta_id, estado, fase, disponibilidade, previsao_regresso, restricoes, alta_em, atualizado_em, atletas!inner(fsc_digital_id)";
    const [{ data: ativos, error: e1 }, { data: altas, error: e2 }, { data: peds, error: e3 }] = await Promise.all([
      db.from("episodios").select(sel).eq("estado", "ativo").not("atletas.fsc_digital_id", "is", null),
      db.from("episodios").select(sel).eq("estado", "alta").gte("alta_em", limiteAlta).not("atletas.fsc_digital_id", "is", null),
      db.from("pedidos").select("atleta_id, criado_em, marcacao_id, atletas!inner(fsc_digital_id)").eq("estado", "pendente").not("atletas.fsc_digital_id", "is", null),
    ]);
    if (e1 || e2 || e3) return json({ erro: (e1 || e2 || e3)!.message }, 500);
    const porJogador = new Map<string, any>();
    for (const e of altas || []) porJogador.set(e.atletas.fsc_digital_id, {
      jogadorId: e.atletas.fsc_digital_id, estado: "RECUPERADO", disponibilidade: "APTO", presencaSugerida: null,
      restricoes: "", resumoPublico: RESUMO.RECUPERADO, dataRegressoPrevista: null, dataRegressoReal: e.alta_em, atualizadoEm: e.atualizado_em ?? null });
    for (const p of peds || []) porJogador.set(p.atletas.fsc_digital_id, {
      jogadorId: p.atletas.fsc_digital_id, estado: "EM_AVALIACAO", disponibilidade: null, presencaSugerida: null,
      restricoes: "", resumoPublico: p.marcacao_id ? "Avaliação marcada no gabinete de fisioterapia." : "Aguarda avaliação no gabinete de fisioterapia.",
      dataRegressoPrevista: null, dataRegressoReal: null, atualizadoEm: p.criado_em });
    for (const e of ativos || []) {
      const est = estadoEp(e), disp = DISP[e.disponibilidade] ?? "INDISPONIVEL";
      porJogador.set(e.atletas.fsc_digital_id, {
        jogadorId: e.atletas.fsc_digital_id, estado: est, disponibilidade: disp,
        presencaSugerida: disp === "INDISPONIVEL" ? "LESIONADO" : disp === "CONDICIONADO" ? "LIMITADO" : null,
        restricoes: e.restricoes ?? "", resumoPublico: RESUMO[est],
        dataRegressoPrevista: e.previsao_regresso, dataRegressoReal: null, atualizadoEm: e.atualizado_em ?? null });
    }
    const so = url.searchParams.get("jogadorId");
    const lista = [...porJogador.values()].filter((x) => !so || x.jogadorId === so);
    return json({ geradoEm: new Date().toISOString(), atletas: lista });
  }

  if (req.method === "GET" && rota === "/disponibilidade") {
    const { data, error } = await db.from("episodios")
      .select("disponibilidade, previsao_regresso, aberto_em, atletas!inner(fsc_digital_id, nome, modalidade, escalao)").eq("estado", "ativo");
    if (error) return json({ erro: error.message }, 500);
    return json(data.map((e: any) => ({ fsc_digital_id: e.atletas.fsc_digital_id, nome: e.atletas.nome, modalidade: e.atletas.modalidade,
      escalao: e.atletas.escalao, disponibilidade: e.disponibilidade, previsao_regresso: e.previsao_regresso, em_tratamento_desde: e.aberto_em })));
  }

  return json({ erro: "Rota não encontrada" }, 404);
});
