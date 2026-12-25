import { describe, expect, it } from "vitest";
import { parseEnv, parseServerEnv, supabaseEnvSchema, urlSupabasePublica, urlSupabaseServidor } from "./env";

describe("ambiente do servidor", () => {
  it("aceita o mínimo e aplica os padrões seguros", () => {
    const env = parseServerEnv({});
    expect(env.DEPLOY_MODE).toBe("managed");
  });

  it("aceita arquivos .env antigos com a casa fixa (não é mais usada, D-092)", () => {
    expect(() => parseServerEnv({ PLATFORM_NAME: "Casa", PLATFORM_SIGNUP_URL: "https://exemplo.com/x" })).not.toThrow();
  });

  it("rejeita modo de deploy desconhecido", () => {
    expect(() => parseServerEnv({ DEPLOY_MODE: "vercel" })).toThrow(/DEPLOY_MODE/);
  });

  it("a mensagem de erro não vaza o valor recebido", () => {
    const segredo = "modo-invalido-com-valor-sensivel";
    try {
      parseServerEnv({ DEPLOY_MODE: segredo });
      expect.unreachable();
    } catch (e) {
      expect(String(e)).not.toContain(segredo);
    }
  });
});

describe("endereço do Supabase (D-094)", () => {
  const base = { SUPABASE_ANON_KEY: "a".repeat(30), SUPABASE_SERVICE_ROLE_KEY: "s".repeat(30) };

  it("sem URL interna, o servidor usa a pública", () => {
    const env = parseEnv(supabaseEnvSchema, { ...base, SUPABASE_URL: "https://api.exemplo.com/" });
    expect(urlSupabaseServidor(env)).toBe("https://api.exemplo.com");
    expect(urlSupabasePublica(env)).toBe("https://api.exemplo.com");
  });

  it("vazio conta como ausente (arquivo .env com a linha em branco)", () => {
    const env = parseEnv(supabaseEnvSchema, { ...base, SUPABASE_URL: "https://api.exemplo.com", SUPABASE_URL_INTERNA: "" });
    expect(urlSupabaseServidor(env)).toBe("https://api.exemplo.com");
  });

  it("com URL interna, só o servidor muda; o navegador continua com a pública", () => {
    const env = parseEnv(supabaseEnvSchema, {
      ...base,
      SUPABASE_URL: "https://api.exemplo.com",
      SUPABASE_URL_INTERNA: "http://supabase-gw:8000/",
    });
    expect(urlSupabaseServidor(env)).toBe("http://supabase-gw:8000");
    expect(urlSupabasePublica(env)).toBe("https://api.exemplo.com");
  });

  it("rejeita URL interna que não é http(s)", () => {
    expect(() =>
      parseEnv(supabaseEnvSchema, { ...base, SUPABASE_URL: "https://api.exemplo.com", SUPABASE_URL_INTERNA: "ftp://x" }),
    ).toThrow(/SUPABASE_URL_INTERNA/);
  });
});
