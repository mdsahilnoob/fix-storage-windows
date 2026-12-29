import { afterEach, expect, test } from "bun:test";
import { existsSync, promises as fsp } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { demoDrives, demoLayout } from "../src/core/demo";
import { IS_WINDOWS } from "../src/core/platform";
import { startRustScan } from "../src/core/rust-scan";

const executable = join(import.meta.dir, "..", "scanner-rust", "target", "release", "fix-storage-scanner-rust.exe");
const available = IS_WINDOWS && existsSync(executable);
const rustTest = available ? test : test.skip;
let root = "";

afterEach(async () => {
  if (root) await fsp.rm(root, { recursive: true, force: true }).catch(() => undefined);
  root = "";
});

rustTest("converts a Rust scan into a complete ScanSnapshot", async () => {
  root = await fsp.mkdtemp(join(tmpdir(), "fix-storage-rust-scan-"));
  await fsp.mkdir(join(root, "sub"));
  await fsp.writeFile(join(root, "a.bin"), Buffer.alloc(1000, 7));
  await fsp.writeFile(join(root, "sub", "b.bin"), Buffer.alloc(2000, 7));
  const drive = { ...demoDrives()[0], mount: root, capacity: 1_000_000_000, freeSpace: 900_000_000 };
  const layout = { ...demoLayout(drive), roots: [{ path: root, category: "documents" as const }] };
  const updates: number[] = [];
  let metrics: { entries: number; bytesTransferred: number } | null = null;
  let runtimePeak = 0;
  const handle = startRustScan(layout, (snapshot) => updates.push(snapshot.measured), {
    executable,
    batchSize: 10,
    threads: 2,
    onMetrics: (adapterMetrics, runtime) => {
      metrics = adapterMetrics;
      runtimePeak = runtime?.peakRssBytes ?? 0;
    },
  });
  const scan = await handle.done;

  expect(scan.phase).toBe("completed");
  expect(scan.measured).toBe(3000);
  expect(scan.sizes.documents).toBe(3000);
  expect(scan.items.documents).toHaveLength(2);
  expect(updates.some((measured) => measured > 0)).toBe(true);
  expect(metrics?.entries).toBe(2);
  expect(metrics?.bytesTransferred).toBeGreaterThan(0);
  expect(runtimePeak).toBeGreaterThan(0);
});

rustTest("maps hidden dot folders to the layout hidden category", async () => {
  root = await fsp.mkdtemp(join(tmpdir(), "fix-storage-rust-hidden-"));
  await fsp.mkdir(join(root, ".hidden"));
  await fsp.writeFile(join(root, ".hidden", "a.bin"), Buffer.alloc(100, 7));
  await fsp.writeFile(join(root, "visible.bin"), Buffer.alloc(200, 7));
  const drive = { ...demoDrives()[0], mount: root, capacity: 1_000_000_000, freeSpace: 900_000_000 };
  const layout = {
    ...demoLayout(drive),
    roots: [{ path: root, category: "documents" as const, hidden: "developer" as const }],
  };
  const scan = await startRustScan(layout, () => {}, { executable }).done;
  expect(scan.phase).toBe("completed");
  expect(scan.sizes.documents).toBe(200);
  expect(scan.sizes.developer).toBe(100);
  expect(scan.items.developer[0]?.path).toContain(".hidden");
});

rustTest("streams progress and partial directory results before completion", async () => {
  root = await fsp.mkdtemp(join(tmpdir(), "fix-storage-rust-progress-"));
  await fsp.mkdir(join(root, "alpha"));
  await fsp.writeFile(join(root, "alpha", "a.bin"), Buffer.alloc(1000, 7));
  await fsp.mkdir(join(root, "beta"));
  await fsp.writeFile(join(root, "beta", "b.bin"), Buffer.alloc(2000, 7));
  const drive = { ...demoDrives()[0], mount: root, capacity: 1_000_000_000, freeSpace: 900_000_000 };
  const layout = { ...demoLayout(drive), roots: [{ path: root, category: "documents" as const }] };
  const snapshots: Array<{ phase: string; current: string; measured: number }> = [];
  const scan = await startRustScan(
    layout,
    (snapshot) => snapshots.push({ phase: snapshot.phase, current: snapshot.current, measured: snapshot.measured }),
    { executable, batchSize: 200, threads: 2 },
  ).done;

  expect(scan.phase).toBe("completed");
  const scanning = snapshots.filter((snapshot) => snapshot.phase === "scanning");
  expect(scanning.some((snapshot) => snapshot.current.toLowerCase() === root.toLowerCase())).toBe(true);
  expect(scanning.some((snapshot) => snapshot.current.toLowerCase() === root.toLowerCase() && snapshot.measured > 0)).toBe(true);
});

rustTest("scans apps roots before other categories to populate the initial view early", async () => {
  root = await fsp.mkdtemp(join(tmpdir(), "fix-storage-rust-order-"));
  const docsRoot = join(root, "docs");
  const appsRoot = join(root, "apps");
  await fsp.mkdir(docsRoot);
  await fsp.mkdir(appsRoot);
  await fsp.writeFile(join(docsRoot, "note.txt"), Buffer.alloc(100, 7));
  await fsp.writeFile(join(appsRoot, "app.bin"), Buffer.alloc(200, 7));
  const drive = { ...demoDrives()[0], mount: root, capacity: 1_000_000_000, freeSpace: 900_000_000 };
  const layout = {
    ...demoLayout(drive),
    roots: [
      { path: docsRoot, category: "documents" as const },
      { path: appsRoot, category: "apps" as const },
    ],
  };
  const snapshots: Array<{ phase: string; current: string; sizes: Record<string, number> }> = [];
  const scan = await startRustScan(
    layout,
    (snapshot) => snapshots.push({ phase: snapshot.phase, current: snapshot.current, sizes: snapshot.sizes }),
    { executable, batchSize: 200, threads: 2 },
  ).done;

  expect(scan.phase).toBe("completed");
  const firstRoot = snapshots.find((snapshot) => snapshot.phase === "scanning" && snapshot.current && snapshot.current === appsRoot);
  expect(firstRoot).toBeDefined();
  expect(snapshots.some((snapshot) => snapshot.phase === "scanning" && snapshot.current === docsRoot)).toBe(true);
  expect(scan.sizes.apps).toBe(200);
  expect(scan.sizes.documents).toBe(100);
});

rustTest("propagates Rust cancellation into the ScanSnapshot phase", async () => {
  root = await fsp.mkdtemp(join(tmpdir(), "fix-storage-rust-cancel-"));
  await fsp.writeFile(join(root, "a.bin"), Buffer.alloc(100, 7));
  const drive = { ...demoDrives()[0], mount: root, capacity: 1_000_000_000, freeSpace: 900_000_000 };
  const layout = { ...demoLayout(drive), roots: [{ path: root, category: "documents" as const }] };
  const handle = startRustScan(layout, () => {}, { executable, batchSize: 1 });
  handle.cancel();
  const scan = await handle.done;
  expect(scan.phase).toBe("cancelled");
});
