import { expect, test } from "bun:test";
import { existsSync } from "node:fs";
import { mkdtemp, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { IS_WINDOWS } from "../src/core/platform";
import { clearLockedMetadataCache, windowsDu, windowsLockedFileSize } from "../src/core/windows/scan";

const windowsTest = IS_WINDOWS ? test : test.skip;

const lockedRootCandidates = [
  "C:\\pagefile.sys",
  "D:\\pagefile.sys",
  "C:\\hiberfil.sys",
  "C:\\swapfile.sys",
  "D:\\swapfile.sys",
];

async function findPresentLockedRootFile(): Promise<{ path: string; size: number } | null> {
  for (const candidate of lockedRootCandidates) {
    clearLockedMetadataCache();
    const size = await windowsLockedFileSize(candidate);
    if (size !== null && size > 0) return { path: candidate, size };
  }
  return null;
}

windowsTest("reads directory-listing metadata for a file path", async () => {
  const dir = await mkdtemp(join(tmpdir(), "fix-storage-locked-"));
  try {
    const file = join(dir, "sample.sys");
    await writeFile(file, Buffer.alloc(12345, 1));
    clearLockedMetadataCache();
    const size = await windowsLockedFileSize(file);
    expect(size).toBe(12345);
  } finally {
    await rm(dir, { recursive: true, force: true });
  }
});

windowsTest("reads locked root-file metadata without opening the file when present", async () => {
  const locked = await findPresentLockedRootFile();
  // Some Windows runners keep the paging file on another volume or omit it.
  if (!locked) return;
  clearLockedMetadataCache();
  const size = await windowsLockedFileSize(locked.path);
  expect(size).toBe(locked.size);
  expect(size ?? 0).toBeGreaterThan(0);
  const measured = await windowsDu(locked.path);
  expect(measured.denied).toBe(false);
  expect(measured.bytes).toBe(locked.size);
});

windowsTest("reads a locked child file through a cached directory listing", async () => {
  const eventLog = "C:\\Windows\\System32\\winevt\\Logs\\Application.evtx";
  if (!existsSync(eventLog)) return;
  clearLockedMetadataCache();
  const size = await windowsLockedFileSize(eventLog);
  expect(size).not.toBeNull();
  expect(size ?? 0).toBeGreaterThan(0);
});
