/**
 * Fail fast on Linux if pkg-config cannot see WebKitGTK / Soup3 (Tauri / wry on Linux).
 */
const { execSync } = require("child_process");
const os = require("os");

if (os.platform() !== "linux") {
  process.exit(0);
}

function hasPkg(name) {
  try {
    execSync(`pkg-config --exists ${name}`, { stdio: "pipe" });
    return true;
  } catch {
    return false;
  }
}

try {
  execSync("command -v pkg-config", { stdio: "pipe", shell: true });
} catch {
  console.error("");
  console.error("Install `pkg-config` first, then WebKitGTK dev packages:");
  console.error("  npm run setup:tauri-linux");
  console.error("");
  process.exit(1);
}

const required = [
  ["javascriptcoregtk-4.1", "JavaScriptCore (WebKitGTK 4.1)"],
  ["libsoup-3.0", "libsoup 3 (HTTP stack for WebKit)"],
  ["webkit2gtk-4.1", "WebKitGTK 4.1"],
];

const missing = required.filter(([id]) => !hasPkg(id));

if (missing.length === 0) {
  process.exit(0);
}

console.error("");
console.error(
  "Tauri build: missing system dev libraries (pkg-config cannot see them yet):"
);
for (const [, label] of missing) {
  console.error(`  - ${label}`);
}
console.error("");
console.error("  Debian/Ubuntu — install once (sudo password required):");
console.error("    npm run setup:tauri-linux");
console.error("  or:");
console.error("    bash scripts/install-tauri-linux-deps.sh");
console.error("");
console.error(
  "  Need Ubuntu 22.04+ (or Debian 12+) for WebKitGTK 4.1; older releases use 4.0 only."
);
console.error("  Details: docs/NATIVE_APP.md#linux-debian--ubuntu");
console.error("");
process.exit(1);
