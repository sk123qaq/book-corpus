import { execFileSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const DESKTOP_ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const STAGE_ROOT = path.join(DESKTOP_ROOT, "stage");
const RUNTIME_DIR = path.join(STAGE_ROOT, "runtime");
const DOWNLOADS_DIR = path.join(STAGE_ROOT, "downloads");

const PYTHON_STANDALONE_URLS = {
  "linux-x64":
    "https://github.com/astral-sh/python-build-standalone/releases/download/20250115/cpython-3.12.8+20250115-x86_64-unknown-linux-gnu-install_only_stripped.tar.gz",
  "win32-x64":
    "https://github.com/astral-sh/python-build-standalone/releases/download/20250115/cpython-3.12.8+20250115-x86_64-pc-windows-msvc-install_only_stripped.tar.gz",
};

const RIPGREP_URLS = {
  "linux-x64":
    "https://github.com/BurntSushi/ripgrep/releases/download/14.1.1/ripgrep-14.1.1-x86_64-unknown-linux-musl.tar.gz",
  "win32-x64":
    "https://github.com/BurntSushi/ripgrep/releases/download/14.1.1/ripgrep-14.1.1-x86_64-pc-windows-msvc.zip",
};

const RUNTIME_PACKAGES = [
  "beautifulsoup4>=4.12",
  "numpy>=1.26",
  "pymupdf>=1.24,<2",
  "pypdf>=4",
  "cryptography>=3.1",
  "requests>=2.31",
  "pillow>=10",
  "markitdown[docx,xlsx,xls,pptx]==0.1.9",
  "mobi>=0.4.1",
];

function parseArgs(argv) {
  const opts = {
    platform: process.platform,
    arch: "x64",
    pythonDir: "",
    rgBin: "",
    skipPackages: false,
  };
  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    if (arg === "--platform" && argv[i + 1]) opts.platform = argv[++i];
    else if (arg === "--arch" && argv[i + 1]) opts.arch = argv[++i];
    else if (arg === "--python-dir" && argv[i + 1]) opts.pythonDir = argv[++i];
    else if (arg === "--rg-bin" && argv[i + 1]) opts.rgBin = argv[++i];
    else if (arg === "--skip-packages") opts.skipPackages = true;
  }
  return opts;
}

function which(cmd) {
  const pathEnv = process.env.PATH || "";
  const exts = process.platform === "win32" ? [".exe", ".cmd", ""] : [""];
  for (const dir of pathEnv.split(path.delimiter)) {
    if (!dir) continue;
    for (const ext of exts) {
      const cand = path.join(dir, `${cmd}${ext}`);
      if (fs.existsSync(cand) && fs.statSync(cand).isFile()) return cand;
    }
  }
  return null;
}

async function downloadIfMissing(url, destPath) {
  if (fs.existsSync(destPath) && fs.statSync(destPath).size > 0) {
    return destPath;
  }
  fs.mkdirSync(path.dirname(destPath), { recursive: true });
  console.log(`Downloading ${url} -> ${destPath}`);
  const resp = await fetch(url, { redirect: "follow" });
  if (!resp.ok) {
    throw new Error(`下载失败 (${resp.status}): ${url}`);
  }
  const buf = Buffer.from(await resp.arrayBuffer());
  const tmp = `${destPath}.part`;
  fs.writeFileSync(tmp, buf);
  fs.renameSync(tmp, destPath);
  return destPath;
}

function extractArchive(archivePath, outDir) {
  fs.mkdirSync(outDir, { recursive: true });
  if (archivePath.endsWith(".zip")) {
    if (process.platform === "win32") {
      execFileSync(
        "powershell",
        ["-NoProfile", "-Command", `Expand-Archive -Force -Path '${archivePath}' -DestinationPath '${outDir}'`],
        { stdio: "inherit" }
      );
    } else {
      execFileSync("unzip", ["-oq", archivePath, "-d", outDir], { stdio: "inherit" });
    }
    return;
  }
  execFileSync("tar", ["-xzf", archivePath, "-C", outDir], { stdio: "inherit" });
}

function findFileRecursive(dir, filename) {
  if (!fs.existsSync(dir)) return null;
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) {
      const found = findFileRecursive(full, filename);
      if (found) return found;
    } else if (entry.isFile() && entry.name === filename) {
      return full;
    }
  }
  return null;
}

