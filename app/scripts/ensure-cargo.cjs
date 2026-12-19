/**
 * Tauri needs Rust on PATH. Fails fast with install hints instead of a cryptic cargo error.
 */
const { execSync } = require("child_process");
const fs = require("fs");
const os = require("os");
const path = require("path");

function cargoOnPath() {
  try {
    execSync("cargo --version", { stdio: "pipe" });
    return true;
  } catch {
    return false;
  }
}

if (cargoOnPath()) {
  process.exit(0);
}

const home = os.homedir();
const cargoBin = path.join(home, ".cargo", "bin");
const cargoExe =
  process.platform === "win32"
    ? path.join(cargoBin, "cargo.exe")
    : path.join(cargoBin, "cargo");

console.error("");
if (fs.existsSync(cargoExe)) {
  console.error("Home Cinema desktop: `cargo` is installed but not on your PATH.");
  console.error("");
  console.error(`  Found: ${cargoExe}`);
  console.error("");
  console.error("  Fix (bash/zsh), then open a new terminal:");
  console.error('    export PATH="$HOME/.cargo/bin:$PATH"');
  console.error("");
  console.error("  Or load rustup in this session (only after rustup has created it):");
  console.error('    [ -f "$HOME/.cargo/env" ] && source "$HOME/.cargo/env"');
} else {
  console.error("Home Cinema desktop: the Tauri shell needs Rust (`cargo`) on this machine.");
  console.error("");
  console.error(
    "  On Linux this is a normal native desktop build (GTK/WebKit); Rust is not bundled in the repo."
  );
  console.error("");
  console.error(
    "  Use the web app without Rust: `npm run dev` → open http://localhost:8787 in a browser."
  );
  console.error("");
  console.error("  To build the desktop window, install system deps + Rust:");
  console.error("    https://tauri.app/start/prerequisites/  (Linux → Debian)");
  console.error("    https://rustup.rs/  (then open a new terminal)");
  console.error("");
  console.error("  Step-by-step for Debian/Ubuntu: docs/NATIVE_APP.md#linux-debian--ubuntu");
}
console.error("");
console.error("  Then: `npm run dev` in one terminal, `npm run desktop` in another.");
console.error("");
process.exit(1);
