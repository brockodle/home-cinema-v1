import { describe, it } from "node:test";
import assert from "node:assert/strict";
import { parseVdf, vdfChildString, vdfRootInner } from "./steam-vdf-parser.js";

const libraryFoldersFixture = `
"libraryfolders"
{
\t"0"
\t{
\t\t"path"\t\t"/home/user/.local/share/Steam"
\t}
\t"1"
\t{
\t\t"path"\t\t"/mnt/games/SteamLibrary"
\t}
}
`;

const appManifestFixture = `
"AppState"
{
\t"appid"\t\t"730"
\t"universe"\t\t"1"
\t"name"\t\t"Counter-Strike 2"
\t"StateFlags"\t\t"4"
\t"installdir"\t\t"Counter-Strike Global Offensive"
}
`;

describe("steam-vdf-parser", () => {
  it("parses libraryfolders.vdf paths", () => {
    const parsed = parseVdf(libraryFoldersFixture);
    const root = vdfRootInner(parsed);
    const p0 = vdfChildString(root["0"] as Record<string, unknown>, "path");
    assert.equal(p0, "/home/user/.local/share/Steam");
    const p1 = vdfChildString(root["1"] as Record<string, unknown>, "path");
    assert.equal(p1, "/mnt/games/SteamLibrary");
  });

  it("parses appmanifest fields", () => {
    const parsed = parseVdf(appManifestFixture);
    const state = vdfRootInner(parsed);
    assert.equal(vdfChildString(state, "appid"), "730");
    assert.equal(vdfChildString(state, "name"), "Counter-Strike 2");
    assert.equal(vdfChildString(state, "installdir"), "Counter-Strike Global Offensive");
    assert.equal(vdfChildString(state, "StateFlags"), "4");
  });
});
