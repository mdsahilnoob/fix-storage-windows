import { resolveScannerPlan, type ScannerEngine, type ScannerRequest } from "./scanner-selection";
import { startRustScan, type RustScanHandle } from "./rust-scan";
import { emptySnapshot, startScan, type ScanHandle, type ScanOptions, type ScanSnapshot } from "./scan";
import type { Layout } from "./layout";

export type ScannerFallbackReason =
  | "rust-unavailable"
  | "unsupported-platform"
  | "rust-start-failed"
  | "rust-partial-failure"
  | "rust-protocol-error"
  | "rust-failed";

export interface ScannerFallback {
  reason: ScannerFallbackReason;
  message: string;
}

export interface ScannerStatus {
  requested: ScannerRequest;
  active: ScannerEngine;
  executable: string | null;
  bundled: boolean;
  fallback: ScannerFallback | null;
  notice: string | null;
  error: string | null;
}

export type TypeScriptScanStarter = (
  layout: Layout,
  onUpdate: (snapshot: ScanSnapshot) => void,
  options?: ScanOptions,
) => ScanHandle;

export interface ScannerRunOptions {
  request?: ScannerRequest;
  rustPath?: string;
  rustArgs?: string[];
  rustBatchSize?: number;
  rustThreads?: number;
  rustTimeoutMs?: number;
  tsOptions?: ScanOptions;
  demo?: boolean;
  platform?: string;
  arch?: string;
  bundledPath?: string;
  exists?: (path: string) => boolean;
  env?: NodeJS.ProcessEnv;
  onStatus?: (status: ScannerStatus) => void;
  /** Test hook: replace the TypeScript scanner. */
  startTypeScript?: TypeScriptScanStarter;
}

export interface ScannerHandle extends ScanHandle {
  status(): ScannerStatus;
}

export function demoScannerStatus(requested: ScannerRequest = "auto"): ScannerStatus {
  return {
    requested,
    active: "typescript",
    executable: null,
    bundled: false,
    fallback: null,
    notice: "Demo mode uses the TypeScript scanner.",
    error: null,
  };
}

export function scannerLabel(status: ScannerStatus): string {
  if (status.active === "rust") return "Rust scanner — Windows x64";
  if (status.notice === "Demo mode uses the TypeScript scanner.") return "TypeScript scanner — demo";
  if (status.fallback?.reason === "unsupported-platform") return "TypeScript scanner — platform fallback";
  if (status.fallback) return "TypeScript scanner — fallback active";
  if (status.requested === "typescript") return "TypeScript scanner — selected manually";
  return "TypeScript scanner";
}

export function scannerNotice(status: ScannerStatus): string | null {
  return status.fallback?.message ?? status.notice ?? status.error;
}

function fallbackFromPlan(reason: string, notice: string | null): ScannerFallback | null {
  if (!notice) return null;
  if (reason === "rust-unavailable" || reason === "unsupported-platform") {
    return { reason, message: notice };
  }
  return null;
}

function describeFallback(reason: ScannerFallbackReason, message: string): string {
  switch (reason) {
    case "rust-start-failed":
      return `Rust scanner could not start: ${message}`;
    case "rust-partial-failure":
      return `Rust scanner stopped after partial results: ${message}`;
    case "rust-protocol-error":
      return `Rust scanner returned incompatible data: ${message}`;
    case "rust-failed":
      return `Rust scanner failed: ${message}`;
    default:
      return message;
  }
}

function resetSnapshot(previous: ScanSnapshot | null): ScanSnapshot {
  const reset = emptySnapshot();
  if (previous) {
    reset.total = previous.total;
    reset.used = previous.used;
    reset.available = previous.available;
  }
  return reset;
}

function fallbackReasonFor(
  diagnostics: ReturnType<RustScanHandle["diagnostics"]>,
  snapshot: ScanSnapshot,
): ScannerFallbackReason {
  if (diagnostics.protocolError) return "rust-protocol-error";
  if (!diagnostics.started) return "rust-start-failed";
  if (diagnostics.entries > 0 || snapshot.measured > 0) return "rust-partial-failure";
  return "rust-failed";
}

/**
 * Run the Rust scanner first on supported Windows x64 installations. Any
 * startup, process, or protocol failure falls back to a fresh TypeScript scan.
 * Partial Rust results are never merged into the fallback result.
 */
