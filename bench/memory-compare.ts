import { spawn } from "node:child_process";
import { existsSync, promises as fsp, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

const rustExe = join(import.meta.dir, "..", "scanner-rust", "target", "release", "fix-storage-scanner-rust.exe");
const monitorScript = join(import.meta.dir, "tree-monitor.ps1");
const childScript = join(import.meta.dir, "memory-child.ts");

async function makeFlats(root: string, count: number) {
  for (let start = 0; start < count; start += 1000) {
    const jobs: Promise<void>[] = [];
    for (let index = start; index < Math.min(start + 1000, count); index++) {
      jobs.push(fsp.writeFile(join(root, `f-${String(index).padStart(7, "0")}.bin`), Buffer.alloc(64, 7)));
    }
    await Promise.all(jobs);
  }
}

async function waitForFile(path: string, timeoutMs: number) {
  const started = Date.now();
  while (!existsSync(path)) {
    if (Date.now() - started > timeoutMs) throw new Error(`timed out waiting for ${path}`);
    await new Promise((resolve) => setTimeout(resolve, 10));
  }
}

async function runMode(root: string, count: number, mode: "legacy" | "canonical") {
  const handshake = await fsp.mkdtemp(join(tmpdir(), `fix-storage-handshake-${mode}-`));
  const go = join(handshake, "go");
  const ready = join(handshake, "ready");
  const monitorOut = join(handshake, "monitor.json");
  const child = spawn(process.execPath, [childScript, mode, root, String(count)], {
    env: { ...process.env, FIX_STORAGE_BENCH_GO: go },
    stdio: ["ignore", "pipe", "pipe"],
  });
  if (!child.pid) throw new Error("benchmark child did not start");
  const monitor = spawn(
    "powershell",
    ["-NoProfile", "-ExecutionPolicy", "Bypass", "-File", monitorScript, "-RootPid", String(child.pid), "-Out", monitorOut, "-Ready", ready],
    { stdio: "ignore" },
  );
  try {
    await waitForFile(ready, 10_000);
    writeFileSync(go, "go");
    const stdout: Buffer[] = [];
    const stderr: Buffer[] = [];
    child.stdout.on("data", (chunk: Buffer) => stdout.push(chunk));
    child.stderr.on("data", (chunk: Buffer) => stderr.push(chunk));
    const exitCode = await new Promise<number | null>((resolve) => child.on("close", resolve));
    await new Promise<void>((resolve) => monitor.on("close", () => resolve()));
    if (exitCode !== 0) throw new Error(`memory child failed (${exitCode}): ${Buffer.concat(stderr).toString()}`);
    const output = JSON.parse(Buffer.concat(stdout).toString());
    const tree = existsSync(monitorOut) ? JSON.parse(await fsp.readFile(monitorOut, "utf8")) : null;
    return { ...output, combinedPeakRssBytes: tree?.peakCombinedBytes ?? null, monitorSamples: tree?.samples ?? 0 };
  } finally {
    await fsp.rm(handshake, { recursive: true, force: true }).catch(() => undefined);
  }
}

async function main() {
  if (!existsSync(rustExe)) throw new Error(`Rust release executable not found: ${rustExe}`);
  const counts = (process.env.FIX_STORAGE_MEMORY_COUNTS ?? "10000,100000")
    .split(",")
    .map((value) => Number(value.trim()))
    .filter((value) => Number.isInteger(value) && value > 0);
  const results: unknown[] = [];
  for (const count of counts) {
    const root = await fsp.mkdtemp(join(tmpdir(), `fix-storage-memory-${count}-`));
    try {
      await makeFlats(root, count);
      // Alternate order between corpora to reduce warm-cache bias.
      const order: Array<"legacy" | "canonical"> = count % 2 === 0 ? ["legacy", "canonical"] : ["canonical", "legacy"];
      for (const mode of order) results.push(await runMode(root, count, mode));
    } finally {
      await fsp.rm(root, { recursive: true, force: true });
    }
  }
  console.log(
    JSON.stringify(
      {
        generatedAt: new Date().toISOString(),
        note:
          "Each mode runs in a fresh Bun process. Parent peak RSS comes from process.resourceUsage().maxRSS. " +
          "Combined peak is sampled from the Bun process and its fix-storage-scanner-rust child every ~50 ms.",
        results,
      },
      null,
      2,
    ),
  );
}

void main().catch((error) => {
  console.error(error);
  process.exit(1);
});
