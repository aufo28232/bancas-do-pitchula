// Copia comprovantes (Storage) da nuvem para a VPS (D-094). Chamado por migrar-da-nuvem.sh.
// Entrada: um caminho por linha ("comprovantes/<banca>/<pedido>/<id>.webp").
// Variáveis: NUVEM_URL, NUVEM_KEY, VPS_URL, VPS_KEY. Não imprime chaves nem conteúdo.
import { readFileSync } from "node:fs";

const BUCKET = "comprovantes";
const cab = (chave) => (chave.startsWith("sb_") ? { apikey: chave } : { apikey: chave, Authorization: `Bearer ${chave}` });
const base = (u) => `${u.replace(/\/$/, "")}/storage/v1/object/${BUCKET}/`;
const nuvem = { url: base(process.env.NUVEM_URL ?? ""), h: cab(process.env.NUVEM_KEY ?? "") };
const vps = { url: base(process.env.VPS_URL ?? ""), h: cab(process.env.VPS_KEY ?? "") };

const caminhos = readFileSync(0, "utf8").split("\n").map((l) => l.trim()).filter(Boolean);
let ok = 0;
let erro = 0;
for (const caminho of caminhos) {
  if (!caminho.startsWith(`${BUCKET}/`)) {
    erro++;
    continue;
  }
  const nome = caminho.slice(BUCKET.length + 1).split("/").map(encodeURIComponent).join("/");
  try {
    const r = await fetch(nuvem.url + nome, { headers: nuvem.h, signal: AbortSignal.timeout(30_000) });
    if (!r.ok) throw new Error(`nuvem ${r.status}`);
    const corpo = new Uint8Array(await r.arrayBuffer());
    const w = await fetch(vps.url + nome, {
      method: "POST",
      headers: { ...vps.h, "Content-Type": r.headers.get("content-type") ?? "image/webp", "x-upsert": "true", "Cache-Control": "no-store" },
      body: corpo,
      signal: AbortSignal.timeout(30_000),
    });
    if (!w.ok) throw new Error(`vps ${w.status}`);
    ok++;
  } catch (e) {
    erro++;
    console.log(`    falhou: ${e instanceof Error ? e.message : "erro"}`);
  }
}
console.log(`    comprovantes copiados: ${ok}, com erro: ${erro}`);
process.exit(erro > 0 ? 1 : 0);
