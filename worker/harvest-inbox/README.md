# Harvest Inbox

Authenticated, hard-capped staging inbox for Harvest chunks:
`Client (companion) -> Cloudflare Worker (https://harvest.piefayth.dev, Free) -> Backblaze B2 (harvest-inbox, 10 GB free, $0 hard cap) -> Home pull script`

## Deployed resources
- **Worker:** `harvest-inbox` on custom domain `https://harvest.piefayth.dev` (`workers_dev = false`)
- **KV Namespace:** `TOKENS` (`baae45d785e74c58b121ddb6a553dcdc`) mapping `<bearer_token> -> <contributor_id>`
- **Worker Secrets (never in git):** `B2_KEY_ID`, `B2_APP_KEY`
- **B2 Bucket:** `harvest-inbox` at `s3.us-east-005.backblazeb2.com` (region `us-east-005`)
- **Local secrets (never in git):**
  - `%LOCALAPPDATA%\wow-companion\harvest-b2.env` (B2 creds for pull script)
  - `%LOCALAPPDATA%\wow-companion\harvest-token.txt` (Sean's minted token)
  - `%LOCALAPPDATA%\wow-companion\harvest.toml` (written by Setup window for the companion uploader)

## Operations
- **Deploy Worker:** `cd worker/harvest-inbox && npx wrangler deploy`
- **Mint a friend token:** `.\worker\harvest-inbox\mint_token.ps1 -Contributor <name>`
- **Revoke a token:** `.\worker\harvest-inbox\mint_token.ps1 -Revoke <token>`
- **Pull chunks locally (non-destructive):** `python tools/harvest_pull.py` -> `%LOCALAPPDATA%\wow-companion\harvest-inbox\<contributor>\<install>\<n>.txt`
- **Upload locally (also runs automatically in companion on save):** `python tools/harvest_upload.py`
