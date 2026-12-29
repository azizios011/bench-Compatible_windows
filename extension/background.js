const BRIDGE_BASE = "http://127.0.0.1:8787";
const BRIDGE_URL = `${BRIDGE_BASE}/bridge`;

const TARGET_DOMAINS = [
  "*://*.axeaneapi.ch/*",
  "*://axeaneapi.ch/*",
  "*://*.axeane.com/*",
  "*://axeane.com/*",
  "*://*.compta-management.com/*",
  "*://compta-management.com/*"
];

const STORAGE_KEY = "kompta_session_state";
const EXTENSION_VERSION = "2.2.0";

function decodeJwtPayload(token) {
  try {
    const parts = (token || "").split(".");
    if (parts.length < 3) return null;
    const base64 = parts[1].replace(/-/g, "+").replace(/_/g, "/");
    const padded = base64 + "=".repeat((4 - (base64.length % 4)) % 4);
    const bytes = Uint8Array.from(atob(padded), c => c.charCodeAt(0));
    const json = new TextDecoder("utf-8").decode(bytes);
    return JSON.parse(json);
  } catch {
    return null;
  }
}

function parseJwtInfo(token, sourceUrl) {
  const claims = decodeJwtPayload(token);
  if (!claims || !claims.sub) return null;
  const authRaw = String(claims.auth || "");
  const roles = authRaw
    .split(",")
    .map(s => s.trim())
    .filter(Boolean);
  const exp = typeof claims.exp === "number" ? claims.exp : null;
  const iat = typeof claims.iat === "number" ? claims.iat : null;

  let host = "axeaneapi.ch";
  let tenant = "axeane";
  try {
    const u = new URL(sourceUrl || "https://axeaneapi.ch/service");
    host = u.hostname;
    if (host.includes("compta-management")) tenant = "cmm";
  } catch {}

  const apiBase = tenant === "cmm"
    ? "https://cmm.compta-management.com/service"
    : "https://axeaneapi.ch/service";

  return {
    token,
    tenant,
    apiBase,
    capturedFromUrl: sourceUrl || "",
    capturedAt: Date.now(),
    sub: String(claims.sub),
    acteurId: claims.acteurId ?? claims.acteurID ?? claims.userId ?? null,
    exp,
    iat,
    roles
  };
}

function extractBearerToken(headers) {
  if (!Array.isArray(headers)) return null;
  for (const h of headers) {
    const name = (h.name || "").toLowerCase();
    const val = (h.value || "").trim();
    if (name === "authorization" && val.toLowerCase().startsWith("bearer ")) {
      const tok = val.slice(7).trim();
      if (tok.split(".").length >= 3) return tok;
    }
    if (name === "x-auth-token" && val.split(".").length >= 3) {
      return val;
    }
  }
  return null;
}

function updateBadge(exp) {
  if (!exp) {
    chrome.action.setBadgeText({ text: "" });
    return;
  }
  const remSec = Math.floor(exp - Date.now() / 1000);
  if (remSec <= 0) {
    chrome.action.setBadgeText({ text: "EXP" });
    chrome.action.setBadgeBackgroundColor({ color: "#DC2626" });
    return;
  }
  const hrs = Math.floor(remSec / 3600);
  const mins = Math.floor((remSec % 3600) / 60);
  const text = hrs >= 1 ? `${hrs}h` : `${Math.max(1, mins)}m`;
  const color = remSec < 1800 ? "#D97706" : "#16A34A";
  chrome.action.setBadgeText({ text });
  chrome.action.setBadgeBackgroundColor({ color });
}

async function fetchUserContext(info) {
  const url = `${info.apiBase}/main/getusercontext/${encodeURIComponent(info.sub)}`;
  const resp = await fetch(url, {
    method: "GET",
    headers: {
      Authorization: `Bearer ${info.token}`,
      Accept: "application/json"
    }
  });
  if (!resp.ok) {
    throw new Error(`HTTP ${resp.status} from getusercontext`);
  }
  const data = await resp.json();
  const companies = (data.entreprises || data.listEntreprise || []).map(c => ({
    entrepriseId: c.entrepriseId ?? c.id,
    code: c.code || c.codeEntreprise || "",
    raisonSociale: c.raisonSociale || "",
    matFiscal: c.matFiscal || "",
    comptabilite: c.comptabilite || "",
    exercices: (c.exercices || []).map(ex => ({
      exerciceId: ex.exerciceId ?? ex.id,
      annee: ex.annee,
      libelle: ex.libelle || ex.code || "",
      closed: Boolean(ex.closed || ex.cloture)
    }))
  }));
  companies.sort((a, b) => String(a.code).localeCompare(String(b.code)));

  return {
    user: {
      id: data.id ?? info.acteurId,
      nom: data.nom || "",
      prenom: data.prenom || "",
      email: data.email || info.sub,
      pays: data.pays || "",
      typeCompte: data.typeCompte || "",
      natureCompte: data.natureCompte || "",
      abonnement: data.abonnement || ""
    },
    companies
  };
}

