import { homedir } from "node:os";
import { join } from "node:path";
import { demoDrives, demoLayout } from "../src/core/demo";
import { startRustScan } from "../src/core/rust-scan";
import { startScan } from "../src/core/scan";

const home = homedir();
const drive = { ...demoDrives()[0], mount: home, capacity: 1_000_000_000, freeSpace: 900_000_000 };
const layout = {
  ...demoLayout(drive),
  roots: [{ path: home, category: "documents" as const, hidden: "developer" as const }],
};
const executable = join(import.meta.dir, "..", "bin", "rust", "fix-storage-scanner-rust.exe");
const started = performance.now();
const rust = await startRustScan(layout, () => {}, { executable }).done;
const rustMs = performance.now() - started;
const tsStarted = performance.now();
const ts = await startScan(layout, () => {}, { concurrency: 6, throttleMs: 0 }).done;
const tsMs = performance.now() - tsStarted;
const cats = (scan: typeof rust) => Object.fromEntries(
  Object.entries(scan.sizes).map(([key, value]) => [key, Math.round(value / 1_000_000) / 1000]),
);
console.log(JSON.stringify({
  home,
  rust: { phase: rust.phase, measured: rust.measured, ms: Math.round(rustMs), categoriesGB: cats(rust), blocked: rust.blocked.length },
  typescript: { phase: ts.phase, measured: ts.measured, ms: Math.round(tsMs), categoriesGB: cats(ts), blocked: ts.blocked.length },
}, null, 2));
