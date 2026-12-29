import { randomUUID } from "node:crypto";
import { CATEGORIES, type CategoryId } from "./categories";
import { diskSpace, type Item, type ItemKind, type ScanHandle, type ScanPhase, type ScanSnapshot } from "./scan";
import type { Layout } from "./layout";
import { normalPath } from "./windows/paths";
import {
  launchRustScanner,
  RustProtocolError,
  type RustEntry,
  type RustIssue,
  type RustRuntimeStats,
  type RustScanMetrics,
  type RustScanRequest,
  type RustScannerHandle,
} from "./rust-scanner";

export interface RustScanOptions {
  executable: string;
  /** Diagnostic/test arguments passed to the executable. */
  args?: string[];
  batchSize?: number;
  threads?: number;
  timeoutMs?: number;
  /** Development instrumentation for adapter and Rust process metrics. */
  onMetrics?: (metrics: RustScanMetrics, runtime: RustRuntimeStats | null) => void;
}

export interface RustScanDiagnostics {
  /** True after a valid scan_started event. */
  started: boolean;
  /** Number of normalized entries retained by the integration adapter. */
  entries: number;
  /** True for malformed or incompatible protocol events. */
  protocolError: boolean;
  error: string | null;
}

export interface RustScanHandle extends ScanHandle {
  diagnostics(): RustScanDiagnostics;
}

interface RunningTotals {
  sizes: Record<CategoryId, number>;
  measured: number;
}

function emptyItems(): Record<CategoryId, Item[]> {
  const result = {} as Record<CategoryId, Item[]>;
  for (const category of CATEGORIES) result[category.id] = [];
  return result;
}

function emptySizes(): Record<CategoryId, number> {
  const result = {} as Record<CategoryId, number>;
  for (const category of CATEGORIES) result[category.id] = 0;
  return result;
}

function itemKind(type: string): ItemKind {
  return ["file", "directory", "symlink", "junction", "reparse", "unknown"].includes(type)
    ? (type as ItemKind)
    : "unknown";
}

function snapshotFrom(
  items: Record<CategoryId, Item[]>,
  errors: RustIssue[],
  volume: { totalBytes: number; usedBytes: number; availableBytes: number },
  phase: ScanPhase,
  current = "",
  error?: string,
  totals?: { measuredBytes: number; categoryBytes: Record<string, number> },
  sort = false,
  running?: RunningTotals,
): ScanSnapshot {
  if (sort) for (const list of Object.values(items)) list.sort((left, right) => right.size - left.size);
  const sizes = emptySizes();
  if (totals) {
    for (const category of CATEGORIES) sizes[category.id] = totals.categoryBytes[category.id] ?? 0;
  } else if (running) {
    for (const category of CATEGORIES) sizes[category.id] = running.sizes[category.id];
  } else {
    for (const category of CATEGORIES) {
      sizes[category.id] = items[category.id].reduce((total, item) => total + item.size, 0);
    }
  }
  const measured = totals?.measuredBytes ?? running?.measured ?? CATEGORIES.reduce((total, category) => total + sizes[category.id], 0);
  const snapshot: ScanSnapshot = {
    phase,
    total: volume.totalBytes,
    used: volume.usedBytes,
    available: volume.availableBytes,
    measured,
    sizes,
    items,
    current,
    blocked: errors.map((issue) => issue.displayPath),
  };
  if (error) snapshot.error = error;
  return snapshot;
}

/**
 * Adapter from the Rust NDJSON scanner to the existing ScanSnapshot interface.
 * The fallback orchestrator decides whether to use this result or restart with
 * the TypeScript scanner.
 */
