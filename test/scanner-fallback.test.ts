import { afterEach, beforeEach, expect, test } from "bun:test";
import { promises as fsp } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { demoDrives, demoLayout } from "../src/core/demo";
import { IS_WINDOWS } from "../src/core/platform";
import { toJson, toText } from "../src/plain";
import { emptySnapshot, type ScanHandle, type ScanSnapshot } from "../src/core/scan";
import { demoScannerStatus, scannerLabel, startScanner, type ScannerStatus } from "../src/core/scanner-fallback";

let root = "";
let script = "";

beforeEach(async () => {
  root = await fsp.mkdtemp(join(tmpdir(), "fix-storage-fallback-"));
  script = join(root, "fake-scanner.cjs");
  await fsp.writeFile(
    script,
    `
const mode = process.argv[2];
let input = "";
let request = null;
let seq = 0;
function emit(type, extra = {}, schemaVersion = "1.0") {
  process.stdout.write(JSON.stringify({ schemaVersion, requestId: request.requestId, sequence: ++seq, type, ...extra }) + "\\n");
}
function entry() {
  return { displayPath: "C:\\\\rust-fake\\\\leak.bin", pathKey: "c:\\\\rust-fake\\\\leak.bin", type: "file", logicalBytes: 7, category: "documents" };
}
function finish(type, extra = {}) {
  emit(type, { summary: { measuredBytes: 7, unmeasuredBytes: 0, categoryBytes: { documents: 7 }, fileEntries: 1, directoryEntries: 0, errorCount: 0 }, ...extra });
}
function run() {
  if (mode === "exit") { process.exit(1); }
  if (mode === "malformed") { process.stdout.write("not json\\n"); setInterval(() => {}, 1000); return; }
  if (mode === "bad-schema") { emit("scan_started", {}, "2.0"); setInterval(() => {}, 1000); return; }
  emit("scan_started", { rootCount: 1 });
  if (mode === "duplicate") {
    emit("entries_batch", { entries: [entry()] });
    process.stdout.write(JSON.stringify({ schemaVersion: "1.0", requestId: request.requestId, sequence: seq, type: "entries_batch", entries: [entry()] }) + "\\n");
    setInterval(() => {}, 1000);
    return;
  }
  emit("entries_batch", { entries: [entry()] });
  if (mode === "completed") { finish("scan_completed"); setTimeout(() => process.exit(0), 10); }
  if (mode === "partial") { setTimeout(() => process.exit(0), 10); }
  if (mode === "cancel") { setInterval(() => {}, 1000); }
}
process.stdin.on("data", (chunk) => {
  input += chunk.toString();
  for (;;) {
    const newline = input.indexOf("\\n");
    if (newline < 0) return;
    const line = input.slice(0, newline);
    input = input.slice(newline + 1);
    const message = JSON.parse(line);
    if (message.type === "scan_request" && !request) { request = message; run(); }
    else if (message.type === "cancel" && request && mode === "cancel") {
      finish("scan_cancelled");
      setTimeout(() => process.exit(0), 10);
    }
  }
});
`,
  );
});

afterEach(async () => {
  if (root) await fsp.rm(root, { recursive: true, force: true }).catch(() => undefined);
  root = "";
  script = "";
});

function layout() {
  const drive = { ...demoDrives()[0], mount: root, capacity: 1_000_000_000, freeSpace: 900_000_000 };
  return { ...demoLayout(drive), roots: [{ path: root, category: "documents" as const }] };
}

function completedWithActual(): ScanSnapshot {
  const snapshot = emptySnapshot();
  snapshot.phase = "completed";
  snapshot.measured = 123;
  snapshot.sizes.documents = 123;
  snapshot.items.documents = [{ path: join(root, "actual.bin"), size: 123, dir: false, kind: "file" }];
  return snapshot;
}

function fakeTypeScript(result: ScanSnapshot = completedWithActual()) {
  const calls = { count: 0 };
  const start = (_layout: unknown, onUpdate: (snapshot: ScanSnapshot) => void): ScanHandle => {
    calls.count++;
    onUpdate(result);
    return { cancel() {}, done: Promise.resolve(result) };
  };
  return { start, calls };
}

