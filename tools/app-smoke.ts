import { promises as fsp } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { demoDrives, demoLayout } from "../src/core/demo";
import { toJson, toText } from "../src/plain";
import { startRustScan } from "../src/core/rust-scan";
import { startScanner } from "../src/core/scanner-fallback";
import { startScan } from "../src/core/scan";

const rustExe = join(import.meta.dir, "..", "scanner-rust", "target", "release", "fix-storage-scanner-rust.exe");

function layoutFor(root: string) {
  const drive = { ...demoDrives()[0], mount: root, capacity: 1_000_000_000, freeSpace: 900_000_000 };
  return { ...demoLayout(drive), roots: [{ path: root, category: "documents" as const }] };
}

interface Check {
  name: string;
  ok: boolean;
  detail: unknown;
}

function report(name: string, ok: boolean, detail: unknown): Check {
  return { name, ok, detail };
}

async function main() {
  const root = await fsp.mkdtemp(join(tmpdir(), "fix-storage-app-smoke-"));
  const results: Check[] = [];
  try {
    await fsp.mkdir(join(root, "docs"), { recursive: true });
    await fsp.writeFile(join(root, "docs", "a.txt"), Buffer.alloc(1000, 1));
    await fsp.writeFile(join(root, "docs", "b.txt"), Buffer.alloc(2000, 2));
    await fsp.writeFile(join(root, "root.bin"), Buffer.alloc(3000, 3));
    const layout = layoutFor(root);

    const rust = await startRustScan(layout, () => {}, { executable: rustExe, batchSize: 2, threads: 2 }).done;
    const rustJson = JSON.parse(toJson(rust, layout));
    const rustText = toText(rust, layout, 1);
    results.push(
      report("rust plain/json reporting", rust.phase === "completed" && rustJson.phase === "completed" && rustJson.measured > 0 && rustText.includes("READ-ONLY"), {
        phase: rust.phase,
        measured: rust.measured,
        jsonPhase: rustJson.phase,
        jsonPartial: rustJson.partial,
        blocked: rust.blocked.length,
        categories: rustJson.categories.length,
      }),
    );

    const automaticHandle = startScanner(layout, () => {}, { request: "auto" });
    const automatic = await automaticHandle.done;
    results.push(
      report("auto selects the bundled Rust scanner", automatic.phase === "completed" && automaticHandle.status().active === "rust", {
        phase: automatic.phase,
        status: automaticHandle.status(),
      }),
    );

    const missing = await startRustScan(layout, () => {}, { executable: "C:\\definitely-missing\\scanner.exe" }).done;
    const missingJson = JSON.parse(toJson(missing, layout));
    results.push(
      report("failed process is not completed", missing.phase === "failed" && missingJson.phase === "failed" && missingJson.partial === true && toText(missing, layout, 1).includes("Analysis failed"), {
        phase: missing.phase,
        error: missing.error,
        jsonPhase: missingJson.phase,
        partial: missingJson.partial,
      }),
    );

    const cancelRoot = join(root, "cancel");
    await fsp.mkdir(cancelRoot, { recursive: true });
    for (let index = 0; index < 3000; index++) {
      await fsp.writeFile(join(cancelRoot, `c-${index}.bin`), Buffer.alloc(64, 4));
    }
    let handle: ReturnType<typeof startRustScan> | null = null;
    let cancelledAfterBatch = false;
    handle = startRustScan(layoutFor(cancelRoot), (snapshot) => {
      if (!cancelledAfterBatch && snapshot.phase === "scanning" && snapshot.measured > 0) {
        cancelledAfterBatch = true;
        handle?.cancel();
      }
    }, { executable: rustExe, batchSize: 1, threads: 2 });
    const cancelled = await handle.done;
    const cancelJson = JSON.parse(toJson(cancelled, layoutFor(cancelRoot)));
    results.push(
      report("cancellation preserves partial state", cancelled.phase === "cancelled" && cancelJson.phase === "cancelled" && cancelJson.partial === true, {
        phase: cancelled.phase,
        measured: cancelled.measured,
        cancelledAfterBatch,
        jsonPhase: cancelJson.phase,
        partial: cancelJson.partial,
      }),
    );

    const ts = await startScan(layout, () => {}, { concurrency: 1, throttleMs: 0 }).done;
    results.push(
      report("TypeScript fallback remains available", ts.phase === "completed" && ts.measured > 0 && JSON.parse(toJson(ts, layout)).phase === "completed", {
        phase: ts.phase,
        measured: ts.measured,
      }),
    );

    console.log(JSON.stringify({ results, ok: results.every((entry) => entry.ok) }, null, 2));
    if (!results.every((entry) => entry.ok)) process.exitCode = 1;
  } finally {
    await fsp.rm(root, { recursive: true, force: true }).catch(() => undefined);
  }
}

void main().catch((error) => {
  console.error(error);
  process.exit(1);
});
