import { expect, test } from "bun:test";
import {
  RUST_SCANNER_EXECUTABLE_ENV,
  bundledRustScannerPath,
  parseScannerRequest,
  resolveScannerPlan,
  rustScannerExecutable,
  rustScannerPathArg,
  scannerArg,
  selectScannerEngine,
} from "../src/core/scanner-selection";

const windows = {
  platform: "win32",
  arch: "x64",
  bundledPath: "C:\\bundle\\fix-storage-scanner-rust.exe",
  exists: () => true,
};

test("auto selects Rust by default on supported Windows x64", () => {
  expect(parseScannerRequest(undefined)).toBe("auto");
  expect(parseScannerRequest("")).toBe("auto");
  expect(parseScannerRequest("auto")).toBe("auto");
  expect(resolveScannerPlan(windows)).toMatchObject({
    request: "auto",
    engine: "rust",
    reason: "default-rust",
    executable: "C:\\bundle\\fix-storage-scanner-rust.exe",
    bundled: true,
    notice: null,
  });
});

test("auto falls back to TypeScript when the bundled Rust executable is missing", () => {
  expect(resolveScannerPlan({ ...windows, exists: () => false })).toMatchObject({
    request: "auto",
    engine: "typescript",
    reason: "rust-unavailable",
    executable: null,
  });
});

test("unsupported platforms use TypeScript and reject explicit Rust", () => {
  for (const platform of ["linux", "darwin"]) {
    expect(resolveScannerPlan({ ...windows, platform })).toMatchObject({
      engine: "typescript",
      reason: "unsupported-platform",
    });
    expect(() => resolveScannerPlan({ ...windows, platform, request: "rust" })).toThrow("Windows x64");
  }
  expect(resolveScannerPlan({ ...windows, arch: "arm64" })).toMatchObject({
    engine: "typescript",
    reason: "unsupported-platform",
  });
});

test("explicit TypeScript selection never uses Rust", () => {
  expect(resolveScannerPlan({ ...windows, request: "typescript" })).toMatchObject({
    request: "typescript",
    engine: "typescript",
    reason: "manual-typescript",
    notice: null,
  });
  expect(selectScannerEngine("typescript", "win32", "x64")).toBe("typescript");
});

test("explicit Rust selection and diagnostic paths are honored", () => {
  expect(resolveScannerPlan({ ...windows, request: "rust" })).toMatchObject({
    request: "rust",
    engine: "rust",
    reason: "manual-rust",
  });
  expect(
    resolveScannerPlan({ ...windows, request: "rust", explicitPath: "D:\\diagnostic.exe", exists: (path) => path.startsWith("D:\\") }),
  ).toMatchObject({
    engine: "rust",
    executable: "D:\\diagnostic.exe",
    bundled: false,
  });
  expect(resolveScannerPlan({ ...windows, request: "rust", exists: () => false })).toMatchObject({
    engine: "typescript",
    reason: "rust-unavailable",
  });
});

test("demo mode uses TypeScript and rejects explicit Rust", () => {
  expect(resolveScannerPlan({ ...windows, demo: true })).toMatchObject({
    engine: "typescript",
    reason: "demo",
  });
  expect(() => resolveScannerPlan({ ...windows, demo: true, request: "rust" })).toThrow("--demo");
});

test("scanner arguments and environment paths are parsed without positional ambiguity", () => {
  expect(scannerArg(["--scanner", "rust"])).toBe("rust");
  expect(scannerArg(["--scanner=auto"])).toBe("auto");
  expect(scannerArg(["--drive", "C:", "scanner"])).toBeUndefined();
  expect(rustScannerPathArg(["--scanner-rust-path", "C:\\scanner.exe"])).toBe("C:\\scanner.exe");
  expect(rustScannerPathArg(["--scanner-rust-path=C:\\scanner.exe"])).toBe("C:\\scanner.exe");
  expect(rustScannerExecutable({})).toBeUndefined();
  expect(rustScannerExecutable({ [RUST_SCANNER_EXECUTABLE_ENV]: "  " })).toBeUndefined();
  expect(rustScannerExecutable({ [RUST_SCANNER_EXECUTABLE_ENV]: "C:\\scanner.exe" })).toBe("C:\\scanner.exe");
  expect(rustScannerPathArg([])).toBeUndefined();
  expect(bundledRustScannerPath().replace(/\\/g, "/").endsWith("/bin/rust/fix-storage-scanner-rust.exe")).toBe(true);
});

test("unknown scanner requests are rejected", () => {
  expect(() => parseScannerRequest("bogus")).toThrow("unsupported scanner");
});
