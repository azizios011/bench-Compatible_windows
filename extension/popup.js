const STORAGE_KEY = "kompta_session_state";
const BRIDGE_BASE = "http://127.0.0.1:8787";
let currentState = null;
let countdownTimer = null;
let runnerPollTimer = null;

function formatDuration(sec) {
  if (sec <= 0) return "0s";
  const d = Math.floor(sec / 86400);
  const h = Math.floor((sec % 86400) / 3600);
  const m = Math.floor((sec % 3600) / 60);
  const s = Math.floor(sec % 60);
  const parts = [];
  if (d > 0) parts.push(`${d}d`);
  if (h > 0 || d > 0) parts.push(`${h}h`);
  if (m > 0 || h > 0 || d > 0) parts.push(`${String(m).padStart(2, "0")}m`);
  parts.push(`${String(s).padStart(2, "0")}s`);
  return parts.join(" ");
}

function renderCountdown() {
  const el = document.getElementById("countdown");
  const badge = document.getElementById("expiryBadge");
  const dates = document.getElementById("expiryDates");
  if (!currentState || !currentState.exp) {
    el.textContent = "Unknown expiry";
    badge.textContent = "NO EXP";
    badge.className = "pill pill-muted";
    return;
  }
  const nowSec = Date.now() / 1000;
  const rem = Math.floor(currentState.exp - nowSec);
  el.textContent = rem > 0 ? `${formatDuration(rem)} remaining` : `Expired ${formatDuration(-rem)} ago`;

  if (rem <= 0) {
    badge.textContent = "EXPIRED";
    badge.className = "pill pill-err";
  } else if (rem < 1800) {
    badge.textContent = "EXPIRING SOON";
    badge.className = "pill pill-warn";
  } else {
    badge.textContent = "VALID";
    badge.className = "pill pill-ok";
  }

  const expStr = new Date(currentState.exp * 1000).toLocaleString();
  const iatStr = currentState.iat ? new Date(currentState.iat * 1000).toLocaleString() : "—";
  dates.textContent = `Expires: ${expStr} | Issued: ${iatStr}`;
}

function renderUser(state) {
  const box = document.getElementById("userInfo");
  const u = state.user || {};
  const fullName = [u.prenom, u.nom].filter(Boolean).join(" ") || "—";
  const rows = [
    ["Email (sub)", state.sub || "—"],
    ["Name", fullName],
    ["Acteur ID", state.acteurId ?? "—"],
    ["Account Type", [u.typeCompte, u.natureCompte].filter(Boolean).join(" / ") || "—"],
    ["Plan / Country", [u.abonnement, u.pays].filter(Boolean).join(" • ") || "—"]
  ];
  box.innerHTML = rows
    .map(([k, v]) => `<div class="kv-k">${k}</div><div class="kv-v">${v}</div>`)
    .join("");
}

function getPickedCodes() {
  return (document.getElementById("runnerCompanies").value || "")
    .split(",")
    .map(s => s.trim().toUpperCase())
    .filter(Boolean);
}

function toggleCompanyCode(code) {
  const input = document.getElementById("runnerCompanies");
  const current = getPickedCodes().filter(c => c !== "ALL");
  const upper = String(code).toUpperCase();
  const idx = current.indexOf(upper);
  if (idx >= 0) {
    current.splice(idx, 1);
  } else {
    current.push(upper);
  }
  input.value = current.join(",");
  renderCompanies(document.getElementById("companySearch").value);
}

function renderCompanies(filterText = "") {
  const listEl = document.getElementById("companiesList");
  const countEl = document.getElementById("companiesCount");
  const companies = (currentState && currentState.companies) || [];
  countEl.textContent = String(companies.length);

  if (currentState && currentState.contextError && companies.length === 0) {
    listEl.innerHTML = `<div class="subtext">Could not load companies: ${currentState.contextError}</div>`;
    return;
  }

  const picked = new Set(getPickedCodes());
  const q = filterText.trim().toLowerCase();
  const filtered = q
    ? companies.filter(c =>
        `${c.code} ${c.raisonSociale} ${c.entrepriseId} ${c.matFiscal}`.toLowerCase().includes(q)
      )
    : companies;

  if (filtered.length === 0) {
    listEl.innerHTML = `<div class="subtext">No matching companies.</div>`;
    return;
  }

  listEl.innerHTML = filtered
    .map(c => {
      const isPicked = picked.has(String(c.code).toUpperCase());
      const exHtml = (c.exercices || [])
        .map(ex => {
          const cls = ex.closed ? "ex-tag closed" : "ex-tag";
          const lbl = `${ex.annee || ex.libelle} (#${ex.exerciceId})${ex.closed ? " closed" : ""}`;
          return `<span class="${cls}">${lbl}</span>`;
        })
        .join("");
      return `
        <div class="company-item ${isPicked ? "picked" : ""}" data-code="${c.code}" title="Click to add/remove in Session Runner">
          <div class="company-head">
            <span>${isPicked ? "✓ " : ""}${c.code}</span>
            <span>ID: ${c.entrepriseId}</span>
          </div>
          <div class="company-sub">${c.raisonSociale || "—"} ${c.matFiscal ? `• MF: ${c.matFiscal}` : ""}</div>
          <div class="ex-wrap">${exHtml || '<span class="subtext">No exercises</span>'}</div>
        </div>
      `;
    })
    .join("");

  listEl.querySelectorAll(".company-item").forEach(el => {
    el.addEventListener("click", () => toggleCompanyCode(el.dataset.code));
  });
}

