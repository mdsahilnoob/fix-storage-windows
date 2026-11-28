import { spawnSync } from "node:child_process";
import { existsSync, promises as fsp } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

const cargoHome = process.env.CARGO_HOME;
const cargo = cargoHome && existsSync(join(cargoHome, "bin", "cargo.exe")) ? join(cargoHome, "bin", "cargo.exe") : "cargo";
const scannerDir = join(import.meta.dir, "..", "scanner-rust");
const root = await fsp.mkdtemp(join(tmpdir(), "fix-storage-enum-"));
try {
  for (let dir = 0; dir < 10; dir++) {
    const folder = join(root, `dir-${dir}`);
    await fsp.mkdir(folder);
    for (let index = 0; index < 1000; index++) {
      await fsp.writeFile(join(folder, `file-${index}.bin`), Buffer.alloc(64, 7));
    }
  }
  const run = spawnSync(cargo, ["run", "--release", "--example", "enum-compare", "--", root, "10"], {
    cwd: scannerDir,
    encoding: "utf8",
    maxBuffer: 16 * 1024 * 1024,
    env: process.env,
  });
  if (run.status !== 0) throw new Error(run.stderr || "enum-compare failed");
  const parsed = JSON.parse(run.stdout);
  console.log(JSON.stringify(parsed, null, 2));
} finally {
  await fsp.rm(root, { recursive: true, force: true });
}
