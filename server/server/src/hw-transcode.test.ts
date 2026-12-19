import assert from "node:assert/strict";
import { afterEach, describe, it } from "node:test";

import {
  _resetHwTranscodeProbeForTest,
  buildHwVideoEncodeArgs,
  planCastVideoTranscode,
} from "./hw-transcode.js";

describe("hw-transcode", () => {
  afterEach(() => {
    _resetHwTranscodeProbeForTest();
  });

  it("buildHwVideoEncodeArgs places hwaccel before input", () => {
    const plan = planCastVideoTranscode({
      legacyByName: true,
      probedCodec: "mpeg2video",
    });
    const { inputArgs, outputArgs } = buildHwVideoEncodeArgs(plan);
    if (outputArgs.includes("h264_nvenc")) {
      assert.deepEqual(inputArgs, [
        "-hwaccel",
        "cuda",
        "-hwaccel_output_format",
        "cuda",
      ]);
      assert.ok(outputArgs.includes("h264_nvenc"));
    } else {
      assert.deepEqual(inputArgs, []);
      assert.ok(outputArgs.includes("libx264"));
    }
  });

  it("buildHwVideoEncodeArgs uses CPU decode for piped storage input", () => {
    const plan = planCastVideoTranscode({
      legacyByName: true,
      probedCodec: "mpeg2video",
    });
    const piped = buildHwVideoEncodeArgs(plan, { preferCpuDecode: true });
    if (piped.outputArgs.includes("h264_nvenc")) {
      assert.deepEqual(piped.inputArgs, []);
      assert.ok(
        piped.outputArgs.some((a) => a.includes("yuv420p")),
        "expected yuv420p format filter for CPU decode + NVENC"
      );
    }
  });

  it("buildHwVideoEncodeArgs stream-copies when no encode needed", () => {
    const plan = planCastVideoTranscode({
      legacyByName: false,
      probedCodec: "h264",
    });
    const { inputArgs, outputArgs, usesNvenc } = buildHwVideoEncodeArgs(plan);
    assert.equal(usesNvenc, false);
    assert.deepEqual(inputArgs, []);
    assert.deepEqual(outputArgs, ["-c:v", "copy"]);
  });
});
