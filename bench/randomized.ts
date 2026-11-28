import { spawnSync } from "node:child_process";
import { promises as fsp } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { CATEGORIES } from "../src/core/categories";
import { demoDrives, demoLayout } from "../src/core/demo";
import { launchRustScanner, type RustScanRequest } from "../src/core/rust-scanner";
import { diskSpace, startScan, unmeasuredBytes } from "../src/core/scan";
import { normalPath } from "../src/core/windows/paths";

const allShapes = [
  { name: "flat-1000", dirs: 1, filesPerDir: 1000, bytesPerFile: 4096, reps: 10 },
  { name: "nested-20x20", dirs: 20, filesPerDir: 20, bytesPerFile: 2048, reps: 10 },
  { name: "mixed-10x50", dirs: 10, filesPerDir: 50, bytesPerFile: 8192, reps: 10 },
  { name: "large-100x100", dirs: 100, filesPerDir: 100, bytesPerFile: 1024, reps: 10 },
  { name: "huge-100x1000", dirs: 100, filesPerDir: 1000, bytesPerFile: 512, reps: 10 },
  { name: "flat-10000-entries", dirs: 0, filesPerDir: 10000, bytesPerFile: 512, reps: 10, flat: true },
];
const requested = process.env.FIX_STORAGE_SHAPES?.split(",").map((value) => value.trim()).filter(Boolean);
const shapes = allShapes.filter((shape) => !requested || requested.includes(shape.name));
if (shapes.length === 0) throw new Error(`no matching benchmark shape: ${requested?.join(", ")}`);
const repetitions = Number(process.env.FIX_STORAGE_REPS ?? "") || 0;
const rustExe = join(import.meta.dir, "..", "scanner-rust", "target", "release", "fix-storage-scanner-rust.exe");

function normalize(report: any) {
  return {
    phase: report.scan?.phase ?? report.phase,
    partial: report.scan?.partial ?? report.partial,
    measuredBytes: report.totals?.measuredBytes ?? report.summary?.measuredBytes,
    unmeasuredBytes: report.totals?.unmeasuredBytes ?? report.summary?.unmeasuredBytes,
    categoryBytes: Object.fromEntries(
      Object.entries(report.totals?.categoryBytes ?? report.summary?.categoryBytes ?? {}).sort(([left], [right]) => left.localeCompare(right)),
    ),
    entries: [...(report.entries ?? [])]
      .map((entry: any) => ({
        pathKey: normalPath(entry.pathKey ?? entry.displayPath),
        type: entry.type ?? entry.kind,
        logicalBytes: entry.logicalBytes,
        category: entry.category,
      }))
      .sort((left, right) => left.pathKey.localeCompare(right.pathKey)),
    errors: [...(report.errors ?? [])]
      .map((error: any) => ({ pathKey: normalPath(error.pathKey ?? error.displayPath), kind: error.kind }))
      .sort((left, right) => left.pathKey.localeCompare(right.pathKey)),
  };
}

function parity(left: any, right: any) {
  const a = normalize(left);
  const b = normalize(right);
  const mismatches: string[] = [];
  if (a.phase !== b.phase) mismatches.push("phase");
  if (a.partial !== b.partial) mismatches.push("partial");
  if (a.measuredBytes !== b.measuredBytes) mismatches.push("measuredBytes");
  // `system` contains filesystem-wide unmeasured space. Sequential scans can
  // observe different free-space values, so compare measured categories
  // exactly and expose the system delta separately.
  const aCategories = { ...a.categoryBytes };
  const bCategories = { ...b.categoryBytes };
  const aSystem = Number(aCategories.system ?? 0);
  const bSystem = Number(bCategories.system ?? 0);
  delete aCategories.system;
  delete bCategories.system;
  if (JSON.stringify(aCategories) !== JSON.stringify(bCategories)) mismatches.push("categoryBytes");
  if (a.entries.length !== b.entries.length) mismatches.push(`entryCount:${a.entries.length}:${b.entries.length}`);
  else if (JSON.stringify(a.entries) !== JSON.stringify(b.entries)) mismatches.push("entries");
  return { ok: mismatches.length === 0, mismatches, entries: a.entries.length, systemDeltaBytes: aSystem - bSystem };
}

function percentile(values: number[], p: number) {
  const sorted = [...values].sort((a, b) => a - b);
  return sorted[Math.min(sorted.length - 1, Math.floor(p * (sorted.length - 1)))];
}

function variance(values: number[]) {
  const mean = values.reduce((total, value) => total + value, 0) / values.length;
  return values.reduce((total, value) => total + (value - mean) ** 2, 0) / values.length;
}

async function makeShape(root: string, shape: (typeof shapes)[number]) {
  const folders = "flat" in shape && shape.flat ? [root] : Array.from({ length: shape.dirs }, (_, dir) => join(root, `dir-${String(dir).padStart(3, "0")}`));
  for (const folder of folders) {
    await fsp.mkdir(folder, { recursive: true });
    for (let index = 0; index < shape.filesPerDir; index++) {
      await fsp.writeFile(join(folder, `file-${String(index).padStart(5, "0")}.bin`), Buffer.alloc(shape.bytesPerFile, 7));
    }
  }
}

