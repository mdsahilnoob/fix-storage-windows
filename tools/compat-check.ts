import { spawnSync } from "node:child_process";
import { existsSync, promises as fsp } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { demoDrives, demoLayout } from "../src/core/demo";
import { startRustScan } from "../src/core/rust-scan";
import {
  launchRustScanner,
  type RustScanRequest,
  type RustScannerHandle,
} from "../src/core/rust-scanner";
import { diskSpace, type ScanSnapshot } from "../src/core/scan";

const rustExe = join(import.meta.dir, "..", "scanner-rust", "target", "release", "fix-storage-scanner-rust.exe");
const user = spawnSync("whoami", [], { encoding: "utf8" }).stdout.trim();

function layoutFor(root: string) {
  const drive = { ...demoDrives()[0], mount: root, capacity: 1_000_000_000, freeSpace: 900_000_000 };
  return { ...demoLayout(drive), roots: [{ path: root, category: "documents" as const }] };
}

async function volumeFor(root: string) {
  const drive = { ...demoDrives()[0], mount: root, capacity: 1_000_000_000, freeSpace: 900_000_000 };
  const space = await diskSpace(drive);
  return { id: drive.id, mount: drive.mount, totalBytes: space.total, usedBytes: space.used, availableBytes: space.available };
}

async function scan(root: string, options: { batchSize?: number; threads?: number; cancelAfterMs?: number } = {}) {
  const { cancelAfterMs, ...scannerOptions } = options;
  let handle: ReturnType<typeof startRustScan> | null = null;
  let updates = 0;
  const started = performance.now();
  handle = startRustScan(layoutFor(root), () => { updates++; }, { executable: rustExe, ...scannerOptions });
  if (cancelAfterMs !== undefined) {
    setTimeout(() => handle?.cancel(), cancelAfterMs);
  }
  const snapshot = await handle.done;
  return { snapshot, updates, elapsedMs: performance.now() - started };
}

async function request(root: string): Promise<RustScanRequest> {
  return {
    type: "scan_request",
    schemaVersion: "1.0",
    requestId: `compat-${Date.now()}-${Math.random().toString(16).slice(2)}`,
    roots: [{ path: root, category: "documents" }],
    skipPaths: [],
    foreignPaths: [],
    volume: await volumeFor(root),
    options: { batchSize: 200, threads: 6, collectEntries: true },
  };
}

function sensitive(snapshot: ScanSnapshot) {
  return {
    phase: snapshot.phase,
    measured: snapshot.measured,
    files: Object.values(snapshot.items).reduce((total, list) => total + list.filter((item) => !item.dir).length, 0),
    directories: Object.values(snapshot.items).reduce((total, list) => total + list.filter((item) => item.dir).length, 0),
    blocked: snapshot.blocked.slice(0, 10),
    blockedCount: snapshot.blocked.length,
  };
}

function icacls(args: string[]) {
  return spawnSync("icacls", args, { encoding: "utf8" });
}

function denyRead(path: string, permissions: string) {
  return icacls([path, "/deny", `${user}:${permissions}`]);
}

function restoreAccess(path: string) {
  icacls([path, "/remove:d", user]);
  icacls([path, "/grant", `${user}:(OI)(CI)F`]);
}

const results: Record<string, unknown> = {};

