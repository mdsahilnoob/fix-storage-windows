import { listDrives, pickDrive } from "../src/core/drives";
import { layoutFor } from "../src/core/layout";
import { startScan, type ScanSnapshot } from "../src/core/scan";
import { startRustScan } from "../src/core/rust-scan";
import { normalPath } from "../src/core/windows/paths";
import { join } from "node:path";

interface NormalizedItem {
  pathKey: string;
  path: string;
  bytes: number;
  category: string;
  kind: string;
  dir: boolean;
}

function itemsFrom(scan: ScanSnapshot): NormalizedItem[] {
  const items: NormalizedItem[] = [];
  for (const [category, list] of Object.entries(scan.items)) {
    for (const item of list) {
      items.push({
        pathKey: normalPath(item.path),
        path: item.path,
        bytes: item.size,
        category,
        kind: item.kind ?? (item.dir ? "directory" : "file"),
        dir: item.dir === true,
      });
    }
  }
  return items;
}

function mapItems(items: NormalizedItem[]) {
  const map = new Map<string, NormalizedItem>();
  const duplicates: NormalizedItem[] = [];
  for (const item of items) {
    if (map.has(item.pathKey)) duplicates.push(item);
    else map.set(item.pathKey, item);
  }
  return { map, duplicates };
}

function bytes(items: NormalizedItem[]) {
  return items.reduce((total, item) => total + item.bytes, 0);
}

function top(items: Array<{ path: string; delta: number; left: number; right: number; reason: string }>, count = 30) {
  return [...items].sort((a, b) => Math.abs(b.delta) - Math.abs(a.delta)).slice(0, count);
}

const { drives } = await listDrives();
const drive = pickDrive("C:", drives);
if (!drive) throw new Error("C: was not found");
const full = await layoutFor(drive);
const allRoots = process.argv.includes("--all");
const requestedRoots = process.argv.slice(2).filter((argument) => !argument.startsWith("--"));
const roots = allRoots
  ? full.roots
  : requestedRoots.length
    ? requestedRoots.map((path) => ({ path, category: "system" as const }))
    : full.roots.filter((root) => root.category === "system");
const layout = { ...full, roots };
const executable = join(process.cwd(), "bin", "rust", "fix-storage-scanner-rust.exe");

console.error(`scanning ${roots.length} system roots with TypeScript...`);
const tsStarted = performance.now();
const ts = await startScan(layout, () => {}, { concurrency: 6, throttleMs: 0 }).done;
const tsMs = performance.now() - tsStarted;

console.error("scanning the same roots with Rust...");
const rustStarted = performance.now();
const rust = await startRustScan(layout, () => {}, { executable, batchSize: 500, threads: 6 }).done;
const rustMs = performance.now() - rustStarted;

const tsItems = itemsFrom(ts);
const rustItems = itemsFrom(rust);
const tsMap = mapItems(tsItems);
const rustMap = mapItems(rustItems);
const rustOnly: NormalizedItem[] = [];
const tsOnly: NormalizedItem[] = [];
const sizeMismatch: Array<{ path: string; delta: number; left: number; right: number; reason: string }> = [];
const categoryMismatch: Array<{ path: string; delta: number; left: number; right: number; reason: string }> = [];
const kindMismatch: Array<{ path: string; delta: number; left: number; right: number; reason: string }> = [];

for (const [key, right] of rustMap.map) {
  const left = tsMap.map.get(key);
  if (!left) {
    rustOnly.push(right);
    continue;
  }
  if (left.category !== right.category) {
    categoryMismatch.push({ path: left.path, delta: right.bytes - left.bytes, left: left.bytes, right: right.bytes, reason: `${left.category} -> ${right.category}` });
  }
  if (left.kind !== right.kind || left.dir !== right.dir) {
    kindMismatch.push({ path: left.path, delta: right.bytes - left.bytes, left: left.bytes, right: right.bytes, reason: `${left.kind}/${left.dir} -> ${right.kind}/${right.dir}` });
  }
  if (left.bytes !== right.bytes) {
    sizeMismatch.push({ path: left.path, delta: right.bytes - left.bytes, left: left.bytes, right: right.bytes, reason: "size" });
  }
}
for (const [key, left] of tsMap.map) {
  if (!rustMap.map.has(key)) tsOnly.push(left);
}

const tsBlocked = new Set(ts.blocked.map(normalPath));
const rustBlocked = new Set(rust.blocked.map(normalPath));
const rustOnlyBlocked = [...rustBlocked].filter((path) => !tsBlocked.has(path));
const tsOnlyBlocked = [...tsBlocked].filter((path) => !rustBlocked.has(path));

const output = {
  roots: roots.map((root) => root.path),
  phases: { typescript: ts.phase, rust: rust.phase },
  elapsedMs: { typescript: Math.round(tsMs), rust: Math.round(rustMs) },
  measuredBytes: { typescript: ts.measured, rust: rust.measured, delta: rust.measured - ts.measured },
  totals: {
    typescriptItems: tsItems.length,
    rustItems: rustItems.length,
    rustOnlyCount: rustOnly.length,
    tsOnlyCount: tsOnly.length,
    rustOnlyBytes: bytes(rustOnly),
    tsOnlyBytes: bytes(tsOnly),
    sizeMismatchCount: sizeMismatch.length,
    sizeMismatchDelta: sizeMismatch.reduce((total, item) => total + item.delta, 0),
    categoryMismatchCount: categoryMismatch.length,
    kindMismatchCount: kindMismatch.length,
    typescriptDuplicates: tsMap.duplicates.length,
    rustDuplicates: rustMap.duplicates.length,
  },
  permission: {
    typescriptBlocked: ts.blocked.length,
    rustBlocked: rust.blocked.length,
    rustOnlyBlocked: rustOnlyBlocked.length,
    tsOnlyBlocked: tsOnlyBlocked.length,
    rustOnlyBlockedSamples: rustOnlyBlocked.slice(0, 30),
    tsOnlyBlockedSamples: tsOnlyBlocked.slice(0, 30),
  },
  topRustOnly: top(rustOnly.map((item) => ({ path: item.path, delta: item.bytes, left: 0, right: item.bytes, reason: item.category }))),
  topTsOnly: top(tsOnly.map((item) => ({ path: item.path, delta: -item.bytes, left: item.bytes, right: 0, reason: item.category }))),
  topSizeMismatch: top(sizeMismatch),
  topCategoryMismatch: top(categoryMismatch),
  topKindMismatch: top(kindMismatch),
};
console.log(JSON.stringify(output, null, 2));
