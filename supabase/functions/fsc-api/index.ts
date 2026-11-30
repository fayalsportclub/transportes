// FSC Fisio — API de integração com a FSC Digital (Supabase Edge Function)
//
// Autenticação: cabeçalho  x-api-key: <FSC_API_KEY>
// (definir com: supabase secrets set FSC_API_KEY=<chave-longa-aleatória>)
//
// GET  /fsc-api/disponibilidade[?modalidade=futebol][&fsc_digital_id=123]
//      -> atletas em tratamento e a sua disponibilidade. SEM dados clínicos.
// POST /fsc-api/atletas
//      body: [{ fsc_digital_id, nome, data_nascimento, genero, modalidade, escalao, equipa, ativo }]
//      -> cria/atualiza atletas pela chave fsc_digital_id (sincronização de plantéis)

import { createClient } from "npm:@supabase/supabase-js@2";

const db = createClient(
  Deno.env.get("SUPABASE_URL")!,
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
  { auth: { persistSession: false }, db: { schema: "fisio" } },
);
const API_KEY = Deno.env.get("FSC_API_KEY") ?? "";
const MODALIDADES = ["futebol", "basquetebol", "voleibol"];

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json; charset=utf-8" },
  });

function seguro(a: string, b: string) {
  if (!a || a.length !== b.length) return false;
  let r = 0;
  for (let i = 0; i < a.length; i++) r |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return r === 0;
}

Deno.serve(async (req) => {
  if (!API_KEY || !seguro(req.headers.get("x-api-key") ?? "", API_KEY)) {
    return json({ erro: "Não autorizado" }, 401);
  }
  const url = new URL(req.url);
  const rota = url.pathname.replace(/^.*\/fsc-api/, "") || "/";

  if (req.method === "GET" && rota === "/disponibilidade") {
    let q = db.from("episodios")
      .select("disponibilidade, previsao_regresso, aberto_em, atletas!inner(fsc_digital_id, nome, modalidade, escalao)")
      .eq("estado", "ativo");
    const mod = url.searchParams.get("modalidade");
    if (mod) {
      if (!MODALIDADES.includes(mod)) return json({ erro: "modalidade inválida" }, 400);
      q = q.eq("atletas.modalidade", mod);
    }
    const id = url.searchParams.get("fsc_digital_id");
    if (id) q = q.eq("atletas.fsc_digital_id", id);
    const { data, error } = await q;
    if (error) return json({ erro: error.message }, 500);
    return json(data.map((e: any) => ({
      fsc_digital_id: e.atletas.fsc_digital_id,
      nome: e.atletas.nome,
      modalidade: e.atletas.modalidade,
      escalao: e.atletas.escalao,
      disponibilidade: e.disponibilidade, // indisponivel | condicionado | apto
      previsao_regresso: e.previsao_regresso,
      em_tratamento_desde: e.aberto_em,
    })));
  }

  if (req.method === "POST" && rota === "/atletas") {
    let corpo: any;
    try { corpo = await req.json(); } catch { return json({ erro: "JSON inválido" }, 400); }
    const lista = Array.isArray(corpo) ? corpo : [corpo];
    const erros: string[] = [];
    const linhas = lista.map((a: any, i: number) => {
      if (!a?.fsc_digital_id || !a?.nome || !MODALIDADES.includes(a?.modalidade) || !a?.escalao) {
        erros.push(`linha ${i + 1}: faltam fsc_digital_id, nome, modalidade ou escalao`);
      }
      return {
        fsc_digital_id: String(a.fsc_digital_id), nome: a.nome,
        data_nascimento: a.data_nascimento ?? null, genero: a.genero ?? null,
        modalidade: a.modalidade, escalao: a.escalao, equipa: a.equipa ?? null,
        ativo: a.ativo ?? true,
      };
    });
    if (erros.length) return json({ erro: "Dados incompletos", detalhes: erros }, 400);
    const { error, count } = await db.from("atletas")
      .upsert(linhas, { onConflict: "fsc_digital_id", count: "exact" });
    if (error) return json({ erro: error.message }, 500);
    return json({ sincronizados: count ?? linhas.length });
  }

  return json({ erro: "Rota não encontrada" }, 404);
});
