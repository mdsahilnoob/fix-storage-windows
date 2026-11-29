import { listDrives, pickDrive } from "../src/core/drives";
import { layoutFor } from "../src/core/layout";
import { startRustScan } from "../src/core/rust-scan";
import type { RustRuntimeStats, RustScanMetrics } from "../src/core/rust-scanner";

const { drives } = await listDrives();
const drive = pickDrive("C:", drives);
if (!drive) throw new Error("C: not found");
const full = await layoutFor(drive);
const layout = { ...full, roots: full.roots.filter((root) => root.category === "system") };
const executable = `${process.cwd()}\\bin\\rust\\fix-storage-scanner-rust.exe`;
let runtime: RustRuntimeStats | null = null;
let metrics: RustScanMetrics | null = null;
const started = performance.now();
const scan = await startRustScan(layout, () => {}, {
  executable,
  batchSize: 500,
  threads: 6,
  onMetrics: (adapterMetrics, rustRuntime) => {
    metrics = adapterMetrics;
    runtime = rustRuntime;
  },
}).done;
console.log(JSON.stringify({ elapsedMs: Math.round(performance.now() - started), phase: scan.phase, measured: scan.measured, items: Object.values(scan.items).reduce((total, list) => total + list.length, 0), blocked: scan.blocked.length, runtime, metrics }, null, 2));
