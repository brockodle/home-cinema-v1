import assert from "node:assert/strict";
import { describe, it } from "node:test";

import { dmrMediaDurationSec } from "./cast-dmr-duration.js";
import type { CastSession } from "./cast-session.js";

function session(
  partial: Partial<CastSession> & Pick<CastSession, "fileDurationSec">
): CastSession {
  return {
    sessionId: "s1",
    updatedAt: "",
    apiBase: "http://x",
    root: 0,
    path: "a.mkv",
    title: "a",
    subtitle: "",
    posterUrl: null,
    resumeSec: 0,
    durationSec: partial.fileDurationSec,
    remux: false,
    streamMode: "progressive",
    hlsUrl: null,
    progressiveRemuxUrl: null,
    transcodeState: "ready",
    playbackUrl: "http://x/a",
    queue: [],
    state: "playing",
    positionSec: 0,
    errorMessage: null,
    audioIndex: null,
    subtitleIndex: null,
    ...partial,
  };
}

describe("dmrMediaDurationSec", () => {
  it("returns full file duration when not resuming", () => {
    assert.equal(dmrMediaDurationSec(session({ fileDurationSec: 3600 })), 3600);
  });

  it("subtracts resume offset for remux casts", () => {
    assert.equal(
      dmrMediaDurationSec(
        session({ fileDurationSec: 3600, remux: true, resumeSec: 600 })
      ),
      3000
    );
  });

  it("returns undefined when file duration unknown", () => {
    assert.equal(
      dmrMediaDurationSec(session({ fileDurationSec: null })),
      undefined
    );
  });
});
