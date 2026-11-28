import { existsSync } from "node:fs";
import { join } from "node:path";
import { CATEGORIES, type CategoryId } from "../src/core/categories";
import { demoDrives, demoLayout } from "../src/core/demo";
import { startRustScan } from "../src/core/rust-scan";
import {
  launchRustScanner,
  type RustRuntimeStats,
  type RustScanMetrics,
  type RustScanRequest,
} from "../src/core/rust-scanner";
import { diskSpace, type Item } from "../src/core/scan";

const [mode, root, countText] = process.argv.slice(2);
if ((mode !== "legacy" && mode !== "canonical") || !root || !countText) {
  throw new Error("usage: memory-child.ts legacy|canonical <root> <count>");
}
const count = Number(countText);
const rustExe = join(import.meta.dir, "..", "scanner-rust", "target", "release", "fix-storage-scanner-rust.exe");
const goFile = process.env.FIX_STORAGE_BENCH_GO;

const delay = (ms: number) => new Promise((resolve) => setTimeout(resolve, ms));

if (goFile) {
  const deadline = Date.now() + 30_000;
  while (!existsSync(goFile)) {
    if (Date.now() > deadline) throw new Error("benchmark start handshake timed out");
    await delay(10);
  }
}

function emptyItems(): Record<CategoryId, Item[]> {
  const result = {} as Record<CategoryId, Item[]>;
  for (const category of CATEGORIES) result[category.id] = [];
  return result;
}

const drive = { ...demoDrives()[0], mount: root, capacity: 1_000_000_000, freeSpace: 900_000_000 };
const layout = { ...demoLayout(drive), roots: [{ path: root, category: "documents" as const }] };
const space = await diskSpace(drive);
const volume = {
  id: drive.id,
  mount: drive.mount,
  totalBytes: space.total,
  usedBytes: space.used,
  availableBytes: space.available,
};
let metrics: RustScanMetrics | null = null;
let runtime: RustRuntimeStats | null = null;
let snapshotItems = 0;
let adapterEntries = 0;
const startedAt = performance.now();
let result: unknown;

if (mode === "legacy") {
  // Earlier integration: retain the adapter's result entries and also build a
  // second category/snapshot entry structure.
  const request: RustScanRequest = {
    type: "scan_request",
    schemaVersion: "1.0",
    requestId: `memory-legacy-${count}`,
    roots: [{ path: root, category: "documents" }],
    skipPaths: [],
    foreignPaths: [],
    volume,
    options: { batchSize: 200, threads: 6, collectEntries: true },
  };
  const handle = launchRustScanner(request, {
    executable: rustExe,
    timeoutMs: 180_000,
    onEvent: (event) => {
      const value = event as { type?: string };
      if (value.type === "scan_completed") metrics = null;
    },
  });
  const scanned = await handle.result;
  metrics = scanned.metrics;
  runtime = scanned.runtime;
  adapterEntries = scanned.entries.length;
  const items = emptyItems();
  for (const entry of scanned.entries) items[entry.category].push({
    path: entry.displayPath,
    size: entry.logicalBytes,
    dir: entry.type === "directory",
    kind: entry.type,
  });
  snapshotItems = Object.values(items).reduce((total, list) => total + list.length, 0);
  result = { scanned, items };
} else {
  const scanned = await startRustScan(layout, () => {}, {
    executable: rustExe,
    batchSize: 200,
    threads: 6,
    timeoutMs: 180_000,
    onMetrics: (adapterMetrics, rustRuntime) => {
      metrics = adapterMetrics;
      runtime = rustRuntime;
    },
  }).done;
  snapshotItems = Object.values(scanned.items).reduce((total, list) => total + list.length, 0);
  result = scanned;
}

const elapsedMs = performance.now() - startedAt;
const usage = process.resourceUsage();
const memory = process.memoryUsage();
// Keep the retained result alive through the measurement.
void result;
process.stdout.write(
  `${JSON.stringify(
    {
      mode,
      count,
      elapsedMs,
      adapterEntries,
      snapshotItems,
      parentPeakRssBytes: usage.maxRSS * 1024,
      parentCurrentRssBytes: memory.rss,
      parentCpuUserMs: usage.userCPUTime / 1000,
      parentCpuSystemMs: usage.systemCPUTime / 1000,
      rustPeakRssBytes: runtime?.peakRssBytes ?? null,
      rustCpuUserMs: runtime?.cpuUserMs ?? null,
      rustCpuSystemMs: runtime?.cpuSystemMs ?? null,
      rustMaxQueueDepth: runtime?.maxQueueDepth ?? null,
      rustMaxActiveWorkers: runtime?.maxActiveWorkers ?? null,
      rustWorkerLimit: runtime?.workerLimit ?? null,
      metrics,
    },
    null,
    2,
  )}\n`,
);
