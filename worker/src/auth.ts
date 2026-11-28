/**
 * Supabase JWT verification.
 *
 * Tokens are checked against the project's published signing keys (JWKS),
 * which is what Supabase recommends now that projects use asymmetric keys;
 * the legacy shared HS256 secret is deliberately not supported. The key set
 * is cached per isolate, so most requests verify without a network call.
 */

import { createRemoteJWKSet, errors as joseErrors, jwtVerify } from "jose";
import type { AuthenticatedUser, Env } from "./env";
import { HttpError, requireSecret } from "./http";

type RemoteKeySet = ReturnType<typeof createRemoteJWKSet>;
const keySetsBySupabaseUrl = new Map<string, RemoteKeySet>();

function signingKeySet(supabaseUrl: string): RemoteKeySet {
  let keySet = keySetsBySupabaseUrl.get(supabaseUrl);
  if (!keySet) {
    keySet = createRemoteJWKSet(new URL(`${supabaseUrl}/auth/v1/.well-known/jwks.json`), {
      cacheMaxAge: 10 * 60 * 1000,
    });
    keySetsBySupabaseUrl.set(supabaseUrl, keySet);
  }
  return keySet;
}

function bearerToken(request: Request): string {
  const authorizationHeader = request.headers.get("authorization") ?? "";
  const match = authorizationHeader.match(/^Bearer\s+(.+)$/i);
  if (!match) {
    throw new HttpError(401, "missing_token", "Sign in first: this route needs an Authorization: Bearer token.");
  }
  return match[1].trim();
}

export async function authenticate(request: Request, env: Env): Promise<AuthenticatedUser> {
  const supabaseUrl = requireSecret(env.SUPABASE_URL, "SUPABASE_URL").replace(/\/+$/, "");
  const accessToken = bearerToken(request);

  try {
    const { payload } = await jwtVerify(accessToken, signingKeySet(supabaseUrl), {
      issuer: `${supabaseUrl}/auth/v1`,
      audience: "authenticated",
    });
    if (payload.role !== "authenticated" || typeof payload.sub !== "string") {
      throw new HttpError(401, "invalid_token", "Token is not a signed-in user's token.");
    }
    return {
      userId: payload.sub,
      email: typeof payload.email === "string" ? payload.email : null,
      accessToken,
    };
  } catch (error) {
    if (error instanceof HttpError) throw error;
    if (error instanceof joseErrors.JWTExpired) {
      throw new HttpError(401, "token_expired", "Access token expired; refresh it and retry.");
    }
    throw new HttpError(401, "invalid_token", "Access token could not be verified.");
  }
}
