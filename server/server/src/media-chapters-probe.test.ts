import assert from "node:assert/strict";
import { describe, it } from "node:test";
import {
  inferCreditStartSec,
  parseChaptersFromFfprobeRoot,
} from "./media-chapters-probe.js";

describe("parseChaptersFromFfprobeRoot", () => {
  it("parses chapter start/end/title", () => {
    const chapters = parseChaptersFromFfprobeRoot({
      chapters: [
        {
          start_time: "0.000000",
          end_time: "120.000000",
          tags: { title: "Opening" },
        },
        {
          start_time: "2400.000000",
          end_time: "2580.000000",
          tags: { title: "Ending Credits" },
        },
      ],
    });
    assert.equal(chapters.length, 2);
    assert.equal(chapters[1]!.title, "Ending Credits");
    assert.equal(chapters[1]!.startSec, 2400);
  });
});

describe("inferCreditStartSec", () => {
  it("picks last credit chapter in second half", () => {
    const chapters = parseChaptersFromFfprobeRoot({
      chapters: [
        {
          start_time: "100.0",
          end_time: "200.0",
          tags: { title: "Credits" },
        },
        {
          start_time: "2400.0",
          end_time: "2580.0",
          tags: { title: "Ending Credits" },
        },
      ],
    });
    assert.equal(inferCreditStartSec(chapters, 2580), 2400);
  });

  it("ignores intro-like chapters", () => {
    const chapters = parseChaptersFromFfprobeRoot({
      chapters: [
        {
          start_time: "1500.0",
          end_time: "1600.0",
          tags: { title: "Opening Credits" },
        },
      ],
    });
    assert.equal(inferCreditStartSec(chapters, 1800), null);
  });

  it("ignores credit chapters before midpoint", () => {
    const chapters = parseChaptersFromFfprobeRoot({
      chapters: [
        {
          start_time: "100.0",
          end_time: "200.0",
          tags: { title: "Credits" },
        },
      ],
    });
    assert.equal(inferCreditStartSec(chapters, 1800), null);
  });
});
