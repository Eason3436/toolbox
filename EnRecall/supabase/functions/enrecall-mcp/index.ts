// EnRecall iOS MCP Edge Function (DEPLOY-2.md §5).
//
// MCP Streamable HTTP, stateless (no session id). One URL per pairing code:
//   https://<IOS_REF>.supabase.co/functions/v1/enrecall-mcp/<code>
// The Supabase gateway strips the `/functions/v1` segment, so the isolate
// receives `/enrecall-mcp/<code>`; plain `deno run` sees the bare path.
// Only POST is served; GET returns 405.
//
// Auth is the pairing code in the URL path, not a bearer token: the code is
// sha256-hashed and looked up in ios_devices. A bad or unknown code still
// answers initialize/tools/list, but every tool call fails with the pairing
// error text. Logs never print the pairing code.

import { createMcpHandler } from "@modelcontextprotocol/server";
import { createClient } from "@supabase/supabase-js";
import { buildMcpServer, type Pairing } from "./mcp.ts";
import { makeStoreAccess } from "./library.ts";

/** Mount prefix of this function at the Supabase gateway. */
const PUBLIC_MOUNT = "/functions/v1/enrecall-mcp";
// The gateway strips `/functions/v1` before the request reaches the
// isolate, so on the platform the function sees `/enrecall-mcp/<code>`
// (same pattern as the Recap function, verified live 2026-11-06).
const RECEIVED_MOUNT = "/enrecall-mcp";

const CODE_RE = /^[A-Za-z0-9_-]{16,128}$/;

const CORS_HEADERS: Record<string, string> = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
  "Access-Control-Allow-Headers":
    "Authorization, Content-Type, Mcp-Session-Id, mcp-session-id",
};

function withCors(response: Response): Response {
  const headers = new Headers(response.headers);
  for (const [key, value] of Object.entries(CORS_HEADERS)) headers.set(key, value);
  return new Response(response.body, {
    status: response.status,
    statusText: response.statusText,
    headers,
  });
}

function json(value: unknown, status = 200): Response {
  return new Response(JSON.stringify(value), {
    status,
    headers: { "Content-Type": "application/json; charset=utf-8" },
  });
}

function splitMount(pathname: string): string {
  for (const prefix of [PUBLIC_MOUNT, RECEIVED_MOUNT]) {
    if (pathname === prefix || pathname.startsWith(`${prefix}/`)) {
      return pathname.slice(prefix.length) || "/";
    }
  }
  return pathname;
}

async function sha256Hex(s: string): Promise<string> {
  const buf = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(s));
  return [...new Uint8Array(buf)]
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

interface Env {
  SUPABASE_URL: string;
  SUPABASE_SERVICE_ROLE_KEY: string;
}

function loadEnv(): Env {
  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!supabaseUrl || !serviceRoleKey) {
    throw new Error(
      "Missing required env: SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY",
    );
  }
  return {
    SUPABASE_URL: supabaseUrl,
    SUPABASE_SERVICE_ROLE_KEY: serviceRoleKey,
  };
}

Deno.serve(async (request: Request): Promise<Response> => {
  try {
    const url = new URL(request.url);
    const rest = splitMount(url.pathname);
    const segments = rest.split("/").filter(Boolean);
    if (segments.length === 0) return withCors(json({ error: "not found" }, 404));

    if (request.method === "OPTIONS") {
      return withCors(new Response(null, { status: 204 }));
    }
    // Only POST is served; GET returns 405 (§5.1).
    if (request.method !== "POST") {
      return withCors(new Response("Method Not Allowed", { status: 405 }));
    }

    const env = loadEnv();
    const db = createClient(env.SUPABASE_URL, env.SUPABASE_SERVICE_ROLE_KEY, {
      auth: { persistSession: false, autoRefreshToken: false },
    });

    // Pairing code is the last path segment (§5.2).
    const code = segments[segments.length - 1];
    let pairing: Pairing = { valid: false, codeHash: null, dbError: false };
    if (CODE_RE.test(code)) {
      const hash = await sha256Hex(code);
      const { data, error } = await db
        .from("ios_devices")
        .select("code_hash, pattern_editor")
        .eq("code_hash", hash)
        .maybeSingle();
      if (error) {
        console.error("device lookup failed");
        pairing = { valid: false, codeHash: null, dbError: true };
      } else if (data) {
        pairing = { valid: true, patternEditor: data.pattern_editor === true, codeHash: hash, dbError: false };
        const { error: upErr } = await db
          .from("ios_devices")
          .update({ last_seen: new Date().toISOString() })
          .eq("code_hash", hash);
        if (upErr) console.error("last_seen update failed");
      }
    }

    const handler = createMcpHandler(() =>
      buildMcpServer(
        db,
        pairing,
        makeStoreAccess(env.SUPABASE_URL, env.SUPABASE_SERVICE_ROLE_KEY),
      ),
    );
    return withCors(await handler.fetch(request));
  } catch (err) {
    // Log the error type only — never the pairing code (§5.8).
    console.error(err instanceof Error ? err.name : "unknown error");
    if (err instanceof Error && err.message.startsWith("Missing required env")) {
      return withCors(json({ error: "server misconfigured" }, 500));
    }
    return withCors(json({ error: "internal error" }, 500));
  }
});
