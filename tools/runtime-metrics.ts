import { promises as fsp } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { demoDrives, demoLayout } from "../src/core/demo";
import { startRustScan } from "../src/core/rust-scan";
import type { RustRuntimeStats, RustScanMetrics } from "../src/core/rust-scanner";

const rustExe = join(import.meta.dir, "..", "scanner-rust", "target", "release", "fix-storage-scanner-rust.exe");
const root = await fsp.mkdtemp(join(tmpdir(), "fix-storage-runtime-"));
let metrics: RustScanMetrics | null = null;
let runtime: RustRuntimeStats | null = null;
try {
  for (let dir = 0; dir < 100; dir++) {
    const folder = join(root, `dir-${dir}`);
    await fsp.mkdir(folder);
    for (let index = 0; index < 100; index++) {
      await fsp.writeFile(join(folder, `file-${index}.bin`), Buffer.alloc(64, 7));
    }
  }
  const drive = { ...demoDrives()[0], mount: root, capacity: 1_000_000_000, freeSpace: 900_000_000 };
  const layout = { ...demoLayout(drive), roots: [{ path: root, category: "documents" as const }] };
  const started = performance.now();
  const scan = await startRustScan(layout, () => {}, {
    executable: rustExe,
    batchSize: 200,
    threads: 6,
    onMetrics: (adapterMetrics, rustRuntime) => {
      metrics = adapterMetrics;
      runtime = rustRuntime;
    },
  }).done;
  console.log(
    JSON.stringify(
      {
        elapsedMs: performance.now() - started,
        phase: scan.phase,
        measured: scan.measured,
        entries: Object.values(scan.items).reduce((total, list) => total + list.length, 0),
        runtime,
        metrics,
      },
      null,
      2,
    ),
  );
} finally {
  await fsp.rm(root, { recursive: true, force: true });
}
