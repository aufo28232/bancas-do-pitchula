import { describe, expect, it } from "vitest";
import { parseServerEnv } from "./env";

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
