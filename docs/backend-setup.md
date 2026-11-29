# Backend setup: Cloudflare, Supabase, Sarvam

This sets up Luno's backend once. You create the accounts; nothing here is created for you.

**Where each value goes:**

| Value | Goes to | Share with the agent? |
|-------|---------|----------------------|
| Supabase Project URL | Worker secret `SUPABASE_URL` | Yes |
| Supabase **publishable** key (`sb_publishable_…`) | Worker secret `SUPABASE_PUBLISHABLE_KEY` | Yes |
| Sarvam API key | Worker secret `SARVAM_API_KEY` | Yes |
| Bedrock API key (optional for now) | Worker secret `BEDROCK_API_KEY` | Yes |
| Gemini API key (optional for now) | Worker secret `GEMINI_API_KEY` | Yes |
| Supabase **secret** / service-role key | Nowhere; Luno doesn't use it | **No** |
| Supabase database password | Your password manager | **No** |
| Google OAuth client secret | Supabase dashboard only | **No** |

Pasting a key into the chat puts it in that conversation's history. If you'd rather not, run the `wrangler secret put` commands in [§5](#5-add-the-keys-to-the-worker) yourself and just say "done".

---

## 1. Cloudflare (hosts the Worker)

1. Go to <https://dash.cloudflare.com/sign-up>, sign up with email and password, and verify your email. The **Free** plan is enough. You don't need a domain: the Worker gets a free `*.workers.dev` address.
2. In the dashboard, open **Workers & Pages**. If it asks you to choose a `workers.dev` subdomain, pick something like `luno-<yourname>`. The Worker will live at `https://luno-worker.<subdomain>.workers.dev`.
3. Connect the command line to your account. Run this in Terminal; a browser tab opens, click **Allow**:
   ```bash
   cd ~/Desktop/Luno/worker
   npx wrangler login
   npx wrangler whoami   # should print your account email
   ```

## 2. Supabase (sign-in and database)

1. Go to <https://supabase.com/dashboard/sign-up>. Signing in with GitHub is quickest.
2. Create the project:
   1. Click **New project**.
   2. Name it `luno`.
   3. Generate a **database password** and save it in your password manager (don't share it).
   4. Choose region **South Asia (Mumbai)** and the **Free** plan.
   5. Click **Create new project** and wait about 2 minutes.
3. Copy two values:
   - **Project URL**, shown as `https://<project-ref>.supabase.co` (**Project Settings → Data API**, or the project's **Connect** dialog).
   - **Publishable key** (`sb_publishable_…`) from **Project Settings → API Keys**. Not the secret key.
4. Check the signing key in **Project Settings → JWT Keys**. The *current* key must be an asymmetric **ECC (P-256)** or RSA key; new projects use one by default. If the current key is the **Legacy HS256 secret**, follow the page's prompt to migrate to the new keys, then rotate so the ECC key is current. The Worker only trusts tokens it can check against the project's published keys.
5. Create the tables. Either:
   - tell the agent to apply it (this Claude session has a Supabase connector to your account, and it will ask first), **or**
   - open **SQL Editor → New query**, paste all of [`supabase/migrations/20261129000000_init.sql`](../supabase/migrations/20261129000000_init.sql), and click **Run**.

### Google sign-in

6. In Google Cloud (<https://console.cloud.google.com>), create a project named `Luno`.
7. Set up the consent screen in **APIs & Services → OAuth consent screen** (also called *Google Auth Platform*). Click **Get started** and fill in:
   - App name `Luno`, and your email as support email
   - Audience **External**
   - Your email as contact
   Then click **Create**. While the app is in *Testing*, add your own Gmail under **Audience → Test users**.
8. Create the OAuth client in **Clients → Create client**:
   - Application type **Web application**
   - Name `Luno Supabase`
   - **Authorized redirect URIs → Add URI** `https://<project-ref>.supabase.co/auth/v1/callback`
   Click **Create** and copy the **Client ID** and **Client secret**. Keep these to yourself.
9. Back in Supabase, open **Authentication → Sign In / Providers → Google**. Turn it on, paste the Client ID and Client secret, and click **Save**.
10. In Supabase **Authentication → URL Configuration**:
    - Set **Site URL** to `luno://auth/callback`.
    - Under **Redirect URLs → Add URL**, enter `luno://auth/callback`.
    - Click **Save**.

## 3. Sarvam (speech in and out)

1. Go to <https://dashboard.sarvam.ai> and sign up.
2. Open **API Keys → Create new key**, name it `luno-worker`, and copy the key (it's shown once).
3. The realtime speech-to-text socket (`speech-to-text-realtime`) may need beta access on your account. If the live test reports the connection was refused, ask Sarvam to enable it from the dashboard or support.

## 4. Optional now: Bedrock and Gemini

The `/bedrock/chat` and `/gemini/chat` routes already check sign-in. Until their keys are added, they answer "provider key not added yet". Add the keys whenever you're ready.

- **Gemini:**
  1. Go to <https://aistudio.google.com>, open **Get API key**, and click **Create API key**. Pick the `Luno` Google Cloud project.
  2. Check AI Studio's rate-limit view to confirm `gemini-3.8-flash` (the Worker's default) is on your free tier.
- **Amazon Bedrock:**
  1. Create an AWS account and open the Bedrock console in **Asia Pacific (Mumbai)**.
  2. Under **Model access**, enable **Claude Haiku 4.5** for voice and access to the India inference profile pinned in `BEDROCK_VOICE_MODEL`. Existing non-voice requests use **Claude Opus 5.5** and **Claude Opus 4.8** on the Mantle endpoint.
  3. Under **API keys**, generate a key.
  4. AWS recommends long-term keys only for exploration. Moving to short-lived credentials is tracked in `docs/PROGRESS.md`.

## 4b. Composio (app connections for agents)

Composio connects agents to Gmail, Google Calendar, Notion, GitHub and Linear. Its key stays on the Worker.

1. Go to <https://platform.composio.dev> and sign up.
2. Create a project named `Luno` and open **Settings → API Keys**. Copy the project API key.
3. Nothing else is needed for the five apps: Luno uses Composio's managed sign-in for each one. To show your own OAuth app on Google's consent screen later, add an auth config for that toolkit in the Composio dashboard.

## 5. Add the keys to the Worker

Each command prompts for the value, so it never lands in a file or in your shell history:

```bash
cd ~/Desktop/Luno/worker
npx wrangler deploy                              # first deploy creates the Worker
npx wrangler secret put SUPABASE_URL             # https://<project-ref>.supabase.co
npx wrangler secret put SUPABASE_PUBLISHABLE_KEY # sb_publishable_…
npx wrangler secret put SARVAM_API_KEY
npx wrangler secret put GEMINI_API_KEY           # optional for now
npx wrangler secret put BEDROCK_API_KEY          # optional for now
npx wrangler secret put COMPOSIO_API_KEY         # app connections for agents
```

Then put the Worker URL (`https://luno-worker.<subdomain>.workers.dev`) into `LunoBackendBaseURL` in `Luno/Info.plist`. It's a public address that only answers signed-in users, so it's fine in the repo.

## 6. Test

1. **From Terminal**, without a token:
   ```bash
   scripts/smoke-test-backend.sh https://luno-worker.<subdomain>.workers.dev
   ```
   This expects `/health` to answer 200 and every protected route to answer 401.
2. **In the app:**
   1. Run Luno from Xcode and open the panel.
   2. Click **Sign in with Google** and finish in the browser. The panel shows your email.
   3. Click **Check backend**. Every route should show a ✓; a route with "provider key not added yet" still passed its auth check.
3. **Live calls** (spends a few provider credits): in the Debug app, click **Copy token**, then:
   ```bash
   scripts/smoke-test-backend.sh https://luno-worker.<subdomain>.workers.dev "<paste token>" --live
   ```

## Local development

```bash
cd worker
cp .dev.vars.example .dev.vars   # fill in; .dev.vars is git-ignored
npm run dev                      # http://127.0.0.1:8787
npm run test:local               # auth + routing tests against a fake Supabase, no accounts needed
```

To point the app at the local Worker, set the environment variable `LUNO_BACKEND_BASE_URL=http://127.0.0.1:8787` in Xcode (**Product → Scheme → Edit Scheme → Run → Arguments**).


### ChatGPT plan for voice

Open **Brain settings → Connect ChatGPT** in the menu bar panel. Luno reuses an existing Codex ChatGPT session or opens Codex’s managed browser login. The local helper handles the callback. The Worker needs credentials only for the cloud fallbacks. The app searches common CLI installations, the Codex or ChatGPT app bundle and its executable search path. Set `LUNO_CODEX_EXECUTABLE` in the Xcode scheme for a custom CLI location. [OpenAI app-server protocol](https://developers.openai.com/codex/app-server/) · [OpenAI authentication guide](https://developers.openai.com/codex/auth/)
