import { afterEach, expect, test } from "bun:test";
import { spawnSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { join } from "node:path";

const root = join(import.meta.dir, "..");
const bin = join(root, "bin", "fix-storage.cjs");
const packageJson = JSON.parse(readFileSync(join(root, "package.json"), "utf8")) as { version: string };
const runs: Array<ReturnType<typeof spawnSync>> = [];

function run(args: string[]) {
  const result = spawnSync(process.env.NODE_BINARY ?? "node", [bin, ...args], { encoding: "utf8" });
  runs.push(result);
  return result;
}

afterEach(() => {
  runs.length = 0;
});

const cleanupForms: string[][] = [
  ["--clean"],
  ["--delete"],
  ["--remove"],
  ["--recycle"],
  ["--apply"],
  ["--execute"],
  ["--dry-run"],
  ["--empty-trash"],
  ["--help", "--delete"],
  ["--json", "--clean"],
  ["--drive", "C:", "--remove"],
  ["--clean=value"],
  ["--version", "--clean"],
  ["--doctor", "--delete"],
];

test("every cleanup form is rejected with exit code 2 before other work", () => {
  for (const args of cleanupForms) {
    const result = run(args);
    expect({ args, status: result.status, stderr: String(result.stderr) }).toMatchObject({
      args,
      status: 2,
      stderr: expect.stringContaining("automated cleanup is not supported in v1"),
    });
    expect(result.stdout).toBe("");
  }
});

test("cleanup rejection is not masked by help", () => {
  const result = run(["--help", "--delete"]);
  expect(result.status).toBe(2);
  expect(result.stderr).toContain("READ-ONLY");
});

test("invalid scanner selections are rejected explicitly", () => {
  const forms = [
    ["--scanner"],
    ["--scanner", "bogus"],
    ["--scanner="],
    ["--scanner=bogus"],
    ["--scanner-rust-path"],
    ["--scanner-rust-path="],
    ["--scanner-rust-path", "--demo"],
    ["--scanner-rust-path=--demo"],
  ];
  for (const args of forms) {
    const result = run(args);
    expect(result.status).toBe(2);
    expect(result.stderr).toMatch(/--scanner|--scanner-rust-path/);
  }
});

test("missing or empty --drive values are rejected instead of selecting a default drive", () => {
  const forms = [
    ["--drive"],
    ["--drive", ""],
    ["--drive", "   "],
    ["--drive="],
    ["--drive=   "],
  ];

  for (const args of forms) {
    const result = run(args);
    expect({ args, status: result.status, stderr: String(result.stderr) }).toMatchObject({
      args,
      status: 2,
      stderr: expect.stringContaining("--drive needs a drive"),
    });
    expect(result.stdout).toBe("");
  }
});

test("help alone still exits successfully and describes read-only mode", () => {
  const result = run(["--help"]);
  expect(result.status).toBe(0);
  expect(result.stdout).toContain("READ-ONLY storage analysis");
  expect(result.stdout).toContain("No files are deleted");
  expect(result.stdout).toContain("--version");
  expect(result.stdout).toContain("--doctor");
  expect(result.stdout).toContain("uninstall.ps1");
});

test("--version prints the installed package version and exits successfully", () => {
  const result = run(["--version"]);
  expect(result.status).toBe(0);
  expect(String(result.stdout).trim()).toBe(`fix-storage-windows ${packageJson.version}`);
  expect(String(result.stderr)).toBe("");
});

test("--doctor prints read-only diagnostics with version, install path and runtime details", () => {
  const result = run(["--doctor"]);
  expect(result.status).toBe(0);
  const output = String(result.stdout);
  expect(output).toContain(`fix-storage-windows ${packageJson.version}`);
  expect(output).toContain(`Install directory: ${root}`);
  expect(output).toMatch(/Node\.js: v\d+\.\d+\.\d+/);
  expect(output).toContain(`Platform: ${process.platform} ${process.arch}`);
  expect(output).toContain("Bundled Rust scanner:");
  expect(output).toContain("READ-ONLY");
  expect(String(result.stderr)).toBe("");
});
