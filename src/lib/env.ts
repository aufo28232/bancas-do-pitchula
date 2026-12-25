import { z } from "zod";

/**
 * Variáveis de ambiente lidas EM TEMPO DE EXECUÇÃO pelo servidor (DECISIONS D-026).
 * Nada aqui é NEXT_PUBLIC_: trocar um valor exige só reiniciar o processo, não rebuild.
 * Os grupos são separados para que cada módulo exija só o que usa.
 * .env.example documenta todas.
 */

const deployMode = z.enum(["managed", "cloudflare_locked", "tunnel"]).default("managed");

export const serverEnvSchema = z.object({
  /** Não é mais usado (D-092): cada banca tem a própria casa e o próprio link. Aceito por compatibilidade. */
  PLATFORM_NAME: z.string().trim().max(40).default(""),
  /** Não é mais usado (D-092). Aceito por compatibilidade com arquivos .env antigos. */
  PLATFORM_SIGNUP_URL: z.string().trim().max(500).default(""),
  /** Modo de deploy: decide se CF-Connecting-IP é confiável (D-031). */
  DEPLOY_MODE: deployMode,
});

export const supabaseEnvSchema = z.object({
  /** Endereço PÚBLICO do Supabase: o navegador usa (tempo real, URLs assinadas) e a CSP libera. */
  SUPABASE_URL: z.url({ protocol: /^https?$/ }),
  /**
   * Opcional (D-094): endereço do Supabase visto de DENTRO do servidor, quando ele roda
   * na mesma máquina (ex.: http://supabase-gw:8000). Só o servidor usa; vazio = SUPABASE_URL.
   */
  SUPABASE_URL_INTERNA: z.preprocess((v) => (v === "" ? undefined : v), z.url({ protocol: /^https?$/ }).optional()),
  SUPABASE_ANON_KEY: z.string().min(20),
  SUPABASE_SERVICE_ROLE_KEY: z.string().min(20),
});

export const securityEnvSchema = z.object({
  /** Origem pública do site: usada na checagem de Origin (CSRF) e nos links de convite. */
  SITE_URL: z.url({ protocol: /^https?$/ }),
  DEPLOY_MODE: deployMode,
  /** JSON {"versão": "chave base64 de 32 bytes"} (D-013). */
  HMAC_KEYS: z.string().min(2),
  HMAC_ACTIVE: z.coerce.number().int().min(1),
  TURNSTILE_SITE_KEY: z.string().min(1),
  TURNSTILE_SECRET_KEY: z.string().min(1),
  TURNSTILE_VERIFY_URL: z
    .url({ protocol: /^https?$/ })
    .default("https://challenges.cloudflare.com/turnstile/v0/siteverify"),
  UPSTASH_REDIS_REST_URL: z.url({ protocol: /^https?$/ }),
  UPSTASH_REDIS_REST_TOKEN: z.string().min(1),
  HIBP_API_URL: z.url({ protocol: /^https?$/ }).default("https://api.pwnedpasswords.com"),
});

export type ServerEnv = z.infer<typeof serverEnvSchema>;
export type SupabaseEnv = z.infer<typeof supabaseEnvSchema>;
export type SecurityEnv = z.infer<typeof securityEnvSchema>;

/** Valida contra um schema. O erro cita só os NOMES dos campos, nunca os valores. */
export function parseEnv<S extends z.ZodType>(schema: S, source: Record<string, string | undefined>): z.infer<S> {
  const result = schema.safeParse(source);
  if (!result.success) {
    const campos = [...new Set(result.error.issues.map((i) => i.path.join(".")))].join(", ");
    throw new Error(`Variáveis de ambiente inválidas: ${campos}`);
  }
  return result.data;
}

export function parseServerEnv(source: Record<string, string | undefined>): ServerEnv {
  return parseEnv(serverEnvSchema, source);
}

export function getServerEnv(): ServerEnv {
  return parseServerEnv(process.env);
}

export function getSupabaseEnv(): SupabaseEnv {
  return parseEnv(supabaseEnvSchema, process.env);
}

/** Base das chamadas do SERVIDOR ao Supabase (sem barra no fim). */
export function urlSupabaseServidor(env: SupabaseEnv): string {
  return (env.SUPABASE_URL_INTERNA ?? env.SUPABASE_URL).replace(/\/$/, "");
}

/** Base PÚBLICA do Supabase (sem barra no fim): o que vai para o navegador. */
export function urlSupabasePublica(env: SupabaseEnv): string {
  return env.SUPABASE_URL.replace(/\/$/, "");
}

export function getSecurityEnv(): SecurityEnv {
  return parseEnv(securityEnvSchema, process.env);
}
