const API = "/api/retro";

const grid = document.getElementById("grid");
const statusEl = document.getElementById("status");
const searchEl = document.getElementById("search");
const platformEl = document.getElementById("platform");
const rescanBtn = document.getElementById("rescan");

let roms = [];

function formatSize(bytes) {
  if (bytes >= 1024 ** 3) return `${(bytes / 1024 ** 3).toFixed(2)} GB`;
  if (bytes >= 1024 ** 2) return `${(bytes / 1024 ** 2).toFixed(1)} MB`;
  if (bytes >= 1024) return `${(bytes / 1024).toFixed(1)} KB`;
  return `${bytes} B`;
}

function titleFromFilename(name) {
  const i = name.lastIndexOf(".");
  return i > 0 ? name.slice(0, i) : name;
}

function render() {
  const q = searchEl.value.trim().toLowerCase();
  const platform = platformEl.value;
  const filtered = roms.filter((r) => {
    if (platform && r.platform !== platform) return false;
    if (!q) return true;
    return (
      r.filename.toLowerCase().includes(q) ||
      r.relativePath.toLowerCase().includes(q)
    );
  });

  if (filtered.length === 0) {
    grid.innerHTML = '<p class="empty">No ROMs match.</p>';
    return;
  }

  grid.innerHTML = filtered
    .map((r) => {
      const title = titleFromFilename(r.filename);
      const badge =
        r.delivery === "browser"
          ? '<span class="badge browser">In-browser</span>'
          : '<span class="badge download">RetroArch sync</span>';
      const playBtn =
        r.delivery === "browser"
          ? `<a class="primary" href="/retro/play.html?id=${encodeURIComponent(r.id)}">Play</a>`
          : "";
      const downloadBtn = `<a class="secondary" href="${r.streamUrl}" download="${r.filename}">Download</a>`;
      const note =
        r.delivery === "download"
          ? '<span class="meta">Use retro-sync, then open in RetroArch</span>'
          : "";
      return `<article class="card">
        <h2>${escapeHtml(title)}</h2>
        <div class="meta">${badge}${escapeHtml(r.platform)} · ${formatSize(r.size)}</div>
        <div class="meta">${escapeHtml(r.filename)}</div>
        <div class="actions">${playBtn}${downloadBtn}</div>
        ${note}
      </article>`;
    })
    .join("");
}

function escapeHtml(s) {
  return s
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;");
}

function fillPlatforms(list) {
  const platforms = [...new Set(list.map((r) => r.platform))].sort();
  for (const p of platforms) {
    const opt = document.createElement("option");
    opt.value = p;
    opt.textContent = p;
    platformEl.appendChild(opt);
  }
}

async function loadRoms() {
  statusEl.textContent = "Loading…";
  const res = await fetch(`${API}/roms?limit=500`);
  if (!res.ok) throw new Error(`HTTP ${res.status}`);
  const data = await res.json();
  roms = data.roms ?? [];
  fillPlatforms(roms);
  statusEl.textContent = `${roms.length} ROM(s) · scanned ${data.scannedAt ?? ""}`;
  render();
}

async function rescan() {
  rescanBtn.disabled = true;
  statusEl.textContent = "Scanning…";
  try {
    await fetch(`${API}/roms/scan`, { method: "POST" });
    platformEl.length = 1;
    await loadRoms();
  } catch (e) {
    statusEl.textContent = String(e);
  } finally {
    rescanBtn.disabled = false;
  }
}

searchEl.addEventListener("input", render);
platformEl.addEventListener("change", render);
rescanBtn.addEventListener("click", rescan);

loadRoms().catch((e) => {
  statusEl.textContent = `Failed to load: ${e}`;
  grid.innerHTML = '<p class="empty">Could not reach retro-library API.</p>';
});
