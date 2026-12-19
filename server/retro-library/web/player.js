const API = "/api/retro";
const params = new URLSearchParams(location.search);
const id = params.get("id");
const titleEl = document.getElementById("title");
const errorEl = document.getElementById("error");
const gameEl = document.getElementById("game");

async function main() {
  if (!id) {
    showError("Missing ROM id.");
    return;
  }

  const res = await fetch(`${API}/roms/${encodeURIComponent(id)}`);
  if (!res.ok) {
    showError(`ROM not found (${res.status}).`);
    return;
  }

  const rom = await res.json();
  if (rom.delivery !== "browser" || !rom.emulatorJsCore) {
    showError(
      `${rom.filename} is too large or unsupported in-browser. Download it and use retro-sync + RetroArch.`
    );
    return;
  }

  titleEl.textContent = rom.filename;
  await fetch(`${API}/roms/${encodeURIComponent(id)}/launch`, { method: "POST" });

  window.EJS_player = "#game";
  window.EJS_core = rom.emulatorJsCore;
  window.EJS_gameUrl = rom.streamUrl;
  window.EJS_pathtodata = "https://cdn.emulatorjs.org/stable/data/";
  window.EJS_startOnLoaded = true;
  window.EJS_color = "#6c5ce7";

  const script = document.createElement("script");
  script.src = "https://cdn.emulatorjs.org/stable/data/loader.js";
  script.onerror = () => showError("Failed to load EmulatorJS from CDN.");
  document.body.appendChild(script);
}

function showError(msg) {
  gameEl.hidden = true;
  errorEl.hidden = false;
  errorEl.textContent = msg;
  titleEl.textContent = "Cannot play";
}

main().catch((e) => showError(String(e)));