async function main() {
  const opts = parseArgs(process.argv.slice(2));
  const targetKey = `${opts.platform}-${opts.arch}`;
  const pyTargetDir = path.join(RUNTIME_DIR, "python");
  const binTargetDir = path.join(RUNTIME_DIR, "bin");
  fs.mkdirSync(binTargetDir, { recursive: true });

  if (opts.pythonDir) {
    fs.rmSync(pyTargetDir, { recursive: true, force: true });
    fs.cpSync(path.resolve(opts.pythonDir), pyTargetDir, { recursive: true, verbatimSymlinks: true });
  } else {
    const pyUrl = PYTHON_STANDALONE_URLS[targetKey];
    if (!pyUrl) throw new Error(`暂不支持自动拉取独立 Python 的平台：${targetKey}`);
    const archivePath = path.join(DOWNLOADS_DIR, path.basename(pyUrl));
    await downloadIfMissing(pyUrl, archivePath);
    fs.rmSync(pyTargetDir, { recursive: true, force: true });
    const unpackTmp = path.join(STAGE_ROOT, "_unpack_python");
    fs.rmSync(unpackTmp, { recursive: true, force: true });
    extractArchive(archivePath, unpackTmp);
    const extractedPython = fs.existsSync(path.join(unpackTmp, "python")) ? path.join(unpackTmp, "python") : unpackTmp;
    fs.renameSync(extractedPython, pyTargetDir);
    fs.rmSync(unpackTmp, { recursive: true, force: true });
  }

  const pyExe =
    opts.platform === "win32"
      ? path.join(pyTargetDir, "python.exe")
      : path.join(pyTargetDir, "bin", "python3");
  if (!fs.existsSync(pyExe)) {
    throw new Error(`未找到目标 Python 解释器：${pyExe}`);
  }

  if (!opts.skipPackages && opts.platform === process.platform) {
    const uvBin = which("uv");
    if (uvBin) {
      execFileSync(uvBin, ["pip", "install", "--python", pyExe, ...RUNTIME_PACKAGES], { stdio: "inherit" });
    } else {
      execFileSync(pyExe, ["-m", "pip", "install", "--upgrade", ...RUNTIME_PACKAGES], { stdio: "inherit" });
    }
  }

  const rgName = opts.platform === "win32" ? "rg.exe" : "rg";
  const rgDest = path.join(binTargetDir, rgName);
  if (opts.rgBin) {
    fs.copyFileSync(path.resolve(opts.rgBin), rgDest);
  } else if (opts.platform === process.platform && which("rg")) {
    fs.copyFileSync(which("rg"), rgDest);
  } else {
    const rgUrl = RIPGREP_URLS[targetKey];
    if (!rgUrl) throw new Error(`暂不支持自动拉取 ripgrep 的平台：${targetKey}`);
    const rgArchive = path.join(DOWNLOADS_DIR, path.basename(rgUrl));
    await downloadIfMissing(rgUrl, rgArchive);
    const rgUnpack = path.join(STAGE_ROOT, "_unpack_rg");
    fs.rmSync(rgUnpack, { recursive: true, force: true });
    extractArchive(rgArchive, rgUnpack);
    const foundRg = findFileRecursive(rgUnpack, rgName);
    if (!foundRg) throw new Error(`压缩包内未找到 ${rgName}`);
    fs.copyFileSync(foundRg, rgDest);
    fs.rmSync(rgUnpack, { recursive: true, force: true });
  }
  if (opts.platform !== "win32") {
    fs.chmodSync(rgDest, 0o755);
  }

  if (opts.platform === process.platform && !opts.skipPackages) {
    const env = {
      ...process.env,
      PYTHONPATH: path.join(RUNTIME_DIR, "src"),
      BOOKS_RG: rgDest,
      BOOK_CORPUS_APP_DIR: path.join(RUNTIME_DIR, "apps"),
    };
    execFileSync(
      pyExe,
      ["-c", "import bookcorpus, bs4, numpy, pymupdf, pypdf, markitdown, mobi; print('runtime-imports-ok')"],
      { env, stdio: "inherit" }
    );
    execFileSync(pyExe, ["-m", "bookcorpus.desktop_api", "doctor"], { env, stdio: "inherit" });
  }

  console.log(`Staged Python & rg ready at ${RUNTIME_DIR}`);
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
