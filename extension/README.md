# Kompta Axeane Bridge Extension (Chrome & Edge)

MV3 unpacked extension that captures the Axeane/CMM JWT from your logged-in
browser session and posts it to the local read-only token bridge
(`http://127.0.0.1:8787/bridge`). No data is sent to third parties and the
extension/bridge never mutate Axeane (no writes, no activity heartbeats).

## Install (one-time, per browser profile)

Browsers cannot silently install an unpacked local extension from a web page
(or from the ERPNext doctype) for security reasons, so load it manually:

### Google Chrome
1. Open `chrome://extensions`
2. Turn on **Developer mode** (top-right)
3. Click **Load unpacked**
4. Select `%USERPROFILE%\.axeane\extension` (copied there by
   `Install-AxeaneWsl.ps1`).

### Microsoft Edge
1. Open `edge://extensions`
2. Turn on **Developer mode** (left sidebar)
3. Click **Load unpacked**
4. Select the same folder.

Pin **Kompta Axeane Token & Session Inspector** to the toolbar.

## Use with Axeane

1. Start the local bridge on Windows (`run_token_bridge.bat`, from the
   `Custom_Agent_SDK_Google_ADK` repo; it is not installed by this script).
2. Open `https://kompta.axeane.com` in Chrome or Edge and sign in.
3. Click the extension icon → **Sync Bridge**. The token is written to
   `secrets/session_token_axeane.json`, `secrets/session_token.json`, and
   metadata to `secrets/session_token_info.json`.
4. In ERPNext use **Axeane Bridge → Analyser le JWT** then
   **Importer TOUT (toutes entreprises du JWT)** to import every enterprise
   and all of its data (all exercices, accounts, tiers, journals, treasury
   operations, DM config, pieces, and Grand Livre) into ERPNext.

The **Read-Only Session Runner** in the popup only performs read-only queries;
heartbeats and server-side context writes are suppressed.
