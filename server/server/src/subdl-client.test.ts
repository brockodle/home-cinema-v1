import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { strToU8, zipSync } from "fflate";
import {
  collectCandidatesFromSubtitleRows,
  extractBestSrtFromZipBuffer,
  filterSubdlCandidatesForTvEpisode,
  inferEpisodeRangeFromLabel,
  listSrtsFromZipBuffer,
  mapSubdlUnpackFileToCandidate,
  parseSeasonEpisodeFromZipSrtName,
  subdlArchiveIdFromSubtitleRow,
  subdlArchiveSlugCandidates,
  subdlFileIdFromUnpackPath,
} from "./subdl-client.js";

function zipBuf(files: Record<string, string>): Buffer {
  const entries: Record<string, Uint8Array> = {};
  for (const [name, text] of Object.entries(files)) {
    entries[name] = strToU8(text);
  }
  return Buffer.from(zipSync(entries));
}

describe("subdlArchiveIdFromSubtitleRow", () => {
  it("parses .zip and .rar SubDL URLs", () => {
    assert.deepEqual(
      subdlArchiveIdFromSubtitleRow({
        url: "/subtitle/1504717-2188026.zip",
      }),
      { fileId: "1504717-2188026.zip", downloadKind: "zip" }
    );
    assert.deepEqual(
      subdlArchiveIdFromSubtitleRow({
        url: "/subtitle/1504728-41392.rar?api_key=test",
      }),
      { fileId: "1504728-41392.rar", downloadKind: "rar" }
    );
  });
});

describe("subdlFileIdFromUnpackPath", () => {
  it("parses unpack file paths", () => {
    assert.equal(
      subdlFileIdFromUnpackPath("/subtitle/3197651-3213944/file123"),
      "3197651-3213944/file123"
    );
    assert.equal(
      subdlFileIdFromUnpackPath(
        "https://dl.subdl.com/subtitle/3197651/fileabc"
      ),
      "3197651/fileabc"
    );
  });
});

describe("mapSubdlUnpackFileToCandidate", () => {
  it("maps per-episode unpack rows as direct file downloads", () => {
    const parent = {
      release_name: "Season Pack",
      full_season: true,
      url: "/subtitle/3197651-3213944.zip",
    };
    const file = {
      file_n_id: "file123",
      name: "Show.S01E05.en.srt",
      release_name: "Episode Five",
      season: 1,
      episode: 5,
      language: "EN",
      url: "/subtitle/3197651-3213944/file123",
    };
    const c = mapSubdlUnpackFileToCandidate(parent, file);
    assert.ok(c);
    assert.equal(c!.fileId, "3197651-3213944/file123");
    assert.equal(c!.downloadKind, "file");
    assert.equal(c!.fullSeason, false);
    assert.equal(c!.episode, 5);
    assert.equal(c!.fileName, "Show.S01E05.en.srt");
  });
});

describe("collectCandidatesFromSubtitleRows", () => {
  it("prefers unpack_files over parent season ZIP rows", () => {
    const rows = [
      {
        release_name: "Season Pack",
        name: "Season.Pack.zip",
        url: "/subtitle/3197651-3213944.zip",
        season: 1,
        full_season: true,
        unpack_files: [
          {
            name: "Show.S01E01.en.srt",
            season: 1,
            episode: 1,
            language: "EN",
            url: "/subtitle/3197651-3213944/ep1",
          },
          {
            name: "Show.S01E02.en.srt",
            season: 1,
            episode: 2,
            language: "EN",
            url: "/subtitle/3197651-3213944/ep2",
          },
        ],
      },
    ];
    const candidates = collectCandidatesFromSubtitleRows(rows);
    assert.equal(candidates.length, 2);
    assert.ok(candidates.every((c) => c.downloadKind === "file"));
    assert.ok(candidates.every((c) => !c.fullSeason));
  });

  it("falls back to zip rows when unpack_files is absent", () => {
    const rows = [
      {
        release_name: "Single",
        name: "Movie.en.srt.zip",
        url: "/subtitle/123-456.zip",
        lang: "english",
      },
    ];
    const candidates = collectCandidatesFromSubtitleRows(rows);
    assert.equal(candidates.length, 1);
    assert.equal(candidates[0]!.fileId, "123-456.zip");
    assert.equal(candidates[0]!.downloadKind, "zip");
  });

  it("maps .rar rows from the SubDL API", () => {
    const rows = [
      {
        release_name: "Episodes 16-26",
        name: "SUBDL::star-trek-first-season-41392.zip",
        url: "/subtitle/1504728-41392.rar",
        season: 1,
        episode: 16,
        episode_from: 16,
        episode_end: 26,
        full_season: false,
        lang: "english",
      },
    ];
    const candidates = collectCandidatesFromSubtitleRows(rows);
    assert.equal(candidates.length, 1);
    assert.equal(candidates[0]!.fileId, "1504728-41392.rar");
    assert.equal(candidates[0]!.downloadKind, "rar");
    assert.equal(candidates[0]!.fullSeason, false);
  });
});

describe("subdlArchiveSlugCandidates", () => {
  it("retries .zip when SubDL advertises a missing .rar CDN path", () => {
    assert.deepEqual(subdlArchiveSlugCandidates("2406356-41393.rar"), [
      "2406356-41393.rar",
      "2406356-41393.zip",
      "2406356-41393",
    ]);
  });
});