export function startRustScan(layout: Layout, onUpdate: (snapshot: ScanSnapshot) => void, options: RustScanOptions): RustScanHandle {
  if (process.platform !== "win32") throw new Error("the Rust scanner is only available on Windows");
  let cancelled = false;
  let scanner: RustScannerHandle | null = null;
  let started = false;
  let protocolError = false;
  let failure: string | null = null;
  let entryCount = 0;
  const items = emptyItems();
  const issues: RustIssue[] = [];
  const running: RunningTotals = { sizes: emptySizes(), measured: 0 };
  let current = "";
  let volume = {
    id: layout.drive.id,
    mount: layout.drive.mount,
    totalBytes: layout.drive.capacity ?? 0,
    usedBytes: 0,
    availableBytes: layout.drive.freeSpace ?? 0,
  };
  const done = (async (): Promise<ScanSnapshot> => {
    try {
      const space = await diskSpace(layout.drive);
      volume = {
        id: layout.drive.id,
        mount: layout.drive.mount,
        totalBytes: space.total || layout.drive.capacity || 0,
        usedBytes: space.used,
        availableBytes: space.available,
      };
      if (cancelled) {
        const snapshot = snapshotFrom(emptyItems(), [], volume, "cancelled");
        onUpdate(snapshot);
        return snapshot;
      }
      const skipPaths = layout.drive.mounts
        .map((mount) => mount.point)
        .filter((path) => normalPath(path) !== normalPath(layout.drive.mount));
      // Match the TypeScript scanner's category order so the first visible
      // category (Apps) populates first while later roots are still pending.
      const categoryOrder = CATEGORIES.map((category) => category.id as string);
      const orderedRoots = [...layout.roots].sort(
        (left, right) => categoryOrder.indexOf(left.category) - categoryOrder.indexOf(right.category),
      );
      const request: RustScanRequest = {
        type: "scan_request",
        schemaVersion: "1.0",
        requestId: randomUUID(),
        roots: orderedRoots.map((root) => ({
          path: root.path,
          category: root.category,
          ...(root.hidden ? { hiddenCategory: root.hidden } : {}),
        })),
        skipPaths,
        foreignPaths: [],
        volume,
        options: {
          batchSize: Math.max(1, Math.min(1_000, options.batchSize ?? 200)),
          threads: Math.max(1, options.threads ?? 6),
          collectEntries: true,
        },
      };
      onUpdate(snapshotFrom(items, issues, volume, "scanning", "", undefined, undefined, false, running));
      scanner = launchRustScanner(request, {
        executable: options.executable,
        args: options.args,
        timeoutMs: options.timeoutMs,
        retainEntries: false,
        onEvent: (event) => {
          const value = event as { type?: string; entries?: unknown; root?: unknown; path?: unknown };
          if (value.type === "scan_started") {
            started = true;
          } else if (value.type === "entries_batch" && Array.isArray(value.entries)) {
            for (const valueEntry of value.entries) {
              if (!valueEntry || typeof valueEntry !== "object") continue;
              const entry = valueEntry as RustEntry;
              if (!CATEGORIES.some((category) => category.id === entry.category)) continue;
              items[entry.category].push({
                path: entry.displayPath,
                size: entry.logicalBytes,
                dir: entry.type === "directory",
                kind: itemKind(entry.type),
              });
              entryCount++;
              running.sizes[entry.category] += entry.logicalBytes;
              running.measured += entry.logicalBytes;
            }
            onUpdate(snapshotFrom(items, issues, volume, "scanning", current, undefined, undefined, false, running));
          } else if (value.type === "progress") {
            current = typeof value.root === "string" ? value.root : "";
            onUpdate(snapshotFrom(items, issues, volume, "scanning", current, undefined, undefined, false, running));
          } else if (value.type === "scan_error" || value.type === "scan_warning") {
            const issue = value as unknown as RustIssue;
            if (issue.displayPath && issue.pathKey) issues.push(issue);
          }
        },
      });
      const result = await scanner.result;
      options.onMetrics?.(result.metrics, result.runtime);
      const final = snapshotFrom(
        items,
        result.errors,
        volume,
        result.phase,
        "",
        result.error ?? undefined,
        { measuredBytes: result.summary.measuredBytes, categoryBytes: result.summary.categoryBytes },
        true,
      );
      onUpdate(final);
      return final;
    } catch (error) {
      const message = error instanceof Error ? error.message : String(error);
      failure = message;
      protocolError = error instanceof RustProtocolError;
      const failed = snapshotFrom(items, issues, volume, "failed", "", message, undefined, true, running);
      onUpdate(failed);
      return failed;
    }
  })();
  return {
    cancel() {
      cancelled = true;
      scanner?.cancel();
    },
    diagnostics() {
      return { started, entries: entryCount, protocolError, error: failure };
    },
    done,
  };
}