function renderRoles(filterText = "") {
  const box = document.getElementById("rolesList");
  const countEl = document.getElementById("rolesCount");
  const roles = (currentState && currentState.roles) || [];
  countEl.textContent = String(roles.length);
  const q = filterText.trim().toLowerCase();
  const filtered = q ? roles.filter(r => r.toLowerCase().includes(q)) : roles;
  box.innerHTML = filtered.map(r => `<span class="role-tag">${r}</span>`).join("");
}

function renderBridge(state) {
  const badge = document.getElementById("bridgeBadge");
  const detail = document.getElementById("bridgeDetail");
  if (state.bridgeStatus === "saved") {
    badge.textContent = "SYNCED";
    badge.className = "pill pill-ok";
    detail.textContent = state.bridgeSecretsDir
      ? `Read-only bridge • Saved to: ${state.bridgeSecretsDir}`
      : "Read-only bridge • Saved to repo secrets/ folder.";
  } else {
    badge.textContent = "OFFLINE";
    badge.className = "pill pill-warn";
    detail.textContent = `Bridge not reachable on 127.0.0.1:8787 (${state.bridgeError || "run run_token_bridge.bat"}).`;
  }
}

function collectRunnerParams() {
  return {
    mode: document.getElementById("runnerMode").value,
    hours: parseFloat(document.getElementById("runnerHours").value || "1"),
    companies: document.getElementById("runnerCompanies").value.trim(),
    jump_minutes: parseFloat(document.getElementById("runnerJumpMin").value || "20"),
    jump_exercices: document.getElementById("runnerJumpEx").checked
  };
}

function renderRunnerStatus(st, offline = false) {
  const badge = document.getElementById("runnerBadge");
  const startBtn = document.getElementById("startRunnerBtn");
  const stopBtn = document.getElementById("stopRunnerBtn");
  const previewBtn = document.getElementById("previewRunnerBtn");
  const box = document.getElementById("runnerStatusBox");
  const bar = document.getElementById("runnerProgressBar");
  const summary = document.getElementById("runnerSummary");
  const logsEl = document.getElementById("runnerLogs");

  if (offline) {
    badge.textContent = "BRIDGE OFFLINE";
    badge.className = "pill pill-warn";
    startBtn.disabled = true;
    previewBtn.disabled = true;
    stopBtn.classList.add("hidden");
    return;
  }

  startBtn.disabled = false;
  previewBtn.disabled = false;

  const running = Boolean(st && st.running);
  const status = (st && st.status) || "idle";
  badge.textContent = status.toUpperCase();
  badge.className = running
    ? "pill pill-ok"
    : status === "error"
      ? "pill pill-err"
      : status === "completed"
        ? "pill pill-ok"
        : "pill pill-muted";

  startBtn.classList.toggle("hidden", running);
  stopBtn.classList.toggle("hidden", !running);

  if (status === "idle" && (!st.logs || st.logs.length === 0)) {
    box.classList.add("hidden");
    return;
  }

  box.classList.remove("hidden");
  bar.style.width = `${Math.min(100, Math.max(0, st.progress_pct || 0))}%`;
  const parts = [
    `Slot ${st.current_slot || 0}/${st.total_slots || 0}`,
    st.current_company ? `${st.current_company} / ${st.current_exercice || ""}` : "",
    st.current_screen || "",
    `Read-only (heartbeats suppressed): ${formatDuration(st.heartbeats_suppressed_seconds || 0)}`,
    running ? `Left: ${formatDuration(st.remaining_seconds || 0)}` : ""
  ].filter(Boolean);
  if (st.last_error) parts.push(`Err: ${st.last_error}`);
  summary.textContent = parts.join(" • ");

  logsEl.textContent = (st.logs || []).join("\n");
  logsEl.scrollTop = logsEl.scrollHeight;
}

async function fetchRunnerStatus() {
  try {
    const resp = await fetch(`${BRIDGE_BASE}/session/status`);
    if (!resp.ok) throw new Error(`HTTP ${resp.status}`);
    const st = await resp.json();
    renderRunnerStatus(st, false);
  } catch {
    renderRunnerStatus(null, true);
  }
}

async function ensureBridgeSynced() {
  return new Promise(resolve => {
    chrome.runtime.sendMessage({ type: "SYNC_BRIDGE" }, resp => {
      if (resp && resp.state) renderBridge(resp.state);
      resolve(Boolean(resp && resp.ok));
    });
  });
}

