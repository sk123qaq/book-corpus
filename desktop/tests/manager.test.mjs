import assert from "node:assert/strict";
import fs from "node:fs";
import { createRequire } from "node:module";
import os from "node:os";
import path from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";

const require = createRequire(import.meta.url);
const config = require("../src/main/config.js");
const secrets = require("../src/main/secrets.js");
const { PythonManager, isPortOpen } = require("../src/main/python-manager.js");

const DESKTOP_ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const REPO_ROOT = path.resolve(DESKTOP_ROOT, "..");

test("config persistence and runtime path resolution (dev & packaged)", () => {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "bc-desktop-cfg-"));
  try {
    const initial = config.loadDesktopConfig(tmp);
    assert.equal(initial.currentWorkspace, "");
    assert.equal(initial.minimizeToTray, true);

    const updated = config.recordWorkspace(initial, path.join(tmp, "my-books"));
    config.saveDesktopConfig(tmp, updated);
    const reloaded = config.loadDesktopConfig(tmp);
    assert.equal(reloaded.currentWorkspace, path.resolve(tmp, "my-books"));
    assert.deepEqual(reloaded.recentWorkspaces, [path.resolve(tmp, "my-books")]);

    const devPaths = config.resolveRuntimePaths({
      isPackaged: false,
      resourcesPath: "",
      repoRoot: REPO_ROOT,
      platform: "linux",
    });
    assert.equal(devPaths.mode, "dev");
    assert.equal(devPaths.appDir, path.join(REPO_ROOT, "apps"));
    assert.equal(devPaths.srcDir, path.join(REPO_ROOT, "src"));

    const pkgLinux = config.resolveRuntimePaths({
      isPackaged: true,
      resourcesPath: "/opt/BookCorpus/resources",
      repoRoot: REPO_ROOT,
      platform: "linux",
    });
    assert.equal(pkgLinux.pythonBin, "/opt/BookCorpus/resources/runtime/python/bin/python3");
    assert.equal(pkgLinux.appDir, "/opt/BookCorpus/resources/runtime/apps");

    const pkgWin = config.resolveRuntimePaths({
      isPackaged: true,
      resourcesPath: "C:\\Program Files\\BookCorpus\\resources",
      repoRoot: REPO_ROOT,
      platform: "win32",
    });
    assert.match(pkgWin.pythonBin, /runtime[\\/]python[\\/]python\.exe$/);
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true });
  }
});

test("secrets safeStorage encryption, fallback, and OpenAI/Anthropic env mapping", () => {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "bc-desktop-sec-"));
  try {
    const fakeSafeStorage = {
      isEncryptionAvailable: () => true,
      encryptString: (txt) => Buffer.from(`enc:${txt}`, "utf8"),
      decryptString: (buf) => buf.toString("utf8").replace(/^enc:/, ""),
    };

    const saved = secrets.saveSecrets(tmp, { modelApiKey: "sk-ant-123", mineruApiKey: "mn-1" }, fakeSafeStorage);
    assert.equal(saved.modelApiKey, "sk-ant-123");
    const rawJson = JSON.parse(fs.readFileSync(path.join(tmp, "secrets.json"), "utf8"));
    assert.equal(rawJson.modelApiKey.enc, "safeStorage");

    const loaded = secrets.loadSecrets(tmp, fakeSafeStorage);
    assert.equal(loaded.modelApiKey, "sk-ant-123");
    assert.equal(loaded.mineruApiKey, "mn-1");

    const antEnv = secrets.buildSecretEnv(loaded, "anthropic-messages");
    assert.equal(antEnv.BOOKS_MODEL_API_KEY, "sk-ant-123");
    assert.equal(antEnv.ANTHROPIC_API_KEY, "sk-ant-123");
    assert.equal(antEnv.MINERU_API_KEY, "mn-1");

    const oaEnv = secrets.buildSecretEnv(loaded, "openai-completions");
    assert.equal(oaEnv.OPENAI_API_KEY, "sk-ant-123");

    // 无 safeStorage 时回退到 plain-0600 编码
    secrets.saveSecrets(tmp, { modelApiKey: "sk-plain" }, null);
    const plain = secrets.loadSecrets(tmp, null);
    assert.equal(plain.modelApiKey, "sk-plain");
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true });
  }
});

test("PythonManager initializes workspace, launches home server on dynamic port, and cleans up", async () => {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "bc-desktop-mgr-"));
  const prevNoPdf = process.env.BOOKS_NO_PDF_VENV;
  const prevNoDocs = process.env.BOOKS_NO_DOCS_VENV;
  process.env.BOOKS_NO_PDF_VENV = "1";
  process.env.BOOKS_NO_DOCS_VENV = "1";

  const runtime = config.resolveRuntimePaths({
    isPackaged: false,
    resourcesPath: "",
    repoRoot: REPO_ROOT,
  });
  const mgr = new PythonManager(runtime);

  try {
    const ws = path.join(tmp, "ws");
    const initRes = await mgr.runDesktopApi(["init", "--root", ws]);
    assert.equal(initRes.ok, true);
    assert.equal(initRes.sample_installed, true);
    assert.equal(fs.existsSync(path.join(ws, "books.toml")), true);

    const urls = await mgr.setWorkspace(ws, { BOOKS_MODEL_API_KEY: "sk-test" });
    assert.ok(urls.home.startsWith("http://127.0.0.1:"));

    const homeUrl = await mgr.ensureService("home");
    assert.equal(homeUrl, urls.home);
    assert.equal(mgr.keyForUrl(`${homeUrl}/go/search?to=/`), "home");

    const resp = await fetch(homeUrl);
    assert.equal(resp.status, 200);
    const html = await resp.text();
    assert.match(html, /阿Q正传|书库/);

    const homePort = mgr.ports.home;
    assert.equal(await isPortOpen(homePort), true);
    await mgr.stopAll();
    assert.equal(await isPortOpen(homePort), false);
  } finally {
    await mgr.stopAll();
    if (prevNoPdf === undefined) delete process.env.BOOKS_NO_PDF_VENV;
    else process.env.BOOKS_NO_PDF_VENV = prevNoPdf;
    if (prevNoDocs === undefined) delete process.env.BOOKS_NO_DOCS_VENV;
    else process.env.BOOKS_NO_DOCS_VENV = prevNoDocs;
    fs.rmSync(tmp, { recursive: true, force: true });
  }
});