async function main() {
  if (!existsSync(rustExe)) throw new Error(`missing Rust executable: ${rustExe}`);
  const root = await fsp.mkdtemp(join(tmpdir(), "fix-storage-compat-"));
  const cleanup: string[] = [];
  try {
    // Unicode and an extended-length path.
    const unicode = join(root, "unicode-ダウンロード-данные");
    await fsp.mkdir(unicode, { recursive: true });
    await fsp.writeFile(join(unicode, "café-文件.txt"), "x");
    let long = join(root, "long");
    for (let index = 0; index < 20; index++) long = join(long, `segment-${String(index).padStart(2, "0")}-${"a".repeat(12)}`);
    let longPathError = "";
    try {
      const longFs = `\\\\?\\${long}`;
      await fsp.mkdir(longFs, { recursive: true });
      await fsp.writeFile(join(longFs, "deep.txt"), "abc");
    } catch (error) {
      longPathError = error instanceof Error ? error.message : String(error);
    }
    const unicodeScan = await scan(root);
    results.longPathError = longPathError;
    results.unicodeLong = { ...sensitive(unicodeScan.snapshot), elapsedMs: unicodeScan.elapsedMs };

    // Junction and symlink (if the current Windows policy permits it).
    const links = join(root, "links");
    await fsp.mkdir(join(links, "target"), { recursive: true });
    await fsp.writeFile(join(links, "target", "target.bin"), Buffer.alloc(32, 3));
    const junction = spawnSync("cmd", ["/c", "mklink", "/J", join(links, "junction"), join(links, "target")], { encoding: "utf8" });
    const symlinkDir = spawnSync("cmd", ["/c", "mklink", "/D", join(links, "symlink-dir"), join(links, "target")], { encoding: "utf8" });
    const symlinkFile = spawnSync("cmd", ["/c", "mklink", join(links, "symlink-file"), join(links, "target", "target.bin")], { encoding: "utf8" });
    const linkScan = await scan(links);
    results.links = {
      ...sensitive(linkScan.snapshot),
      junctionCreated: junction.status === 0,
      symlinkDirCreated: symlinkDir.status === 0,
      symlinkFileCreated: symlinkFile.status === 0,
      kinds: linkScan.snapshot.items.documents.map((item) => item.kind),
    };

    // Real ACL-denied directory and file. Only the disposable fixture is changed.
    const acl = join(root, "acl");
    const deniedDir = join(acl, "denied-dir");
    const deniedFile = join(acl, "denied-file.bin");
    await fsp.mkdir(deniedDir, { recursive: true });
    await fsp.writeFile(join(deniedDir, "inside.bin"), Buffer.alloc(64, 4));
    await fsp.writeFile(deniedFile, Buffer.alloc(64, 4));
    await fsp.writeFile(join(acl, "visible.bin"), Buffer.alloc(64, 4));
    cleanup.push(deniedDir, deniedFile, acl);
    const denyDirResult = denyRead(deniedDir, "(RD)");
    const denyFileResult = denyRead(deniedFile, "(R)");
    const aclScan = await scan(acl);
    results.acl = {
      ...sensitive(aclScan.snapshot),
      denyDirectoryExit: denyDirResult.status,
      denyFileExit: denyFileResult.status,
      directoryBlocked: aclScan.snapshot.blocked.some((path) => path.toLowerCase().includes("denied-dir")),
      deniedFileListed: Object.values(aclScan.snapshot.items).some((list) =>
        list.some((item) => item.path.toLowerCase().includes("denied-file")),
      ),
    };
    restoreAccess(deniedDir);
    restoreAccess(deniedFile);

    // Concurrent creation/deletion while a scan is running.
    const churn = join(root, "churn");
    await fsp.mkdir(join(churn, "stable"), { recursive: true });
    await fsp.mkdir(join(churn, "moving"), { recursive: true });
    for (let index = 0; index < 2000; index++) {
      await fsp.writeFile(join(churn, "stable", `stable-${index}.bin`), Buffer.alloc(64, 5));
      await fsp.writeFile(join(churn, "moving", `moving-${index}.bin`), Buffer.alloc(64, 5));
    }
    const churnScan = scan(churn, { batchSize: 10 });
    let created = 0;
    let removed = 0;
    for (let index = 0; index < 200; index++) {
      await fsp.writeFile(join(churn, "moving", `new-${index}.bin`), Buffer.alloc(64, 5));
      created++;
      if (index % 2 === 0) {
        await fsp.rm(join(churn, "moving", `moving-${index}.bin`), { force: true });
        removed++;
      }
    }
    const churned = await churnScan;
    results.concurrent = {
      ...sensitive(churned.snapshot),
      created,
      removed,
      elapsedMs: churned.elapsedMs,
    };

    // Cooperative cancellation with batch size 1.
    const cancelRoot = join(root, "cancel");
    await fsp.mkdir(cancelRoot, { recursive: true });
    for (let index = 0; index < 4000; index++) {
      await fsp.writeFile(join(cancelRoot, `file-${index}.bin`), Buffer.alloc(64, 6));
    }
    const cancelled = await scan(cancelRoot, { batchSize: 1, cancelAfterMs: 20 });
    let cancelHandle: RustScannerHandle;
    let cancelRequestedAt = 0;
    let cancelTerminalAt = 0;
    let cancelEntries = 0;
    const adapterCancelStarted = performance.now();
    cancelHandle = launchRustScanner(await request(cancelRoot), {
      executable: rustExe,
      retainEntries: false,
      timeoutMs: 30_000,
      onEvent: (event) => {
        const value = event as { type?: string; entries?: unknown[] };
        if (value.type === "entries_batch" && cancelRequestedAt === 0) {
          cancelEntries = Array.isArray(value.entries) ? value.entries.length : 0;
          cancelRequestedAt = performance.now();
          cancelHandle.cancel();
        } else if (value.type === "scan_cancelled") {
          cancelTerminalAt = performance.now();
        }
      },
    });
    const adapterCancelled = await cancelHandle.result;
    results.cancellation = {
      ...sensitive(cancelled.snapshot),
      elapsedMs: cancelled.elapsedMs,
      updates: cancelled.updates,
      adapterPhase: adapterCancelled.phase,
      adapterEntriesObserved: cancelEntries,
      adapterCancelLatencyMs: cancelTerminalAt > 0 ? cancelTerminalAt - cancelRequestedAt : null,
      adapterElapsedMs: performance.now() - adapterCancelStarted,
    };

    // Abrupt child termination must reject, not report completed.
    let abrupt: RustScannerHandle;
    abrupt = launchRustScanner(await request(cancelRoot), {
      executable: rustExe,
      timeoutMs: 30_000,
      onEvent: (event) => {
        const value = event as { type?: string };
        if (value.type === "entries_batch") setTimeout(() => abrupt.kill(), 5);
      },
    });
    const abruptStarted = performance.now();
    let abruptError = "";
    try {
      await abrupt.result;
    } catch (error) {
      abruptError = error instanceof Error ? error.message : String(error);
    }
    results.abruptTermination = { error: abruptError, elapsedMs: performance.now() - abruptStarted };

    // Mount-point / disconnected-volume capability. Creation requires elevation
    // and an actual volume; this process is deliberately non-elevated.
    results.volumeMounts = {
      elevated: false,
      attempted: false,
      reason: "creating or disconnecting a real volume mount point requires administrator elevation and a disposable volume",
    };

    results.environment = {
      platform: process.platform,
      arch: process.arch,
      windowsBuild: spawnSync("cmd", ["/c", "ver"], { encoding: "utf8" }).stdout.trim(),
      user,
      rustExe,
      rustExeBytes: (await fsp.stat(rustExe)).size,
    };
  } finally {
    for (const path of cleanup.reverse()) restoreAccess(path);
    await fsp.rm(root, { recursive: true, force: true }).catch((error) => {
      results.cleanupError = String(error);
    });
  }
  console.log(JSON.stringify(results, null, 2));
}

void main().catch((error) => {
  console.error(error);
  process.exit(1);
});