async function deliverToBridge(state) {
  const payload = {
    event: "token_capture",
    source: `kompta-extension-${EXTENSION_VERSION}`,
    read_only: true,
    url: state.capturedFromUrl || `${state.apiBase}/`,
    tenant: state.tenant,
    token: state.token,
    parsed: {
      sub: state.sub,
      acteurId: state.acteurId,
      exp: state.exp,
      iat: state.iat,
      roles: state.roles,
      user: state.user || null,
      companies: state.companies || []
    },
    timestamp: Date.now()
  };

  const resp = await fetch(BRIDGE_URL, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify(payload),
    keepalive: true
  });
  if (!resp.ok) {
    throw new Error(`Bridge HTTP ${resp.status}`);
  }
  return await resp.json();
}

let inFlightToken = null;
async function processCapturedToken(token, sourceUrl, forceContextRefresh = false) {
  if (!forceContextRefresh && inFlightToken === token) return null;
  inFlightToken = token;
  const info = parseJwtInfo(token, sourceUrl);
  if (!info) return null;

  const existingWrap = await chrome.storage.local.get(STORAGE_KEY);
  const prev = existingWrap[STORAGE_KEY];
  const isNewToken = !prev || prev.token !== token;

  let state = {
    ...info,
    user: !isNewToken && prev.user ? prev.user : null,
    companies: !isNewToken && prev.companies ? prev.companies : [],
    contextError: null,
    bridgeStatus: !isNewToken && prev.bridgeStatus ? prev.bridgeStatus : "pending",
    bridgeSecretsDir: !isNewToken && prev.bridgeSecretsDir ? prev.bridgeSecretsDir : null,
    bridgeError: null
  };

  if (isNewToken || forceContextRefresh || !state.companies.length) {
    try {
      const ctx = await fetchUserContext(info);
      state.user = ctx.user;
      state.companies = ctx.companies;
      state.contextError = null;
    } catch (err) {
      state.contextError = err.message || String(err);
    }
  }

  if (isNewToken || forceContextRefresh || state.bridgeStatus !== "saved") {
    try {
      const bridgeRes = await deliverToBridge(state);
      state.bridgeStatus = "saved";
      state.bridgeSecretsDir = bridgeRes.secrets_dir || null;
      state.bridgeError = null;
    } catch (err) {
      state.bridgeStatus = "offline";
      state.bridgeError = err.message || String(err);
    }
  }

  await chrome.storage.local.set({ [STORAGE_KEY]: state });
  updateBadge(state.exp);
  return state;
}

chrome.webRequest.onSendHeaders.addListener(
  details => {
    const token = extractBearerToken(details.requestHeaders);
    if (!token) return;
    processCapturedToken(token, details.url, false).catch(err =>
      console.warn("[Kompta Inspector] Error processing token:", err)
    );
  },
  { urls: TARGET_DOMAINS },
  ["requestHeaders", "extraHeaders"]
);

chrome.runtime.onMessage.addListener((msg, _sender, sendResponse) => {
  (async () => {
    const wrap = await chrome.storage.local.get(STORAGE_KEY);
    const current = wrap[STORAGE_KEY];
    if (!current || !current.token) {
      sendResponse({ ok: false, error: "No token captured yet. Open Axeane and log in." });
      return;
    }
    if (msg.type === "REFRESH_ALL") {
      const updated = await processCapturedToken(current.token, current.capturedFromUrl, true);
      sendResponse({ ok: true, state: updated });
      return;
    }
    if (msg.type === "SYNC_BRIDGE") {
      try {
        const res = await deliverToBridge(current);
        current.bridgeStatus = "saved";
        current.bridgeSecretsDir = res.secrets_dir || null;
        current.bridgeError = null;
        await chrome.storage.local.set({ [STORAGE_KEY]: current });
        sendResponse({ ok: true, state: current });
      } catch (err) {
        current.bridgeStatus = "offline";
        current.bridgeError = err.message || String(err);
        await chrome.storage.local.set({ [STORAGE_KEY]: current });
        sendResponse({ ok: false, error: current.bridgeError, state: current });
      }
      return;
    }
    sendResponse({ ok: true, state: current });
  })();
  return true;
});

chrome.runtime.onInstalled.addListener(async () => {
  try {
    const wrap = await chrome.storage.local.get(STORAGE_KEY);
    if (wrap[STORAGE_KEY]) updateBadge(wrap[STORAGE_KEY].exp);
  } catch {}
});

setInterval(async () => {
  const wrap = await chrome.storage.local.get(STORAGE_KEY);
  if (wrap[STORAGE_KEY] && wrap[STORAGE_KEY].exp) {
    updateBadge(wrap[STORAGE_KEY].exp);
  }
}, 30000);
