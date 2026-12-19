import assert from "node:assert/strict";
import { describe, it } from "node:test";

import {
  castAbsolutePositionSec,
  castStreamTrimmedToResume,
} from "./cast-trimmed.js";
import type { CastSession } from "./cast-session.js";

function session(
  partial: Partial<CastSession>
): Pick<CastSession, "remux" | "resumeSec"> {
  return {
    remux: false,
    resumeSec: 0,
    ...partial,
  };
}

describe("castStreamTrimmedToResume", () => {
  it("is true for remux casts with resume", () => {
    assert.equal(
      castStreamTrimmedToResume(session({ remux: true, resumeSec: 120 })),
      true
    );
  });

  it("is false for HLS playbackUrl without startSec query", () => {
    assert.equal(
      castStreamTrimmedToResume(
        session({
          remux: true,
          resumeSec: 120,
        })
      ),
      true
    );
    assert.equal(
      castStreamTrimmedToResume(session({ remux: true, resumeSec: 0 })),
      false
    );
  });
});

describe("castAbsolutePositionSec", () => {
  it("adds resume offset when stream is trimmed", () => {
    assert.equal(
      castAbsolutePositionSec(
        session({ remux: true, resumeSec: 600 }),
        30
      ),
      630
    );
  });

  it("returns local time when not trimmed", () => {
    assert.equal(
      castAbsolutePositionSec(session({ remux: false, resumeSec: 600 }), 30),
      30
    );
  });
});
