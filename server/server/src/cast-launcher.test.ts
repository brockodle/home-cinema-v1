import assert from "node:assert/strict";
import { beforeEach, describe, it } from "node:test";

import {
  _clearCastDiscoveryCacheForTest,
  castSenderAvailable,
  findCastDeviceById,
  isCastCafLaunchFallbackError,
  isCastReceiverNotFoundError,
  parseCastDeviceHostsFromEnv,
} from "./cast-launcher.js";

describe("cast launcher", () => {
  beforeEach(() => {
    _clearCastDiscoveryCacheForTest();
    delete process.env.CAST_DEVICE_HOSTS;
    delete process.env.GOOGLE_CAST_RECEIVER_APP_ID;
    delete process.env.CAST_RECEIVER_APP_ID;
  });

  it("parseCastDeviceHostsFromEnv", () => {
    process.env.CAST_DEVICE_HOSTS =
      "Nest Hub|192.168.1.10,Hisense TV|192.168.1.20";
    const devs = parseCastDeviceHostsFromEnv();
    assert.equal(devs.length, 2);
    assert.equal(devs[0].name, "Nest Hub");
    assert.equal(devs[0].host, "192.168.1.10");
    assert.equal(devs[0].port, 8009);
  });

  it("castSenderAvailable when app id set", () => {
    assert.equal(castSenderAvailable(), false);
    process.env.GOOGLE_CAST_RECEIVER_APP_ID = "32FF9A75";
    assert.equal(castSenderAvailable(), true);
  });

  it("findCastDeviceById", () => {
    const devs = parseCastDeviceHostsFromEnv();
    process.env.CAST_DEVICE_HOSTS = "TV|10.0.0.5";
    const list = parseCastDeviceHostsFromEnv();
    const hit = findCastDeviceById(list, "static:10.0.0.5");
    assert.equal(hit?.host, "10.0.0.5");
    assert.equal(devs.length, 0);
  });

  it("isCastReceiverNotFoundError", () => {
    assert.equal(
      isCastReceiverNotFoundError(new Error("Launch failed. Reason: NOT_FOUND")),
      true
    );
    assert.equal(isCastReceiverNotFoundError(new Error("cast_launch_timeout")), false);
  });

  it("isCastCafLaunchFallbackError", () => {
    assert.equal(
      isCastCafLaunchFallbackError(new Error("Launch failed. Reason: NOT_FOUND")),
      true
    );
    assert.equal(isCastCafLaunchFallbackError(new Error("cast_launch_timeout")), true);
    assert.equal(isCastCafLaunchFallbackError(new Error("cast_connect_timeout")), true);
    assert.equal(
      isCastCafLaunchFallbackError(
        new Error("Launch failed. Reason: CAST_INIT_TIMEOUT")
      ),
      true
    );
    assert.equal(isCastCafLaunchFallbackError(new Error("ffmpeg_missing")), false);
  });
});
