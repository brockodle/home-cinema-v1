import { describe, expect, it } from "vitest";
import { isStorageMissingError } from "./storage-missing-error.js";

describe("isStorageMissingError", () => {
  it("detects Node ENOENT messages", () => {
    expect(isStorageMissingError(new Error("ENOENT: no such file or directory"))).toBe(
      true
    );
    expect(isStorageMissingError(new Error("No such file"))).toBe(true);
  });

  it("detects SMB STATUS_OBJECT_NAME_NOT_FOUND", () => {
    expect(
      isStorageMissingError({
        header: { status: 0xc0000034 },
      })
    ).toBe(true);
  });

  it("ignores auth failures", () => {
    expect(isStorageMissingError(new Error("LogonFailure"))).toBe(false);
    expect(isStorageMissingError(new Error("connect_timeout"))).toBe(false);
  });
});
