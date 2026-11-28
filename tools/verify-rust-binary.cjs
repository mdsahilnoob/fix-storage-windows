#!/usr/bin/env node
"use strict";

const crypto = require("node:crypto");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");

const ROOT = path.resolve(__dirname, "..");
const DEFAULT_BINARY = path.join(ROOT, "bin", "rust", "fix-storage-scanner-rust.exe");
const DEFAULT_MANIFEST = path.join(ROOT, "bin", "rust", "manifest.json");

function arg(name, fallback) {
  const index = process.argv.indexOf(name);
  return index >= 0 && process.argv[index + 1] ? process.argv[index + 1] : fallback;
}

const binaryPath = path.resolve(arg("--binary", DEFAULT_BINARY));
const manifestPath = path.resolve(arg("--manifest", DEFAULT_MANIFEST));
const target = arg("--target", "x86_64-pc-windows-gnu");
const update = process.argv.includes("--update");

function fail(message) {
  console.error(`fix-storage: Rust binary verification failed: ${message}`);
  process.exit(1);
}

if (!fs.existsSync(binaryPath)) fail(`missing binary ${binaryPath}`);
const bytes = fs.readFileSync(binaryPath);
if (bytes.length < 0x40 || bytes.toString("ascii", 0, 2) !== "MZ") fail("missing DOS header");
const peOffset = bytes.readUInt32LE(0x3c);
if (peOffset + 6 > bytes.length || bytes.readUInt32LE(peOffset) !== 0x00004550) fail("missing PE header");
const machine = bytes.readUInt16LE(peOffset + 4);
if (machine !== 0x8664) fail(`unexpected PE machine 0x${machine.toString(16)}`);
const sha256 = crypto.createHash("sha256").update(bytes).digest("hex").toUpperCase();
const size = bytes.length;

const versionRun = spawnSync(binaryPath, ["--version"], { encoding: "utf8", timeout: 10_000, windowsHide: true });
if (versionRun.error) fail(versionRun.error.message);
if (versionRun.status !== 0) fail(`--version exited ${versionRun.status}: ${versionRun.stderr}`);
const versionMatch = /^fix-storage-scanner-rust\s+(\S+)\s*$/.exec(String(versionRun.stdout).trim());
if (!versionMatch) fail(`unexpected --version output: ${JSON.stringify(versionRun.stdout)}`);
const version = versionMatch[1];

const actual = {
  name: "fix-storage-scanner-rust",
  version,
  target,
  architecture: "x86_64",
  sha256,
  size,
};

if (update) {
  fs.mkdirSync(path.dirname(DEFAULT_BINARY), { recursive: true });
  if (path.resolve(binaryPath) !== path.resolve(DEFAULT_BINARY)) {
    fs.copyFileSync(binaryPath, DEFAULT_BINARY);
  }
  fs.writeFileSync(DEFAULT_MANIFEST, `${JSON.stringify(actual, null, 2)}\n`, "utf8");
  console.log(JSON.stringify({ updated: true, binary: DEFAULT_BINARY, manifest: DEFAULT_MANIFEST, ...actual }, null, 2));
  process.exit(0);
}

if (!fs.existsSync(manifestPath)) fail(`missing manifest ${manifestPath}`);
let expected;
try {
  expected = JSON.parse(fs.readFileSync(manifestPath, "utf8"));
} catch (error) {
  fail(`invalid manifest: ${error.message}`);
}
for (const key of ["name", "version", "target", "architecture", "sha256", "size"]) {
  if (expected[key] !== actual[key]) {
    fail(`${key} mismatch: expected ${JSON.stringify(expected[key])}, got ${JSON.stringify(actual[key])}`);
  }
}
console.log(JSON.stringify({ verified: true, binary: binaryPath, manifest: manifestPath, ...actual }, null, 2));
