// Teste rápido do Supabase da VPS pelo gateway (D-094). Não imprime chaves.
// Variáveis: GW (ex.: http://supabase-gw:8000), ANON_KEY, SERVICE_ROLE_KEY.
const GW = (process.env.GW ?? "").replace(/\/$/, "");
const ANON = process.env.ANON_KEY ?? "";
const SERVICO = process.env.SERVICE_ROLE_KEY ?? "";
if (!GW || !ANON || !SERVICO) {
  console.error("faltam GW, ANON_KEY ou SERVICE_ROLE_KEY");
  process.exit(2);
}

let falhas = 0;
async function caso(nome, fn) {
  try {
    await fn();
    console.log(`  ok    ${nome}`);
  } catch (e) {
    falhas++;
    console.log(`  FALHA ${nome}: ${e instanceof Error ? e.message : String(e)}`);
  }
}
function exigir(cond, msg) {
  if (!cond) throw new Error(msg);
}
const cab = (chave) => ({ apikey: chave, Authorization: `Bearer ${chave}` });
const pedir = (caminho, init = {}) => fetch(`${GW}${caminho}`, { ...init, signal: AbortSignal.timeout(15_000) });

await caso("auth no ar", async () => {
  const r = await pedir("/auth/v1/health", { headers: { apikey: ANON } });
  exigir(r.status === 200, `status ${r.status}`);
});

await caso("auth: login anônimo ligado, com captcha", async () => {
  const r = await pedir("/auth/v1/settings", { headers: { apikey: ANON } });
  exigir(r.status === 200, `status ${r.status}`);
  const s = await r.json();
  exigir(s.external?.anonymous_users === true, "login anônimo desligado");
  exigir(s.disable_signup === false, "cadastro desligado (o anônimo depende dele)");
  // Sem token do Turnstile o cadastro anônimo TEM de ser recusado.
  const semCaptcha = await pedir("/auth/v1/signup", {
    method: "POST",
    headers: { apikey: ANON, "Content-Type": "application/json" },
    body: JSON.stringify({ data: {} }),
  });
  exigir(semCaptcha.status >= 400 && semCaptcha.status < 500, `cadastro sem captcha respondeu ${semCaptcha.status}`);
});

await caso("gateway recusa chamada sem apikey", async () => {
  const r = await pedir("/rest/v1/rpc/public_home", { method: "POST", headers: { "Content-Type": "application/json" }, body: "{}" });
  exigir(r.status === 401, `status ${r.status}`);
});

await caso("rest: função pública responde (service role)", async () => {
  const r = await pedir("/rest/v1/rpc/public_home", {
    method: "POST",
    headers: { ...cab(SERVICO), "Content-Type": "application/json" },
    body: "{}",
  });
  exigir(r.status === 200, `status ${r.status}`);
});

await caso("rest: tabelas fora da API", async () => {
  const r = await pedir("/rest/v1/orders?select=id&limit=1", { headers: cab(SERVICO) });
  exigir(r.status === 404 || r.status === 406 || r.status === 400, `status ${r.status}`);
});

await caso("storage: bucket comprovantes privado", async () => {
  const r = await pedir("/storage/v1/bucket/comprovantes", { headers: cab(SERVICO) });
  exigir(r.status === 200, `status ${r.status}`);
  const b = await r.json();
  exigir(b.public === false, "bucket público");
});

await caso("tempo real: conecta e recusa canal público", async () => {
  exigir(typeof WebSocket === "function", "Node sem WebSocket");
  const url = `${GW.replace(/^http/, "ws")}/realtime/v1/websocket?apikey=${encodeURIComponent(ANON)}&vsn=1.0.0`;
  const respostas = await new Promise((resolve, reject) => {
    const ws = new WebSocket(url);
    const got = {};
    const fim = setTimeout(() => {
      ws.close();
      reject(new Error(`sem resposta (${JSON.stringify(Object.keys(got))})`));
    }, 15_000);
    ws.onerror = () => {
      clearTimeout(fim);
      reject(new Error("erro no websocket"));
    };
    ws.onopen = () => {
      ws.send(JSON.stringify({ topic: "phoenix", event: "heartbeat", payload: {}, ref: "1" }));
      ws.send(
        JSON.stringify({
          topic: "realtime:teste-publico",
          event: "phx_join",
          payload: { config: { broadcast: { self: false }, presence: { key: "" }, private: false }, access_token: ANON },
          ref: "2",
        }),
      );
    };
    ws.onmessage = (m) => {
      const msg = JSON.parse(String(m.data));
      if (msg.event === "phx_reply" && (msg.ref === "1" || msg.ref === "2")) got[msg.ref] = msg.payload?.status;
      if (got["1"] && got["2"]) {
        clearTimeout(fim);
        ws.close();
        resolve(got);
      }
    };
  });
  exigir(respostas["1"] === "ok", "heartbeat sem ok");
  exigir(respostas["2"] === "error", "canal público foi aceito (private_only desligado?)");
});

if (falhas > 0) {
  console.log(`${falhas} teste(s) falharam.`);
  process.exit(1);
}
console.log("Tudo certo no Supabase da VPS.");
