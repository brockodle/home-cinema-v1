import assert from "node:assert/strict";
import { describe, it } from "node:test";
import type { LibraryRootEntry } from "./library-config.js";
import {
  filterOrphanSmbRootPathScanWarnings,
  filterStaleSmbLoginScanWarnings,
  mergeScanWarningsAfterRootResolve,
  scanWarningLooksLikeSmbRootPathIssue,
} from "./catalog-scan-warnings.js";

function rootEntry(
  id: number,
  label: string,
  libraryCategory?: LibraryRootEntry["libraryCategory"]
): LibraryRootEntry {
  return {
    id,
    label,
    url: "smb://h/s",
    backend: "smb",
    root: { host: "h", share: "s", basePath: "/" },
    ...(libraryCategory != null ? { libraryCategory } : {}),
  };
}

describe("catalog-scan-warnings", () => {
  it("detects SMB root path issue lines", () => {
    assert.equal(
      scanWarningLooksLikeSmbRootPathIssue(
        'usbshare3-2 › Movies: no folder matching "Movies" under "/"'
      ),
      true
    );
    assert.equal(
      scanWarningLooksLikeSmbRootPathIssue(
        "No video or audio files found under the configured smb:// roots."
      ),
      false
    );
  });

  it("drops path warnings whose label is not in the current root list", () => {
    const prev = [
      'usbshare3-2 › Movies: no folder matching "Movies" under "/" on share "usbshare3-2"',
      "usbshare3-2 › TV Shows: unrelated note",
    ];
    const roots = [rootEntry(0, "usbshare3-2 › TV Shows", "tv")];
    const f = filterOrphanSmbRootPathScanWarnings(prev, roots);
    assert.deepEqual(f, ["usbshare3-2 › TV Shows: unrelated note"]);
  });

  it("filterStaleSmbLoginScanWarnings drops login errors for hosts not in roots", () => {
    const roots = [rootEntry(0, "nas › Movies")];
    const smbRoot = roots[0]!;
    assert.equal(smbRoot.backend, "smb");
    smbRoot.url = "smb://device.example/usbshare2/Movies";
    smbRoot.root.host = "device.example";
    const w = [
      'usbshare2 › Movies: SMB login failed for synoplexia.local (share "usbshare2"): ENOTFOUND',
      'usbshare2 › Movies: SMB login failed for device.example (share "usbshare2"): timeout',
    ];
    const f = filterStaleSmbLoginScanWarnings(w, roots);
    assert.equal(f.length, 1);
    assert.ok(f[0]!.includes("device.example"));
  });

  it("mergeScanWarningsAfterRootResolve replaces old path lines and keeps other hints", () => {
    const existing = [
      'usbshare3-2 › Movies: no folder matching "Movies"',
      "No video or audio files found under the configured smb:// roots.",
    ];
    const fromResolve = ['usbshare3-2 › TV Shows: SMB path "/TV" → "/Tv" (matched on share)'];
    const m = mergeScanWarningsAfterRootResolve(existing, fromResolve);
    assert.ok(m?.some((x) => x.includes("matched on share")));
    assert.ok(m?.some((x) => x.includes("No video or audio")));
    assert.ok(!m?.some((x) => x.includes("usbshare3-2 › Movies")));
  });
});