function run(mode: string, options: Parameters<typeof startScanner>[2] = {}) {
  const statuses: ScannerStatus[] = [];
  const updates: ScanSnapshot[] = [];
  const handle = startScanner(
    layout(),
    (snapshot) => updates.push(snapshot),
    {
      request: "rust",
      rustPath: process.execPath,
      rustArgs: [script, mode],
      startTypeScript: fakeTypeScript().start,
      onStatus: (status) => statuses.push(status),
      ...options,
    },
  );
  return { handle, statuses, updates };
}

test("engine labels distinguish Rust, manual TypeScript, fallback, and demo", () => {
  const base: ScannerStatus = {
    requested: "auto",
    active: "rust",
    executable: "C:\\scanner.exe",
    bundled: true,
    fallback: null,
    notice: null,
    error: null,
  };
  expect(scannerLabel(base)).toBe("Rust scanner — Windows x64");
  expect(scannerLabel({ ...base, active: "typescript", requested: "typescript" })).toBe("TypeScript scanner — selected manually");
  expect(
    scannerLabel({ ...base, active: "typescript", fallback: { reason: "rust-start-failed", message: "failed" } }),
  ).toBe("TypeScript scanner — fallback active");
  expect(scannerLabel(demoScannerStatus())).toBe("TypeScript scanner — demo");
});

const windows = IS_WINDOWS ? test : test.skip;

windows("valid Rust completion is used without fallback", async () => {
  const ts = fakeTypeScript();
  const { handle, statuses } = run("completed", { startTypeScript: ts.start });
  const result = await handle.done;
  expect(result.phase).toBe("completed");
  expect(result.items.documents[0]?.path).toContain("rust-fake");
  expect(handle.status()).toMatchObject({ active: "rust", fallback: null, executable: process.execPath });
  expect(statuses.some((status) => status.fallback)).toBe(false);
  expect(ts.calls.count).toBe(0);
});

windows("missing Rust executable falls back to a fresh TypeScript scan", async () => {
  const ts = fakeTypeScript();
  const { handle } = run("completed", { rustPath: join(root, "missing.exe"), startTypeScript: ts.start });
  const result = await handle.done;
  expect(result.phase).toBe("completed");
  expect(handle.status()).toMatchObject({ active: "typescript", fallback: { reason: "rust-unavailable" } });
  expect(ts.calls.count).toBe(1);
});

windows("invalid Rust binary falls back before scan_started", async () => {
  const bad = join(root, "not-a-pe.exe");
  await fsp.writeFile(bad, "this is not an executable");
  const ts = fakeTypeScript();
  const { handle } = run("completed", { rustPath: bad, startTypeScript: ts.start });
  await handle.done;
  expect(handle.status()).toMatchObject({ active: "typescript", fallback: { reason: "rust-start-failed" } });
  expect(ts.calls.count).toBe(1);
});

windows("Rust failure before scan_started falls back", async () => {
  const ts = fakeTypeScript();
  const { handle } = run("exit", { startTypeScript: ts.start });
  await handle.done;
  expect(handle.status()).toMatchObject({ active: "typescript", fallback: { reason: "rust-start-failed" } });
  expect(ts.calls.count).toBe(1);
});

windows("Rust failure after partial batches discards progress and falls back", async () => {
  const ts = fakeTypeScript();
  const { handle, updates } = run("partial", { startTypeScript: ts.start });
  const result = await handle.done;
  expect(result.phase).toBe("completed");
  expect(result.items.documents.map((item) => item.path)).toEqual([join(root, "actual.bin")]);
  expect(handle.status()).toMatchObject({ active: "typescript", fallback: { reason: "rust-partial-failure" } });
  expect(ts.calls.count).toBe(1);
  expect(updates.some((snapshot) => snapshot.phase === "scanning" && Object.values(snapshot.items).every((list) => list.length === 0))).toBe(true);
});

windows("malformed NDJSON is a protocol failure and falls back", async () => {
  const ts = fakeTypeScript();
  const { handle } = run("malformed", { startTypeScript: ts.start });
  await handle.done;
  expect(handle.status()).toMatchObject({ active: "typescript", fallback: { reason: "rust-protocol-error" } });
  expect(ts.calls.count).toBe(1);
});

