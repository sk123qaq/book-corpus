"use strict";

const fs = require("node:fs");
const path = require("node:path");
const crypto = require("node:crypto");

const DEFAULT_CONFIG = {
  currentWorkspace: "",
  recentWorkspaces: [],
  minimizeToTray: true,
  windowBounds: { width: 1280, height: 840 },
};

function atomicWriteJson(filePath, data, mode = 0o644) {
  fs.mkdirSync(path.dirname(filePath), { recursive: true });
  const tmpPath = `${filePath}.tmp.${crypto.randomBytes(4).toString("hex")}`;
  fs.writeFileSync(tmpPath, JSON.stringify(data, null, 2) + "\n", {
    encoding: "utf8",
    mode,
  });
  fs.renameSync(tmpPath, filePath);
}

function loadDesktopConfig(userDataDir) {
  const cfgPath = path.join(userDataDir, "desktop-config.json");
  try {
    const raw = fs.readFileSync(cfgPath, "utf8");
    const parsed = JSON.parse(raw);
    if (!parsed || typeof parsed !== "object") {
      return { ...DEFAULT_CONFIG };
    }
    const recent = Array.isArray(parsed.recentWorkspaces)
      ? parsed.recentWorkspaces.filter((x) => typeof x === "string" && x.trim())
      : [];
    return {
      currentWorkspace: typeof parsed.currentWorkspace === "string" ? parsed.currentWorkspace : "",
      recentWorkspaces: recent.slice(0, 8),
      minimizeToTray: parsed.minimizeToTray !== false,
      windowBounds:
        parsed.windowBounds && typeof parsed.windowBounds === "object"
          ? {
              width: Number(parsed.windowBounds.width) || 1280,
              height: Number(parsed.windowBounds.height) || 840,
            }
          : { width: 1280, height: 840 },
    };
  } catch {
    return { ...DEFAULT_CONFIG };
  }
}

function saveDesktopConfig(userDataDir, cfg) {
  const cfgPath = path.join(userDataDir, "desktop-config.json");
  const normalized = {
    currentWorkspace: String(cfg.currentWorkspace || ""),
    recentWorkspaces: Array.isArray(cfg.recentWorkspaces) ? cfg.recentWorkspaces.slice(0, 8) : [],
    minimizeToTray: cfg.minimizeToTray !== false,
    windowBounds: cfg.windowBounds || { width: 1280, height: 840 },
  };
  atomicWriteJson(cfgPath, normalized);
  return normalized;
}

function recordWorkspace(cfg, workspaceRoot) {
  const resolved = path.resolve(String(workspaceRoot || ""));
  const recent = [resolved, ...(cfg.recentWorkspaces || []).filter((p) => path.resolve(p) !== resolved)].slice(0, 8);
  return {
    ...cfg,
    currentWorkspace: resolved,
    recentWorkspaces: recent,
  };
}

function findExecutableOnPath(name, platform = process.platform) {
  const pathEnv = process.env.PATH || "";
  const exts = platform === "win32" ? [".exe", ".cmd", ".bat", ""] : [""];
  for (const dir of pathEnv.split(path.delimiter)) {
    if (!dir) continue;
    for (const ext of exts) {
      const candidate = path.join(dir, `${name}${ext}`);
      try {
        if (fs.statSync(candidate).isFile()) {
          return candidate;
        }
      } catch {
        // ignore missing candidate
      }
    }
  }
  return null;
}

function resolveRuntimePaths({ isPackaged, resourcesPath, repoRoot, platform = process.platform }) {
  if (isPackaged) {
    const runtimeRoot = path.join(resourcesPath, "runtime");
    const pythonBin =
      platform === "win32"
        ? path.join(runtimeRoot, "python", "python.exe")
        : path.join(runtimeRoot, "python", "bin", "python3");
    const rgCandidate = path.join(runtimeRoot, "bin", platform === "win32" ? "rg.exe" : "rg");
    return {
      mode: "packaged",
      runtimeRoot,
      pythonBin,
      appDir: path.join(runtimeRoot, "apps"),
      srcDir: path.join(runtimeRoot, "src"),
      skillsDir: path.join(runtimeRoot, "skills"),
      rgBin: fs.existsSync(rgCandidate) ? rgCandidate : findExecutableOnPath("rg", platform),
    };
  }

  const venvPython =
    platform === "win32"
      ? path.join(repoRoot, ".venv", "Scripts", "python.exe")
      : path.join(repoRoot, ".venv", "bin", "python");
  const envPython = (process.env.BOOK_CORPUS_PYTHON || "").trim();
  const pythonBin =
    envPython ||
    (fs.existsSync(venvPython) ? venvPython : findExecutableOnPath(platform === "win32" ? "python" : "python3", platform)) ||
    (platform === "win32" ? "python" : "python3");

  return {
    mode: "dev",
    runtimeRoot: repoRoot,
    pythonBin,
    appDir: path.join(repoRoot, "apps"),
    srcDir: path.join(repoRoot, "src"),
    skillsDir: path.join(repoRoot, ".agents", "skills"),
    rgBin: (process.env.BOOKS_RG || "").trim() || findExecutableOnPath("rg", platform),
  };
}

module.exports = {
  DEFAULT_CONFIG,
  atomicWriteJson,
  findExecutableOnPath,
  loadDesktopConfig,
  recordWorkspace,
  resolveRuntimePaths,
  saveDesktopConfig,
};
