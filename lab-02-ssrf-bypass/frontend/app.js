// ── State ────────────────────────────────────────────────────────────────────
const STORAGE_KEY = "relayhq_api_base";

function getApiBase() {
  const val = (localStorage.getItem(STORAGE_KEY) || "").trim().replace(/\/$/, "");
  if (!val) throw new Error("API not configured. Go to Settings (⚙) and paste your API Base URL.");
  return val;
}

// ── Tab switching ────────────────────────────────────────────────────────────
function activateTab(tabId) {
  document.querySelectorAll(".nav-item").forEach((b) => b.classList.remove("active"));
  document.querySelectorAll(".tab").forEach((s) => s.classList.remove("active"));

  const tab = document.getElementById(`tab-${tabId}`);
  const btn = document.querySelector(`[data-tab="${tabId}"]`);

  if (tab) tab.classList.add("active");
  if (btn) btn.classList.add("active");

  const titles = {
    dashboard:    "Dashboard",
    relay:        "Request Relay",
    integrations: "Integrations",
    logs:         "API Logs",
    settings:     "Settings",
  };
  document.getElementById("pageTitle").textContent = titles[tabId] || tabId;

  if (tabId === "integrations") loadIntegrations();
  if (tabId === "dashboard")    loadStats();
}

document.querySelectorAll("[data-tab]").forEach((el) => {
  el.addEventListener("click", () => activateTab(el.dataset.tab));
});

// ── API helpers ───────────────────────────────────────────────────────────────
async function apiGet(path) {
  const base = getApiBase();
  const res  = await fetch(`${base}${path}`);
  return { status: res.status, data: await res.json() };
}

async function apiPost(path, body) {
  const base = getApiBase();
  const res  = await fetch(`${base}${path}`, {
    method:  "POST",
    headers: { "Content-Type": "application/json" },
    body:    JSON.stringify(body),
  });
  return { status: res.status, data: await res.json() };
}

// ── Dashboard: load stats ────────────────────────────────────────────────────
async function loadStats() {
  try {
    const { data } = await apiGet("/api/stats");
    document.getElementById("statRelays").textContent =
      data.relay_requests_today?.toLocaleString() ?? "—";
    document.getElementById("statIntegrations").textContent =
      data.active_integrations ?? "—";
  } catch (_) {
    // silently leave defaults; user hasn't configured API yet
  }
}

// ── Quick relay (dashboard) ───────────────────────────────────────────────────
document.getElementById("quickRelayBtn").addEventListener("click", async () => {
  const url    = document.getElementById("quickUrl").value.trim();
  const outEl  = document.getElementById("quickOut");
  outEl.classList.remove("hidden");
  outEl.textContent = "Sending relay request…";
  try {
    const { data } = await apiPost("/api/relay", { url, method: "GET" });
    outEl.textContent = JSON.stringify(data, null, 2);
  } catch (err) {
    outEl.textContent = String(err);
  }
});

// ── Headers editor ────────────────────────────────────────────────────────────
let headerIndex = 1;

function addHeaderRow(key = "", val = "") {
  const container = document.getElementById("headersContainer");
  const row       = document.createElement("div");
  row.className   = "header-row";
  row.dataset.index = headerIndex++;
  row.innerHTML = `
    <input class="header-key" type="text" placeholder="Header name"  value="${key}" />
    <input class="header-val" type="text" placeholder="Header value" value="${val}" />
    <button class="remove-header-btn" title="Remove">✕</button>
  `;
  row.querySelector(".remove-header-btn").addEventListener("click", () => row.remove());
  container.appendChild(row);
}

document.getElementById("addHeaderBtn").addEventListener("click", () => addHeaderRow());

// Wire up the initial remove button
document.querySelector(".remove-header-btn").addEventListener("click", function () {
  this.closest(".header-row").remove();
});

function collectHeaders() {
  const headers = {};
  document.querySelectorAll(".header-row").forEach((row) => {
    const k = row.querySelector(".header-key").value.trim();
    const v = row.querySelector(".header-val").value.trim();
    if (k) headers[k] = v;
  });
  return headers;
}

