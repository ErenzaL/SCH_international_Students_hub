// gemini-relay: forwards the API server's Gemini API requests to Google from a Supabase Edge Function region
// (the backend pins Tokyo with the x-region header). Used when Google rejects the API server's own address with
// 400 FAILED_PRECONDITION "User location is not supported for the API use".
//
// * Only the backend may call it: x-relay-token must equal GEMINI_RELAY_TOKEN (optional secret) or one of this
//   project's service-role / secret keys (which the backend already holds). Deployed with --no-verify-jwt because
//   that check replaces Supabase's JWT check.
// * It forwards only to generativelanguage.googleapis.com, only Gemini API paths, and only the headers Google needs.
//   The caller's own Google API key (x-goog-api-key) is passed through unchanged, so usage stays on that key's
//   AI Studio account. Nothing is logged or stored: no keys, prompts or answers.

const UPSTREAM = "https://generativelanguage.googleapis.com";
const FORWARD_HEADERS = ["content-type", "x-goog-api-key", "x-goog-api-client", "user-agent", "accept"];
const PATH_RE = /^\/(v1|v1beta|v1alpha)\/[A-Za-z0-9._\-\/:]+$/;

type Env = { get(name: string): string | undefined };
type Fetch = (input: string, init: RequestInit) => Promise<Response>;

export function allowedTokens(env: Env): string[] {
  const out: string[] = [];
  const add = (v: unknown) => {
    if (typeof v === "string" && v.trim().length >= 16) out.push(v.trim());
  };
  add(env.get("GEMINI_RELAY_TOKEN"));
  add(env.get("SUPABASE_SERVICE_ROLE_KEY"));
  const secretKeys = env.get("SUPABASE_SECRET_KEYS");
  if (secretKeys) {
    try {
      const parsed = JSON.parse(secretKeys);
      if (Array.isArray(parsed)) parsed.forEach(add);
      else if (parsed && typeof parsed === "object") Object.values(parsed).forEach(add);
      else add(parsed);
    } catch {
      add(secretKeys);
    }
  }
  return out;
}

function sameText(a: string, b: string): boolean {
  const x = new TextEncoder().encode(a);
  const y = new TextEncoder().encode(b);
  let diff = x.length ^ y.length;
  for (let i = 0; i < Math.max(x.length, y.length); i++) diff |= (x[i] ?? 0) ^ (y[i] ?? 0);
  return diff === 0;
}

function json(status: number, message: string): Response {
  return new Response(JSON.stringify({ error: { code: status, message, status: "RELAY_ERROR" } }), {
    status,
    headers: { "content-type": "application/json" },
  });
}

/** The Gemini API path after the function name: /functions/v1/gemini-relay/v1beta/models/x:generateContent
 *  (hosted) or /gemini-relay/v1beta/... (local runtime) -> /v1beta/models/x:generateContent. */
export function upstreamPath(pathname: string): string | null {
  const i = pathname.indexOf("/gemini-relay");
  const rest = i >= 0 ? pathname.slice(i + "/gemini-relay".length) : pathname;
  return PATH_RE.test(rest) && !rest.includes("..") ? rest : null;
}

export async function handle(req: Request, env: Env = Deno.env, fetchImpl: Fetch = fetch): Promise<Response> {
  if (req.method !== "POST" && req.method !== "GET") return json(405, "Method not allowed.");
  const token = req.headers.get("x-relay-token") ?? "";
  const allowed = allowedTokens(env);
  if (!token || !allowed.some((t) => sameText(t, token))) return json(401, "Relay token missing or invalid.");

  const url = new URL(req.url);
  const path = upstreamPath(url.pathname);
  if (!path) return json(404, "Not a Gemini API path.");

  const headers = new Headers();
  for (const name of FORWARD_HEADERS) {
    const v = req.headers.get(name);
    if (v) headers.set(name, v);
  }
  let upstream: Response;
  try {
    upstream = await fetchImpl(UPSTREAM + path + url.search, {
      method: req.method,
      headers,
      body: req.method === "POST" ? req.body : undefined,
    });
  } catch {
    return json(502, "The relay could not reach the Gemini API.");
  }
  const out = new Headers();
  for (const name of ["content-type", "retry-after"]) {
    const v = upstream.headers.get(name);
    if (v) out.set(name, v);
  }
  const region = env.get("SB_REGION");
  if (region) out.set("x-relay-region", region);
  // the body is streamed through as it arrives (server-sent events for streaming answers)
  return new Response(upstream.body, { status: upstream.status, headers: out });
}

if (import.meta.main) Deno.serve((req) => handle(req));
