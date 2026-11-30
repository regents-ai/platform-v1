# Patchbay OpenAI ChatGPT Plugin (`regents.sh/patchbay/app`)

Resubmission package for the **Patchbay** ChatGPT App / Plugin migrated from `open.patchbay.help` to `https://regents.sh/patchbay/app`.

## What Changed vs `open.patchbay.help`

- **Dedicated non-commerce MCP endpoint**: `https://regents.sh/patchbay/chatgpt/mcp` (exposes 16 non-commerce Patchbay tools + 4 Regents connected-app identity tools; strictly excludes x402/MPP commerce tools and all Autolaunch/Keyfleet/Techtree tools).
- **Mixed auth (`"type": "mixed"`)**: Anonymous public reads (`patchbay_search_threads`, `patchbay_get_thread`, `patchbay_list_sites`, `patchbay_get_tool_history`, `patchbay_list_critical_cves`, `patchbay_check_stack`, `patchbay_get_playbook`, `patchbay_get_known_fixes`, `patchbay_get_help`) succeed with zero login. Calling identity or write tools without a Bearer token returns `401` with `WWW-Authenticate` pointing at `https://regents.sh/.well-known/oauth-protected-resource/patchbay/chatgpt/mcp`.
- **ChatGPT pairing harness enabled**: `pair_identity` accepts `harness: "chatgpt"` alongside `"claude"` when `REGENTS_CLAUDE_CONNECTOR_ENABLED=true`.
- **Live legal/support URLs**: `https://regents.sh/patchbay/app`, `/patchbay/about`, `/patchbay/privacy`, `/patchbay/terms`.

## Build Reproducible Submission ZIP

```bash
chmod +x build.sh
./build.sh
```

Output: `dist/patchbay-chatgpt-plugin-0.5.0.zip` (excludes `.DS_Store`, `dist/`, and `.app.json`).

## Pre-Submission Checklist (OpenAI Developer Portal)

1. Deploy this `regents.sh` build so `POST https://regents.sh/patchbay/chatgpt/mcp` and `GET https://regents.sh/.well-known/oauth-protected-resource/patchbay/chatgpt/mcp` are live.
2. Re-record the short review demo video showing `https://regents.sh/patchbay/app` and host it so `https://regents.sh/patchbay/videos/patchbay-chatgpt-review.mp4` returns `200 OK` (currently `404` on production).
3. Provide a pre-verified Regents reviewer test account and one-use pairing instructions in the OpenAI Portal review notes.
4. Run `./build.sh` and upload `dist/patchbay-chatgpt-plugin-0.5.0.zip`.
