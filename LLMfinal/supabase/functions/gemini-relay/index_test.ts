// deno test supabase/functions/gemini-relay/index_test.ts  (synthetic values only; no network)
import { allowedTokens, handle, upstreamPath } from "./index.ts";

function assert(cond: unknown, msg = "assertion failed"): asserts cond {
  if (!cond) throw new Error(msg);
}

const TOKEN = "relay-token-0123456789";
const env = (vars: Record<string, string>) => ({ get: (k: string) => vars[k] });
const base = "https://ref.supabase.co/functions/v1/gemini-relay";

type Seen = { url?: string; init?: RequestInit };
function fakeFetch(seen: Seen, status = 200, body = '{"ok":true}') {
  return (url: string, init: RequestInit) => {
    seen.url = url;
    seen.init = init;
    return Promise.resolve(new Response(body, { status, headers: { "content-type": "application/json", "set-cookie": "x=1" } }));
  };
}

Deno.test("forwards an authorised request to Google with the caller's key and nothing else", async () => {
  const seen: Seen = {};
  const req = new Request(`${base}/v1beta/models/gemini-3.1-flash-lite:streamGenerateContent?alt=sse`, {
    method: "POST",
    headers: { "x-relay-token": TOKEN, "x-goog-api-key": "google-key", "content-type": "application/json",
               "authorization": "Bearer should-not-forward", "cookie": "a=b" },
    body: '{"contents":[]}',
  });
  const res = await handle(req, env({ GEMINI_RELAY_TOKEN: TOKEN, SB_REGION: "ap-northeast-1" }), fakeFetch(seen));
  assert(res.status === 200);
  assert(seen.url === "https://generativelanguage.googleapis.com/v1beta/models/gemini-3.1-flash-lite:streamGenerateContent?alt=sse", seen.url);
  const h = new Headers(seen.init!.headers);
  assert(h.get("x-goog-api-key") === "google-key");
  assert(!h.has("authorization") && !h.has("cookie") && !h.has("x-relay-token"));
  assert(res.headers.get("x-relay-region") === "ap-northeast-1");
  assert(!res.headers.has("set-cookie"));
  assert((await res.text()) === '{"ok":true}');
});

Deno.test("passes Google's error status and body through unchanged", async () => {
  const req = new Request(`${base}/v1beta/models/m:generateContent`, { method: "POST", headers: { "x-relay-token": TOKEN }, body: "{}" });
  const res = await handle(req, env({ GEMINI_RELAY_TOKEN: TOKEN }), fakeFetch({}, 400, '{"error":{"status":"FAILED_PRECONDITION"}}'));
  assert(res.status === 400);
  assert((await res.text()).includes("FAILED_PRECONDITION"));
});

Deno.test("rejects missing or wrong tokens without calling Google", async () => {
  const seen: Seen = {};
  for (const headers of [{}, { "x-relay-token": "wrong-token-0123456789" }] as Record<string, string>[]) {
    const req = new Request(`${base}/v1beta/models/m:generateContent`, { method: "POST", headers, body: "{}" });
    const res = await handle(req, env({ GEMINI_RELAY_TOKEN: TOKEN }), fakeFetch(seen));
    assert(res.status === 401);
  }
  // no configured token at all -> nobody may use the relay
  const req = new Request(`${base}/v1beta/models/m:generateContent`, { method: "POST", headers: { "x-relay-token": "" }, body: "{}" });
  assert((await handle(req, env({}), fakeFetch(seen))).status === 401);
  assert(seen.url === undefined);
});

Deno.test("accepts the project's own service-role or secret keys as the token", () => {
  assert(allowedTokens(env({ SUPABASE_SERVICE_ROLE_KEY: "service-role-key-0123" })).includes("service-role-key-0123"));
  assert(allowedTokens(env({ SUPABASE_SECRET_KEYS: '{"default":"sb_secret_abcdefghijkl"}' })).includes("sb_secret_abcdefghijkl"));
  assert(allowedTokens(env({ SUPABASE_SECRET_KEYS: '["sb_secret_abcdefghijkl"]' })).includes("sb_secret_abcdefghijkl"));
  assert(allowedTokens(env({ GEMINI_RELAY_TOKEN: "short" })).length === 0);
});

Deno.test("only Gemini API paths are forwarded", async () => {
  assert(upstreamPath("/functions/v1/gemini-relay/v1beta/models/x:generateContent") === "/v1beta/models/x:generateContent");
  assert(upstreamPath("/gemini-relay/v1/models") === "/v1/models");
  for (const p of ["/functions/v1/gemini-relay/", "/functions/v1/gemini-relay/admin", "/functions/v1/gemini-relay/v1beta/../x",
                   "/functions/v1/gemini-relay//evil.com/v1beta/x"]) {
    assert(upstreamPath(p) === null, p);
  }
  const req = new Request(`${base}/other`, { method: "POST", headers: { "x-relay-token": TOKEN }, body: "{}" });
  assert((await handle(req, env({ GEMINI_RELAY_TOKEN: TOKEN }), fakeFetch({}))).status === 404);
  const del = new Request(`${base}/v1beta/models/x`, { method: "DELETE", headers: { "x-relay-token": TOKEN } });
  assert((await handle(del, env({ GEMINI_RELAY_TOKEN: TOKEN }), fakeFetch({}))).status === 405);
});
