// FSC Fisio — administração de contas (criar, mudar palavra-passe, suspender/reativar).
// Só responde a quem tem sessão iniciada e perfil "admin" ativo no esquema fisio.
import { createClient } from "npm:@supabase/supabase-js@2";

const DOM = "transportes.fayalsportclub.pt"; // domínio interno dos logins do clube (não recebe emails)
const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const resp = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });
const PAPEIS = ["admin", "fisio", "diretor"];
const MODS = ["futebol", "basquetebol", "voleibol"];

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  try {
    const adm = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
      auth: { persistSession: false },
    });
    const fisio = adm.schema("fisio");
    const jwt = (req.headers.get("Authorization") || "").replace(/^Bearer\s+/i, "");
    const { data: u } = await adm.auth.getUser(jwt);
    if (!u?.user) return resp({ erro: "Sessão inválida" }, 401);
    const { data: eu } = await fisio.from("perfis").select("papel,ativo").eq("id", u.user.id).maybeSingle();
    if (!eu || eu.papel !== "admin" || !eu.ativo) return resp({ erro: "Sem permissão" }, 403);

    const b = await req.json();
    const perfil = () => ({
      nome: String(b.nome || "").trim(),
      papel: PAPEIS.includes(b.papel) ? b.papel : "diretor",
      modalidade: b.papel === "diretor" && MODS.includes(b.modalidade) ? b.modalidade : null,
      escaloes: b.papel === "diretor" && Array.isArray(b.escaloes) ? b.escaloes.map(String) : [],
      gere_encomendas: b.gere_encomendas === true,
      acesso_global: b.papel === "diretor" && b.acesso_global === true,
      aprova_agendas: b.papel !== "diretor" && b.aprova_agendas === true,
      modalidades_excluidas: b.papel === "fisio" && Array.isArray(b.modalidades_excluidas) ? b.modalidades_excluidas.filter((m: string) => MODS.includes(m)) : [],
    });
    // Equipas do diretor (substitui a lista completa)
    const gravarEquipas = async (id: string) => {
      if (!Array.isArray(b.equipas)) return null;
      const eqs = b.papel === "diretor" && b.acesso_global !== true ? b.equipas.map(String) : [];
      const { error: d } = await fisio.from("diretor_equipas").delete().eq("perfil_id", id);
      if (d) return d.message;
      if (eqs.length) {
        const { error: i } = await fisio.from("diretor_equipas").insert(eqs.map((e: string) => ({ perfil_id: id, equipa_id: e })));
        if (i) return i.message;
      }
      return null;
    };

    if (b.acao === "criar") {
      const user = String(b.username || "").trim().toLowerCase();
      if (!/^[a-z0-9._-]{3,40}$/.test(user)) return resp({ erro: "Utilizador inválido (só letras, números, ponto e hífen)" }, 400);
      if (!b.password || String(b.password).length < 8) return resp({ erro: "Palavra-passe com menos de 8 caracteres" }, 400);
      const p = perfil();
      if (!p.nome) return resp({ erro: "Falta o nome" }, 400);
      const { data: c, error } = await adm.auth.admin.createUser({
        email: `${user}@${DOM}`, password: String(b.password), email_confirm: true,
      });
      if (error) {
        return resp({ erro: /already|registered|exists/i.test(error.message) ? "Esse utilizador já existe" : error.message }, 400);
      }
      const { error: e2 } = await fisio.from("perfis").insert({ id: c.user.id, ...p, username: user, mudar_password: p.papel !== "admin" });
      if (e2) { await adm.auth.admin.deleteUser(c.user.id); return resp({ erro: e2.message }, 400); }
      const e3 = await gravarEquipas(c.user.id);
      if (e3) return resp({ erro: "Conta criada, mas as equipas não ficaram gravadas: " + e3 }, 400);
      return resp({ id: c.user.id });
    }

    if (b.acao === "perfil") {
      const p = perfil();
      if (b.id === u.user.id && p.papel !== "admin") return resp({ erro: "Não pode retirar a si próprio o perfil de administrador" }, 400);
      const { error } = await fisio.from("perfis").update(p).eq("id", b.id);
      if (error) return resp({ erro: error.message }, 400);
      const e3 = await gravarEquipas(b.id);
      return e3 ? resp({ erro: e3 }, 400) : resp({ ok: true });
    }

    if (b.acao === "password") {
      if (!b.password || String(b.password).length < 8) return resp({ erro: "Palavra-passe com menos de 8 caracteres" }, 400);
      const { data: alvo } = await fisio.from("perfis").select("id").eq("id", b.id).maybeSingle();
      if (!alvo) return resp({ erro: "Utilizador não pertence à fisioterapia" }, 404);
      const { error } = await adm.auth.admin.updateUserById(b.id, { password: String(b.password) });
      if (error) return resp({ erro: error.message }, 400);
      if (b.id !== u.user.id) await fisio.from("perfis").update({ mudar_password: true }).eq("id", b.id).neq("papel", "admin");
      return resp({ ok: true });
    }

    if (b.acao === "estado") {
      if (b.id === u.user.id) return resp({ erro: "Não pode suspender a própria conta" }, 400);
      // Só retira/repõe o acesso à fisioterapia (não mexe noutras aplicações do clube)
      const { error } = await fisio.from("perfis").update({ ativo: b.ativo === true }).eq("id", b.id);
      return error ? resp({ erro: error.message }, 400) : resp({ ok: true });
    }

    if (b.acao === "listar") {
      const { data: ps } = await fisio.from("perfis").select("id,username");
      const out: Record<string, string> = {};
      for (const p of ps || []) {
        if (p.username) { out[p.id] = p.username; continue; }
        const { data } = await adm.auth.admin.getUserById(p.id);
        const em = data?.user?.email || "";
        out[p.id] = em.endsWith("@" + DOM) ? em.slice(0, -(DOM.length + 1)) : em;
      }
      return resp(out);
    }

    if (b.acao === "apagar") {
      if (b.id === u.user.id) return resp({ erro: "Não pode apagar a própria conta" }, 400);
      const { error: e1 } = await fisio.from("perfis").delete().eq("id", b.id);
      if (e1) return resp({ erro: "Este utilizador já tem registos na plataforma (pedidos, sessões…). Use «Suspender» em vez de apagar." }, 400);
      // só apaga o login se a conta não for usada também nos transportes
      const { data: tr } = await adm.from("profiles").select("id").eq("id", b.id).maybeSingle();
      if (!tr) await adm.auth.admin.deleteUser(b.id);
      return resp({ ok: true });
    }

    return resp({ erro: "Ação desconhecida" }, 400);
  } catch (e) {
    return resp({ erro: String((e as Error)?.message || e) }, 500);
  }
});
