/**
 * Everything the Worker reads from its environment. Secrets are optional in
 * the type because a route must answer "not configured" (503) rather than
 * crash when its provider key hasn't been added yet.
 */
export interface Env {
  // Secrets (wrangler secret put)
  SUPABASE_URL?: string;
  SUPABASE_PUBLISHABLE_KEY?: string;
  SARVAM_API_KEY?: string;
  BEDROCK_API_KEY?: string;
  GEMINI_API_KEY?: string;
  COMPOSIO_API_KEY?: string;

  /** Local tests only: point Composio calls at a mock. Never set in production. */
  COMPOSIO_BASE_URL?: string;

  /** Local tests only: point the relays at a mock Sarvam. Never set in production. */
  SARVAM_STT_UPSTREAM_URL?: string;
  SARVAM_TTS_UPSTREAM_URL?: string;

  // Plain vars (wrangler.toml)
  SARVAM_STT_DEFAULT_MODEL: string;
  SARVAM_TTS_DEFAULT_MODEL: string;
  BEDROCK_REGION: string;
  BEDROCK_MODEL: string;
  BEDROCK_VOICE_MODEL: string;
  BEDROCK_FALLBACK_MODEL: string;
  GEMINI_MODEL: string;
}

/** The signed-in Supabase user a request was made on behalf of. */
export interface AuthenticatedUser {
  userId: string;
  email: string | null;
  /** The raw access token, forwarded to Supabase so row level security applies. */
  accessToken: string;
}
