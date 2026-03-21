// ── State ────────────────────────────────────────────────────────────────────
const STORAGE_KEY = "nc_api_base";

function getApiBase() {
  const val = (localStorage.getItem(STORAGE_KEY) || "").trim().replace(/\/$/, "");
  if (!val) throw new Error("API Base URL not configured. Go to Settings (⚙) and paste your API URL.");
  return val;
}

// ── Tab switching ────────────────────────────────────────────────────────────
function activateTab(tabId) {
  document.querySelectorAll(".nav-item").forEach((btn) => btn.classList.remove("active"));
  document.querySelectorAll(".tab").forEach((sec) => sec.classList.remove("active"));

  const targetTab = document.getElementById(`tab-${tabId}`);
  const targetBtn = document.querySelector(`[data-tab="${tabId}"]`);

  if (targetTab) targetTab.classList.add("active");
  if (targetBtn) targetBtn.classList.add("active");

  const titles = {
    dashboard: "Dashboard",
    reports: "Reports",
    upload: "Submit Report",
    settings: "Settings",
  };
  document.getElementById("pageTitle").textContent = titles[tabId] || tabId;

  if (tabId === "dashboard") loadDashboard();
  if (tabId === "reports") loadReports();
}

document.querySelectorAll("[data-tab]").forEach((el) => {
  el.addEventListener("click", () => activateTab(el.dataset.tab));
});

// ── API helper ───────────────────────────────────────────────────────────────
async function api(path, method = "GET", body = null) {
  const base = getApiBase();
  const res = await fetch(`${base}${path}`, {
    method,
    headers: { "Content-Type": "application/json" },
    body: body ? JSON.stringify(body) : null,
  });
  const text = await res.text();
  let parsed;
  try { parsed = JSON.parse(text); } catch { parsed = text; }
  if (!res.ok) throw new Error(typeof parsed === "string" ? parsed : JSON.stringify(parsed));
  return parsed;
}

function show(elId, data) {
  const el = document.getElementById(elId);
  if (!el) return;
  el.classList.remove("hidden");
  el.textContent = typeof data === "string" ? data : JSON.stringify(data, null, 2);
}

// ── Dashboard ────────────────────────────────────────────────────────────────
async function loadDashboard() {
  const tbody = document.querySelector("#dashFiles tbody");
  tbody.innerHTML = "<tr><td colspan='2' class='tbl-empty'>Loading…</td></tr>";
  try {
    const data = await api("/files");
    const files = data.files || [];
    document.getElementById("statCount").textContent = files.length;
    if (files.length === 0) {
      tbody.innerHTML = "<tr><td colspan='2' class='tbl-empty'>No files found.</td></tr>";
      return;
    }
    tbody.innerHTML = files
      .slice(0, 8)
      .map((key) => {
        const parts = key.split("/");
        const prefix = parts.length > 1 ? parts[0] + "/" : "—";
        return `<tr><td>${key}</td><td>${prefix}</td></tr>`;
      })
      .join("");
  } catch (err) {
    tbody.innerHTML = `<tr><td colspan='2' class='tbl-empty'>${err.message}</td></tr>`;
  }
}

// ── Reports ──────────────────────────────────────────────────────────────────
async function loadReports() {
  const tbody = document.querySelector("#reportsTbl tbody");
  tbody.innerHTML = "<tr><td colspan='3' class='tbl-empty'>Loading…</td></tr>";
  try {
    const data = await api("/files");
    const files = data.files || [];
    if (files.length === 0) {
      tbody.innerHTML = "<tr><td colspan='3' class='tbl-empty'>Bucket is empty.</td></tr>";
      return;
    }
    tbody.innerHTML = files
      .map((key) => {
        const parts = key.split("/");
        const prefix = parts.length > 1 ? parts[0] + "/" : "—";
        return `<tr><td>${key}</td><td>${prefix}</td><td></td></tr>`;
      })
      .join("");
    show("filesOut", data);
  } catch (err) {
    tbody.innerHTML = `<tr><td colspan='3' class='tbl-empty'>${err.message}</td></tr>`;
    show("filesOut", String(err));
  }
}

document.getElementById("refreshBtn").addEventListener("click", loadReports);

// ── Upload ───────────────────────────────────────────────────────────────────
document.getElementById("uploadBtn").addEventListener("click", async () => {
  const out = document.getElementById("uploadOut");
  out.textContent = "Uploading…";
  try {
    const result = await api("/upload", "POST", {
      filename: document.getElementById("filename").value,
      content: document.getElementById("content").value,
    });
    show("uploadOut", result);
  } catch (err) {
    show("uploadOut", String(err));
  }
});

// ── Settings ─────────────────────────────────────────────────────────────────
(function initSettings() {
  const saved = localStorage.getItem(STORAGE_KEY);
  if (saved) document.getElementById("apiBase").value = saved;
})();

document.getElementById("saveApi").addEventListener("click", () => {
  const val = document.getElementById("apiBase").value.trim().replace(/\/$/, "");
  if (!val) { show("connOut", "Please enter a valid API URL."); return; }
  localStorage.setItem(STORAGE_KEY, val);
  show("connOut", { status: "saved", apiBase: val });
  loadDashboard();
});

// ── Init ─────────────────────────────────────────────────────────────────────
activateTab("dashboard");