export function startScanner(
  layout: Layout,
  onUpdate: (snapshot: ScanSnapshot) => void,
  options: ScannerRunOptions = {},
): ScannerHandle {
  const plan = resolveScannerPlan({
    request: options.request,
    platform: options.platform,
    arch: options.arch,
    explicitPath: options.rustPath,
    env: options.env,
    bundledPath: options.bundledPath,
    exists: options.exists,
    demo: options.demo,
  });
  const tsStarter = options.startTypeScript ?? startScan;
  let status: ScannerStatus = {
    requested: plan.request,
    active: plan.engine,
    executable: plan.executable,
    bundled: plan.bundled,
    fallback: fallbackFromPlan(plan.reason, plan.notice),
    notice: plan.notice,
    error: null,
  };
  let cancelled = false;
  let rustHandle: RustScanHandle | null = null;
  let tsHandle: ScanHandle | null = null;
  let fallbackStarted = false;

  const publish = () => options.onStatus?.({ ...status, fallback: status.fallback ? { ...status.fallback } : null });

  const runTypeScript = async (previous: ScanSnapshot | null = null): Promise<ScanSnapshot> => {
    let snapshot: ScanSnapshot;
    try {
      tsHandle = tsStarter(layout, onUpdate, options.tsOptions);
      snapshot = await tsHandle.done;
    } catch (error) {
      const message = error instanceof Error ? error.message : String(error);
      if (cancelled) {
        const cancelledSnapshot = { ...resetSnapshot(previous), phase: "cancelled" as const };
        onUpdate(cancelledSnapshot);
        return cancelledSnapshot;
      }
      const combined = status.fallback
        ? `${status.fallback.message}; TypeScript fallback failed: ${message}`
        : message;
      status = { ...status, error: combined, notice: combined };
      publish();
      const failed = { ...resetSnapshot(previous), phase: "failed" as const, error: combined };
      onUpdate(failed);
      return failed;
    }
    if (snapshot.phase === "failed") {
      if (cancelled) {
        const cancelledSnapshot = { ...snapshot, phase: "cancelled" as const, error: undefined };
        onUpdate(cancelledSnapshot);
        return cancelledSnapshot;
      }
      const message = snapshot.error ?? "TypeScript scanner failed";
      const combined = status.fallback
        ? `${status.fallback.message}; TypeScript fallback failed: ${message}`
        : message;
      status = { ...status, error: combined, notice: combined };
      publish();
      const failed = { ...snapshot, error: combined };
      onUpdate(failed);
      return failed;
    }
    if (cancelled && snapshot.phase !== "completed") {
      const cancelledSnapshot = { ...snapshot, phase: "cancelled" as const, error: undefined };
      onUpdate(cancelledSnapshot);
      return cancelledSnapshot;
    }
    return snapshot;
  };

  const runFallback = async (reason: ScannerFallbackReason, message: string, previous: ScanSnapshot | null): Promise<ScanSnapshot> => {
    if (cancelled) {
      status = { ...status, notice: "Analysis cancelled; no fallback was started." };
      publish();
      const cancelledSnapshot = { ...(previous ?? resetSnapshot(null)), phase: "cancelled" as const, error: undefined };
      onUpdate(cancelledSnapshot);
      return cancelledSnapshot;
    }
    if (fallbackStarted) {
      const failed = previous ?? resetSnapshot(null);
      return { ...failed, phase: "failed", error: message };
    }
    fallbackStarted = true;
    const readable = describeFallback(reason, message);
    status = {
      ...status,
      active: "typescript",
      fallback: { reason, message: readable },
      notice: `${readable} Using the TypeScript scanner.`,
      error: null,
    };
    publish();
    // Discard all Rust progress before starting the independent TypeScript scan.
    onUpdate(resetSnapshot(previous));
    return runTypeScript(previous);
  };

  const done = (async (): Promise<ScanSnapshot> => {
    publish();
    if (plan.engine === "typescript") return runTypeScript(null);

    try {
      rustHandle = startRustScan(layout, onUpdate, {
        executable: plan.executable ?? "",
        args: options.rustArgs,
        batchSize: options.rustBatchSize,
        threads: options.rustThreads,
        timeoutMs: options.rustTimeoutMs,
      });
    } catch (error) {
      const message = error instanceof Error ? error.message : String(error);
      return runFallback("rust-start-failed", message, null);
    }

    const rustSnapshot = await rustHandle.done;
    if (rustSnapshot.phase === "completed") return rustSnapshot;
    if (rustSnapshot.phase === "cancelled") return rustSnapshot;
    if (cancelled) {
      const cancelledSnapshot = { ...rustSnapshot, phase: "cancelled" as const, error: undefined };
      onUpdate(cancelledSnapshot);
      return cancelledSnapshot;
    }

    const diagnostics = rustHandle.diagnostics();
    const message = diagnostics.error ?? rustSnapshot.error ?? "Rust scanner failed";
    return runFallback(fallbackReasonFor(diagnostics, rustSnapshot), message, rustSnapshot);
  })();

  return {
    cancel() {
      if (cancelled) return;
      cancelled = true;
      rustHandle?.cancel();
      tsHandle?.cancel();
    },
    status() {
      return { ...status, fallback: status.fallback ? { ...status.fallback } : null };
    },
    done,
  };
}