describe("inferEpisodeRangeFromLabel", () => {
  it("parses Episodes N-M release labels", () => {
    assert.deepEqual(inferEpisodeRangeFromLabel("Episodes 1-15"), {
      from: 1,
      end: 15,
    });
    assert.deepEqual(
      inferEpisodeRangeFromLabel("Episodes 16-26 + 4 extras"),
      { from: 16, end: 26 }
    );
  });
});

describe("filterSubdlCandidatesForTvEpisode", () => {
  it("keeps multi-episode packs whose range covers the target episode", () => {
    const rows = collectCandidatesFromSubtitleRows([
      {
        release_name: "Episodes 1-15",
        name: "pack.zip",
        url: "/subtitle/1-15.zip",
        season: 3,
        episode: 1,
        episode_from: 1,
        episode_end: 15,
        full_season: false,
        lang: "english",
      },
      {
        release_name: "Episodes 16-26",
        name: "pack2.zip",
        url: "/subtitle/16-26.zip",
        season: 3,
        episode: 16,
        episode_from: 16,
        episode_end: 26,
        full_season: false,
        lang: "english",
      },
      {
        release_name: "3x01 only",
        name: "ep1.zip",
        url: "/subtitle/3-1.zip",
        season: 3,
        episode: 1,
        episode_from: 1,
        episode_end: 1,
        full_season: false,
        lang: "english",
      },
      {
        release_name: "Full season",
        name: "season.zip",
        url: "/subtitle/3-all.zip",
        season: 3,
        full_season: true,
        lang: "english",
      },
    ]);
    const for15 = filterSubdlCandidatesForTvEpisode(rows, 3, 15);
    assert.equal(for15.length, 1);
    assert.equal(for15[0]!.release, "Episodes 1-15");

    const for1 = filterSubdlCandidatesForTvEpisode(rows, 3, 1);
    assert.ok(for1.some((c) => c.release === "3x01 only"));
    assert.ok(for1.some((c) => c.release === "Episodes 1-15"));
    assert.ok(!for1.some((c) => c.fullSeason));
  });

  it("infers ranges from release text when API omits episode_from/end", () => {
    const rows = collectCandidatesFromSubtitleRows([
      {
        release_name: "Episodes 1-15 synced",
        name: "pack.zip",
        url: "/subtitle/9-9.zip",
        season: 1,
        episode: 1,
        full_season: false,
        lang: "english",
      },
    ]);
    assert.equal(rows[0]!.episodeFrom, 1);
    assert.equal(rows[0]!.episodeEnd, 15);
    const for3 = filterSubdlCandidatesForTvEpisode(rows, 1, 3);
    assert.equal(for3.length, 1);
  });

  it("falls back to full-season packs when nothing else matches", () => {
    const rows = collectCandidatesFromSubtitleRows([
      {
        release_name: "Complete Season 7",
        name: "s7.zip",
        url: "/subtitle/7-all.zip",
        season: 7,
        full_season: true,
        lang: "english",
      },
    ]);
    const for1 = filterSubdlCandidatesForTvEpisode(rows, 7, 1);
    assert.equal(for1.length, 1);
    assert.equal(for1[0]!.fullSeason, true);
  });
});

describe("parseSeasonEpisodeFromZipSrtName", () => {
  it("parses S01E02 patterns", () => {
    assert.deepEqual(parseSeasonEpisodeFromZipSrtName("Show.S01E02.en.srt"), {
      season: 1,
      episode: 2,
    });
    assert.deepEqual(parseSeasonEpisodeFromZipSrtName("1x3.srt"), {
      season: 1,
      episode: 3,
    });
    assert.deepEqual(
      parseSeasonEpisodeFromZipSrtName(
        "Star Trek The Next Generation [3x15] - Evolution.srt"
      ),
      { season: 3, episode: 15 }
    );
  });

  it("parses episode-only names", () => {
    assert.deepEqual(parseSeasonEpisodeFromZipSrtName("Show.E05.srt"), {
      episode: 5,
    });
  });
});

describe("listSrtsFromZipBuffer", () => {
  it("lists all non-empty SRT entries with parsed season/episode", () => {
    const buf = zipBuf({
      "Show.S01E01.en.srt": "1\n00:00:01,000 --> 00:00:02,000\none",
      "Show.S01E02.en.srt": "1\n00:00:01,000 --> 00:00:02,000\ntwo",
      "readme.txt": "ignore",
    });
    const entries = listSrtsFromZipBuffer(buf);
    assert.equal(entries.length, 2);
    assert.equal(entries[0]!.season, 1);
    assert.equal(entries[0]!.episode, 1);
    assert.match(entries[0]!.text, /one/);
    assert.equal(entries[1]!.episode, 2);
  });
});

describe("extractBestSrtFromZipBuffer", () => {
  it("picks the matching episode file for multi-episode zips", () => {
    const buf = zipBuf({
      "Show.S01E01.en.srt": "1\n00:00:01,000 --> 00:00:02,000\nep1",
      "Show.S01E05.en.srt": "1\n00:00:01,000 --> 00:00:02,000\nep5",
    });
    const text = extractBestSrtFromZipBuffer(buf, {
      seasonNumber: 1,
      episodeNumber: 5,
    });
    assert.match(text, /ep5/);
  });
});
