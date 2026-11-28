import { existsSync } from "node:fs";
import { join } from "node:path";

/** The engine that actually performed the scan. */
export type ScannerEngine = "typescript" | "rust";

/** What the user asked for. `auto` means Rust-first on supported Windows x64. */
export type ScannerRequest = "auto" | "typescript" | "rust";

export const RUST_SCANNER_EXECUTABLE_ENV = "FIX_STORAGE_RUST_SCANNER";
export const BUNDLED_RUST_SCANNER_RELATIVE = join("bin", "rust", "fix-storage-scanner-rust.exe");

export type ScannerPlanReason =
  | "default-rust"
  | "manual-rust"
  | "manual-typescript"
  | "unsupported-platform"
  | "rust-unavailable"
  | "demo";

export interface ScannerPlan {
  request: ScannerRequest;
  engine: ScannerEngine;
  reason: ScannerPlanReason;
  /** Absolute path to the selected Rust executable, or null. */
  executable: string | null;
  bundled: boolean;
  /** Human-readable fallback notice, or null. */
  notice: string | null;
}

export interface ScannerPlanOptions {
  request?: ScannerRequest;
  platform?: string;
  arch?: string;
  /** Explicit diagnostic override from --scanner-rust-path. */
  explicitPath?: string;
  env?: NodeJS.ProcessEnv;
  /** Override for tests. */
  bundledPath?: string;
  /** Override for tests. */
  exists?: (path: string) => boolean;
  demo?: boolean;
}

/** Read `--scanner x` or `--scanner=x` without accepting positional values. */
export function scannerArg(args: string[]): string | undefined {
  for (let index = 0; index < args.length; index++) {
    if (args[index] === "--scanner") return args[index + 1];
    if (args[index].startsWith("--scanner=")) return args[index].slice("--scanner=".length);
  }
  return undefined;
}

export function parseScannerRequest(value: string | undefined): ScannerRequest {
  if (value === undefined || value === "" || value === "auto") return "auto";
  if (value === "typescript" || value === "rust") return value;
  throw new Error(`unsupported scanner "${value}"; use "auto", "typescript" or "rust"`);
}

export function rustScannerExecutable(env: NodeJS.ProcessEnv = process.env): string | undefined {
  const value = env[RUST_SCANNER_EXECUTABLE_ENV];
  return value && value.trim() ? value : undefined;
}

export function rustScannerPathArg(args: string[]): string | undefined {
  for (let index = 0; index < args.length; index++) {
    if (args[index] === "--scanner-rust-path") return args[index + 1];
    if (args[index].startsWith("--scanner-rust-path=")) return args[index].slice("--scanner-rust-path=".length);
  }
  return undefined;
}

/** The executable shipped with the published package. */
export function bundledRustScannerPath(): string {
  return join(__dirname, "..", "..", BUNDLED_RUST_SCANNER_RELATIVE);
}

/**
 * Resolve the production policy:
 * - Windows x64: Rust by default when the bundled scanner exists.
 * - Everywhere else: TypeScript.
 * - Explicit selections are honored, but a missing Rust executable falls back
 *   to TypeScript with a notice instead of failing the scan.
 */
export function resolveScannerPlan(options: ScannerPlanOptions = {}): ScannerPlan {
  const request = options.request ?? "auto";
  const platform = options.platform ?? process.platform;
  const arch = options.arch ?? process.arch;
  const exists = options.exists ?? existsSync;

  if (options.demo) {
    if (request === "rust") throw new Error("the Rust scanner cannot be used with --demo");
    return {
      request,
      engine: "typescript",
      reason: "demo",
      executable: null,
      bundled: false,
      notice: "Demo mode uses the TypeScript scanner.",
    };
  }

  if (platform !== "win32" || arch !== "x64") {
    if (request === "rust") {
      throw new Error("the Rust scanner is only available on Windows x64; TypeScript is required on this platform");
    }
    return {
      request,
      engine: "typescript",
      reason: "unsupported-platform",
      executable: null,
      bundled: false,
      notice: "The Rust scanner requires Windows x64; using the TypeScript scanner.",
    };
  }

  if (request === "typescript") {
    return {
      request,
      engine: "typescript",
      reason: "manual-typescript",
      executable: null,
      bundled: false,
      notice: null,
    };
  }

  const bundled = options.bundledPath ?? bundledRustScannerPath();
  const explicit = options.explicitPath ?? rustScannerExecutable(options.env);
  const candidate = explicit ?? bundled;
  if (candidate && exists(candidate)) {
    return {
      request,
      engine: "rust",
      reason: request === "rust" ? "manual-rust" : "default-rust",
      executable: candidate,
      bundled: explicit === undefined,
      notice: null,
    };
  }

  return {
    request,
    engine: "typescript",
    reason: "rust-unavailable",
    executable: null,
    bundled: false,
    notice: candidate
      ? `Rust scanner executable was not found at ${candidate}; using the TypeScript scanner.`
      : "Rust scanner executable was not found; using the TypeScript scanner.",
  };
}

/** Backwards-compatible helper for callers that only need the engine. */
export function selectScannerEngine(
  value: string | undefined,
  platform: string = process.platform,
  arch: string = process.arch,
): ScannerEngine {
  return resolveScannerPlan({
    request: parseScannerRequest(value),
    platform,
    arch,
  }).engine;
}