windows("incompatible schema version is a protocol failure and falls back", async () => {
  const ts = fakeTypeScript();
  const { handle } = run("bad-schema", { startTypeScript: ts.start });
  await handle.done;
  expect(handle.status()).toMatchObject({ active: "typescript", fallback: { reason: "rust-protocol-error" } });
  expect(ts.calls.count).toBe(1);
});

windows("duplicate protocol sequence is rejected and falls back without duplicated entries", async () => {
  const ts = fakeTypeScript();
  const { handle } = run("duplicate", { startTypeScript: ts.start });
  const result = await handle.done;
  expect(result.phase).toBe("completed");
  expect(result.items.documents.map((item) => item.path)).toEqual([join(root, "actual.bin")]);
  expect(handle.status()).toMatchObject({ active: "typescript", fallback: { reason: "rust-protocol-error" } });
  expect(ts.calls.count).toBe(1);
});

windows("cancellation is preserved without starting TypeScript", async () => {
  const ts = fakeTypeScript();
  const { handle } = run("cancel", { startTypeScript: ts.start });
  setTimeout(() => handle.cancel(), 30);
  const result = await handle.done;
  expect(result.phase).toBe("cancelled");
  expect(handle.status()).toMatchObject({ active: "rust", fallback: null });
  expect(ts.calls.count).toBe(0);
});

windows("fallback happens exactly once", async () => {
  const ts = fakeTypeScript();
  const statuses: ScannerStatus[] = [];
  const { handle } = run("partial", {
    startTypeScript: ts.start,
    onStatus: (status) => statuses.push(status),
  });
  await handle.done;
  expect(ts.calls.count).toBe(1);
  expect(statuses.filter((status) => status.active === "typescript" && status.fallback).length).toBe(1);
});

windows("fallback metadata appears in JSON and plain output", async () => {
  const ts = fakeTypeScript();
  const { handle } = run("partial", { startTypeScript: ts.start });
  const result = await handle.done;
  const report = JSON.parse(toJson(result, layout(), handle.status()));
  expect(report.scanner).toMatchObject({
    requested: "rust",
    engine: "typescript",
    fallback: { reason: "rust-partial-failure" },
  });
  const text = toText(result, layout(), 1, handle.status());
  expect(text).toContain("TypeScript scanner — fallback active");
  expect(text).toContain("Rust scanner");
});

windows("both engines failing reports both errors and never completes", async () => {
  const failed = emptySnapshot();
  failed.phase = "failed";
  failed.error = "TypeScript exploded";
  const ts = fakeTypeScript(failed);
  const { handle } = run("partial", { startTypeScript: ts.start });
  const result = await handle.done;
  expect(result.phase).toBe("failed");
  expect(result.error).toContain("Rust scanner");
  expect(result.error).toContain("TypeScript exploded");
  expect(handle.status().error).toContain("TypeScript exploded");
});

windows("TypeScript fallback startup exceptions are reported as failure", async () => {
  const { handle } = run("partial", {
    startTypeScript: () => {
      throw new Error("TypeScript startup exploded");
    },
  });
  const result = await handle.done;
  expect(result.phase).toBe("failed");
  expect(result.error).toContain("TypeScript startup exploded");
  expect(result.error).toContain("Rust scanner");
});

windows("explicit TypeScript selection does not attempt Rust", async () => {
  const ts = fakeTypeScript();
  const statuses: ScannerStatus[] = [];
  const handle = startScanner(layout(), () => {}, {
    request: "typescript",
    rustPath: process.execPath,
    startTypeScript: ts.start,
    onStatus: (status) => statuses.push(status),
  });
  await handle.done;
  expect(handle.status()).toMatchObject({ requested: "typescript", active: "typescript", fallback: null });
  expect(ts.calls.count).toBe(1);
  expect(statuses.some((status) => status.active === "rust")).toBe(false);
});

windows("Rust selection is explicit in status metadata", async () => {
  const ts = fakeTypeScript();
  const { handle } = run("completed", { startTypeScript: ts.start });
  await handle.done;
  expect(handle.status()).toMatchObject({ requested: "rust", active: "rust" });
});
