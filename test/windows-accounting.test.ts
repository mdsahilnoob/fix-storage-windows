import { expect, test } from "bun:test";
import { existsSync } from "node:fs";
import { IS_WINDOWS } from "../src/core/platform";
import { clearLockedMetadataCache, windowsDu, windowsLockedFileSize } from "../src/core/windows/scan";

const pagefile = "C:\\pagefile.sys";
const windowsTest = IS_WINDOWS ? test : test.skip;

windowsTest("reads locked root-file metadata without opening the file", async () => {
  clearLockedMetadataCache();
  const size = await windowsLockedFileSize(pagefile);
  expect(size).not.toBeNull();
  expect(size ?? 0).toBeGreaterThan(0);
  const measured = await windowsDu(pagefile);
  expect(measured.denied).toBe(false);
  expect(measured.bytes).toBe(size ?? 0);
});

windowsTest("reads a locked child file through a cached directory listing", async () => {
  const eventLog = "C:\\Windows\\System32\\winevt\\Logs\\Application.evtx";
  if (!existsSync(eventLog)) return;
  clearLockedMetadataCache();
  const size = await windowsLockedFileSize(eventLog);
  expect(size).not.toBeNull();
  expect(size ?? 0).toBeGreaterThan(0);
});