// ── Request Relay tab ─────────────────────────────────────────────────────────
document.getElementById("sendRelayBtn").addEventListener("click", async () => {
  const url     = document.getElementById("relayUrl").value.trim();
  const method  = document.getElementById("relayMethod").value;
  const headers = collectHeaders();
  const body    = document.getElementById("relayBody").value.trim() || undefined;

  const responseCard  = document.getElementById("relayResponseCard");
  const outputEl      = document.getElementById("relayOutput");
  const statusBadgeEl = document.getElementById("responseStatusBadge");

  responseCard.classList.remove("hidden");
  outputEl.textContent = "Sending…";
  statusBadgeEl.textContent = "";
  statusBadgeEl.className = "badge";

  try {
    const payload = { url, method, headers };
    if (body) payload.body = body;

    const { data } = await apiPost("/api/relay", payload);

    outputEl.textContent = JSON.stringify(data, null, 2);

    const httpStatus = data.status ?? 200;
    statusBadgeEl.textContent = httpStatus;
    statusBadgeEl.className   = httpStatus < 400 ? "badge badge-ok" : "badge badge-warn";
  } catch (err) {
    outputEl.textContent     = String(err);
    statusBadgeEl.textContent = "error";
    statusBadgeEl.className   = "badge badge-warn";
  }
});

// ── Integrations tab ──────────────────────────────────────────────────────────
async function loadIntegrations() {
  const tbody     = document.getElementById("integrationsBody");
  const countEl   = document.getElementById("integrationCount");
  tbody.innerHTML = "<tr><td colspan='6' style='text-align:center;padding:20px;color:#5c6b7a;'>Loading…</td></tr>";

  try {
    const { data } = await apiGet("/api/integrations");
    const items    = data.integrations || [];

    countEl.textContent = `${items.length} configured`;

    if (!items.length) {
      tbody.innerHTML = "<tr><td colspan='6' style='text-align:center;padding:20px;color:#5c6b7a;'>No integrations found.</td></tr>";
      return;
    }

    tbody.innerHTML = items.map((it) => {
      const enabled     = it.enabled === "true" || it.enabled === true;
      const statusBadge = enabled
        ? `<span class="badge badge-ok">enabled</span>`
        : `<span class="badge badge-warn">disabled</span>`;
      const lastTested  = it.last_tested ? it.last_tested.replace("T", " ").replace("Z", "") : "—";
      const endpoint    = it.endpoint_url || "—";
      const shortEp     = endpoint.length > 45 ? endpoint.slice(0, 42) + "…" : endpoint;
      return `<tr>
        <td><strong>${it.name || "—"}</strong></td>
        <td class="mono" title="${endpoint}">${shortEp}</td>
        <td>${it.method || "—"}</td>
        <td>${it.category || "—"}</td>
        <td>${statusBadge}</td>
        <td class="mono">${lastTested}</td>
      </tr>`;
    }).join("");
  } catch (err) {
    tbody.innerHTML = `<tr><td colspan='6' style='text-align:center;padding:20px;color:#991b1b;'>${err}</td></tr>`;
    countEl.textContent = "error loading";
  }
}

// ── Settings ─────────────────────────────────────────────────────────────────
(function initSettings() {
  const saved = localStorage.getItem(STORAGE_KEY);
  if (saved) document.getElementById("apiBase").value = saved;
})();

document.getElementById("saveApi").addEventListener("click", async () => {
  const val   = document.getElementById("apiBase").value.trim().replace(/\/$/, "");
  const outEl = document.getElementById("connOut");
  if (!val) {
    outEl.textContent = "Please enter a valid API URL.";
    return;
  }
  localStorage.setItem(STORAGE_KEY, val);
  outEl.textContent = "Verifying connection…";

  try {
    const res = await fetch(`${val}/api/stats`);
    const data = await res.json();
    outEl.textContent = JSON.stringify({ status: "connected", apiBase: val, ping: data }, null, 2);
  } catch (err) {
    outEl.textContent = JSON.stringify({ status: "saved (connection check failed)", apiBase: val, error: String(err) }, null, 2);
  }
});

// ── Init ─────────────────────────────────────────────────────────────────────
activateTab("dashboard");