async function tsScan(root: string, concurrency: number) {
  const drive = { ...demoDrives()[0], mount: root, capacity: 1_000_000_000, freeSpace: 900_000_000 };
  const layout = { ...demoLayout(drive), roots: [{ path: root, category: "documents" as const }] };
  const start = performance.now();
  const scan = await startScan(layout, () => {}, { concurrency, throttleMs: 0 }).done;
  const wallMs = performance.now() - start;
  const entries = CATEGORIES.flatMap((category) =>
    scan.items[category.id].map((item) => ({
      pathKey: normalPath(item.path),
      type: item.kind ?? (item.dir ? "directory" : "file"),
      logicalBytes: item.size,
      category: category.id,
    })),
  );
  return {
    wallMs,
    report: {
      schemaVersion: "1.0",
      scan: { phase: scan.phase, partial: scan.phase !== "completed" },
      volume: { id: drive.id, mount: drive.mount, totalBytes: scan.total, usedBytes: scan.used, availableBytes: scan.available },
      totals: {
        measuredBytes: scan.measured,
        unmeasuredBytes: unmeasuredBytes(scan),
        categoryBytes: scan.sizes,
        fileEntries: entries.filter((entry) => entry.type === "file").length,
        directoryEntries: entries.filter((entry) => entry.type === "directory").length,
        errorCount: scan.blocked.length,
      },
      entries,
      errors: scan.blocked.map((path) => ({ pathKey: normalPath(path), kind: "unreadable" })),
    },
  };
}

function rustReport(root: string, volume: any) {
  const request: RustScanRequest = {
    type: "scan_request",
    schemaVersion: "1.0",
    requestId: `random-${Date.now()}`,
    roots: [{ path: root, category: "documents" }],
    skipPaths: [],
    foreignPaths: [],
    volume,
    options: { batchSize: 200, threads: 6, collectEntries: true },
  };
  const start = performance.now();
  const run = spawnSync(rustExe, ["--report"], { input: JSON.stringify(request), encoding: "utf8", maxBuffer: 64 * 1024 * 1024 });
  if (run.status !== 0) throw new Error(run.stderr || "Rust report failed");
  return { wallMs: performance.now() - start, report: JSON.parse(run.stdout) };
}

async function adapterScan(root: string, volume: any) {
  const request: RustScanRequest = {
    type: "scan_request",
    schemaVersion: "1.0",
    requestId: `random-adapter-${Date.now()}`,
    roots: [{ path: root, category: "documents" }],
    skipPaths: [],
    foreignPaths: [],
    volume,
    options: { batchSize: 200, threads: 6, collectEntries: true },
  };
  const start = performance.now();
  const result = await launchRustScanner(request, { executable: rustExe }).result;
  return {
    wallMs: performance.now() - start,
    report: { scan: { phase: result.phase, partial: result.partial }, volume, totals: result.summary, entries: result.entries, errors: result.errors },
  };
}

function shuffled<T>(values: T[]): T[] {
  const result = [...values];
  for (let index = result.length - 1; index > 0; index--) {
    const swap = Math.floor(Math.random() * (index + 1));
    [result[index], result[swap]] = [result[swap], result[index]];
  }
  return result;
}

const output: unknown[] = [];
for (const shape of shapes) {
  const root = await fsp.mkdtemp(join(tmpdir(), `fix-storage-random-${shape.name}-`));
  try {
    await makeShape(root, shape);
    const space = await diskSpace({ ...demoDrives()[0], mount: root, capacity: 1_000_000_000, freeSpace: 900_000_000 });
    const volume = {
      id: "random-volume",
      mount: root,
      totalBytes: space.total,
      usedBytes: space.used,
      availableBytes: space.available,
    };
    const samples: Record<string, number[]> = { ts1: [], ts6: [], rust: [], adapter: [] };
    let tsReport: any = null;
    let rustReportValue: any = null;
    let adapterReport: any = null;
    const reps = repetitions > 0 ? repetitions : shape.reps;
    for (let rep = 0; rep < reps; rep++) {
      const order = shuffled(["ts1", "ts6", "rust", "adapter"]);
      for (const mode of order) {
        if (mode === "ts1") {
          const run = await tsScan(root, 1);
          samples.ts1.push(run.wallMs);
        } else if (mode === "ts6") {
          const run = await tsScan(root, 6);
          tsReport ??= run.report;
          samples.ts6.push(run.wallMs);
        } else if (mode === "rust") {
          const run = rustReport(root, volume);
          rustReportValue ??= run.report;
          samples.rust.push(run.wallMs);
        } else {
          const run = await adapterScan(root, volume);
          adapterReport ??= run.report;
          samples.adapter.push(run.wallMs);
        }
      }
    }
    const summary = Object.fromEntries(Object.entries(samples).map(([key, values]) => [key, {
      medianMs: percentile(values, 0.5),
      p95Ms: percentile(values, 0.95),
      varianceMs2: variance(values),
      samples: values.map((value) => Math.round(value * 100) / 100),
    }]));
    const parityAdapter = tsReport && adapterReport ? parity(tsReport, adapterReport) : null;
    const parityRust = tsReport && rustReportValue ? parity(tsReport, rustReportValue) : null;
    output.push({
      shape: shape.name,
      files: "flat" in shape && shape.flat ? shape.filesPerDir : shape.dirs * shape.filesPerDir,
      directoryRoots: "flat" in shape && shape.flat ? 0 : shape.dirs,
      reps,
      parity: { adapter: parityAdapter, rustStandalone: parityRust },
      summary,
    });
  } finally {
    await fsp.rm(root, { recursive: true, force: true });
  }
}
console.log(JSON.stringify({ generatedAt: new Date().toISOString(), output }, null, 2));