async function previewSession() {
  const box = document.getElementById("runnerStatusBox");
  const summary = document.getElementById("runnerSummary");
  const logsEl = document.getElementById("runnerLogs");
  try {
    await ensureBridgeSynced();
    const resp = await fetch(`${BRIDGE_BASE}/session/preview`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(collectRunnerParams())
    });
    const data = await resp.json();
    if (!resp.ok) throw new Error(data.error || `HTTP ${resp.status}`);
    const s = data.summary;
    box.classList.remove("hidden");
    document.getElementById("runnerProgressBar").style.width = "0%";
    summary.textContent = `Preview (${data.user}) • Total: ${s.total_formatted} • ${s.slots_count} slot(s) • Measured=${data.is_measured}`;
    const lines = [
      "Enterprises: " + s.by_company.map(c => `${c.code} (${c.duration})`).join(", "),
      "Fiscal Years: " + s.by_exercice.map(e => `${e.company}/${e.exercice} (${e.duration})`).join(", "),
      "Screens: " + s.by_screen.map(sc => `${sc.code} (${sc.duration})`).join(", ")
    ];
    logsEl.textContent = lines.join("\n");
  } catch (err) {
    box.classList.remove("hidden");
    summary.textContent = `Preview failed: ${err.message}`;
  }
}

async function startSession() {
  const synced = await ensureBridgeSynced();
  if (!synced) {
    renderRunnerStatus(null, true);
    return;
  }
  const resp = await fetch(`${BRIDGE_BASE}/session/start`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify(collectRunnerParams())
  });
  const data = await resp.json();
  if (resp.ok && data.session) {
    renderRunnerStatus(data.session, false);
  } else {
    document.getElementById("runnerStatusBox").classList.remove("hidden");
    document.getElementById("runnerSummary").textContent = `Start failed: ${data.error || resp.status}`;
  }
}

async function stopSession() {
  const resp = await fetch(`${BRIDGE_BASE}/session/stop`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: "{}"
  });
  const data = await resp.json();
  if (resp.ok && data.session) {
    renderRunnerStatus(data.session, false);
  }
}

function renderAll(state) {
  currentState = state;
  const emptyEl = document.getElementById("emptyState");
  const viewEl = document.getElementById("sessionView");
  const tenantEl = document.getElementById("tenantBadge");

  if (!state || !state.token) {
    emptyEl.classList.remove("hidden");
    viewEl.classList.add("hidden");
    tenantEl.textContent = "No token";
    tenantEl.className = "pill pill-muted";
    return;
  }

  emptyEl.classList.add("hidden");
  viewEl.classList.remove("hidden");
  tenantEl.textContent = `${(state.tenant || "axeane").toUpperCase()} • ${state.sub}`;
  tenantEl.className = "pill pill-ok";

  renderCountdown();
  renderBridge(state);
  renderUser(state);
  renderCompanies(document.getElementById("companySearch").value);
  renderRoles(document.getElementById("roleSearch").value);
  fetchRunnerStatus();

  if (countdownTimer) clearInterval(countdownTimer);
  countdownTimer = setInterval(renderCountdown, 1000);
  if (runnerPollTimer) clearInterval(runnerPollTimer);
  runnerPollTimer = setInterval(fetchRunnerStatus, 2000);
}

document.addEventListener("DOMContentLoaded", async () => {
  const wrap = await chrome.storage.local.get(STORAGE_KEY);
  renderAll(wrap[STORAGE_KEY]);

  document.getElementById("companySearch").addEventListener("input", e => renderCompanies(e.target.value));
  document.getElementById("roleSearch").addEventListener("input", e => renderRoles(e.target.value));
  document.getElementById("runnerCompanies").addEventListener("input", () => {
    renderCompanies(document.getElementById("companySearch").value);
  });

  document.getElementById("previewRunnerBtn").addEventListener("click", previewSession);
  document.getElementById("startRunnerBtn").addEventListener("click", startSession);
  document.getElementById("stopRunnerBtn").addEventListener("click", stopSession);

  document.getElementById("refreshBtn").addEventListener("click", () => {
    chrome.runtime.sendMessage({ type: "REFRESH_ALL" }, resp => {
      if (resp && resp.state) renderAll(resp.state);
    });
  });

  document.getElementById("syncBtn").addEventListener("click", () => {
    chrome.runtime.sendMessage({ type: "SYNC_BRIDGE" }, resp => {
      if (resp && resp.state) renderAll(resp.state);
    });
  });

  document.getElementById("copyTokenBtn").addEventListener("click", async () => {
    if (!currentState || !currentState.token) return;
    await navigator.clipboard.writeText(currentState.token);
    const btn = document.getElementById("copyTokenBtn");
    btn.textContent = "Copied!";
    setTimeout(() => { btn.textContent = "Copy JWT"; }, 1200);
  });
});