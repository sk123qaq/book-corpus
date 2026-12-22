import { execFileSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const DESKTOP_ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const REPO_ROOT = path.resolve(DESKTOP_ROOT, "..");
const STAGE_RUNTIME = path.join(DESKTOP_ROOT, "stage", "runtime");

const SKIP_DIR_NAMES = new Set(["__pycache__", ".pytest_cache", ".mypy_cache", ".ruff_cache", "缓存", "运行记录"]);

function copyTreeFiltered(srcDir, dstDir) {
  if (!fs.existsSync(srcDir)) {
    throw new Error(`源目录不存在：${srcDir}`);
  }
  fs.mkdirSync(dstDir, { recursive: true });
  let count = 0;
  for (const entry of fs.readdirSync(srcDir, { withFileTypes: true })) {
    if (SKIP_DIR_NAMES.has(entry.name)) continue;
    if (entry.name.endsWith(".pyc") || entry.name.endsWith(".pyo")) continue;
    const src = path.join(srcDir, entry.name);
    const dst = path.join(dstDir, entry.name);
    if (entry.isDirectory()) {
      count += copyTreeFiltered(src, dst);
    } else if (entry.isFile()) {
      fs.copyFileSync(src, dst);
      count += 1;
    }
  }
  return count;
}

function ensureDesktopIconPng(iconSvg, iconOut) {
  const hasPng = fs.existsSync(iconOut);
  const needsRegen =
    !hasPng ||
    (fs.existsSync(iconSvg) && fs.statSync(iconSvg).mtimeMs > fs.statSync(iconOut).mtimeMs);
  if (!needsRegen) {
    return;
  }
  try {
    fs.mkdirSync(path.dirname(iconOut), { recursive: true });
    execFileSync("rsvg-convert", ["-w", "512", "-h", "512", iconSvg, "-o", iconOut], { stdio: "pipe" });
  } catch (err) {
    if (err && err.code === "ENOENT" && hasPng) {
      return;
    }
    throw new Error(
      `Failed to generate ${iconOut} from ${iconSvg}: ${err?.message || err}. Ensure rsvg-convert is installed or commit a 512x512 icon.png.`
    );
  }
}

for (const sub of ["src", "apps", "skills"]) {
  fs.rmSync(path.join(STAGE_RUNTIME, sub), { recursive: true, force: true });
}

const srcFiles = copyTreeFiltered(
  path.join(REPO_ROOT, "src", "bookcorpus"),
  path.join(STAGE_RUNTIME, "src", "bookcorpus")
);
const appFiles = copyTreeFiltered(path.join(REPO_ROOT, "apps"), path.join(STAGE_RUNTIME, "apps"));
const skillScripts = copyTreeFiltered(
  path.join(REPO_ROOT, ".agents", "skills", "ebook-to-md", "scripts"),
  path.join(STAGE_RUNTIME, "skills", "ebook-to-md", "scripts")
);
const skillMdSrc = path.join(REPO_ROOT, ".agents", "skills", "ebook-to-md", "SKILL.md");
if (fs.existsSync(skillMdSrc)) {
  fs.copyFileSync(skillMdSrc, path.join(STAGE_RUNTIME, "skills", "ebook-to-md", "SKILL.md"));
}

const iconSvg = path.join(DESKTOP_ROOT, "resources", "icon.svg");
const iconOut = path.join(DESKTOP_ROOT, "resources", "icon.png");
ensureDesktopIconPng(iconSvg, iconOut);

console.log(
  `Staged runtime resources: src=${srcFiles}, apps=${appFiles}, skill_scripts=${skillScripts}, icon=${iconOut}`
);
