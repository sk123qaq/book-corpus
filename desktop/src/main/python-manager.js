"use strict";

const { spawn, execFile } = require("node:child_process");
const net = require("node:net");
const path = require("node:path");

const SERVICES = {
  home: { key: "home", label: "首页", script: "home/server.py", envVar: "BOOK_CORPUS_HOME_URL" },
  search: { key: "search", label: "找一段", script: "demo/server.py", envVar: "BOOK_CORPUS_SEARCH_URL" },
  reading: { key: "reading", label: "翻开书", script: "reading/server.py", envVar: "BOOK_CORPUS_READING_URL" },
  daily: { key: "daily", label: "往期日课", script: "daily/server.py", envVar: "BOOK_CORPUS_DAILY_URL" },
  ops: { key: "ops", label: "操作台", script: "ops/server.py", envVar: "BOOK_CORPUS_OPS_URL" },
};

function allocateFreePort() {
  return new Promise((resolve, reject) => {
    const server = net.createServer();
    server.unref();
    server.on("error", reject);
    server.listen(0, "127.0.0.1", () => {
      const addr = server.address();
      const port = typeof addr === "object" && addr ? addr.port : 0;
      server.close((err) => {
        if (err) reject(err);
        else resolve(port);
      });
    });
  });
}

function isPortOpen(port, host = "127.0.0.1", timeoutMs = 250) {
  return new Promise((resolve) => {
    const sock = new net.Socket();
    let settled = false;
    const finish = (ok) => {
      if (settled) return;
      settled = true;
      sock.destroy();
      resolve(ok);
    };
    sock.setTimeout(timeoutMs);
    sock.once("connect", () => finish(true));
    sock.once("timeout", () => finish(false));
    sock.once("error", () => finish(false));
    sock.connect(port, host);
  });
}

function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

function terminateChildTree(proc, graceMs = 3000) {
  if (!proc || proc.exitCode !== null || !proc.pid) {
    return Promise.resolve();
  }
  const pid = proc.pid;
  if (process.platform === "win32") {
    return new Promise((resolve) => {
      execFile("taskkill", ["/PID", String(pid), "/T", "/F"], { windowsHide: true }, () => resolve());
    });
  }

  return new Promise((resolve) => {
    let done = false;
    const onExit = () => {
      if (done) return;
      done = true;
      resolve();
    };
    proc.once("exit", onExit);

    try {
      process.kill(-pid, "SIGTERM");
    } catch {
      try {
        proc.kill("SIGTERM");
      } catch {
        onExit();
        return;
      }
    }

    const timer = setTimeout(() => {
      if (done) return;
      try {
        process.kill(-pid, "SIGKILL");
      } catch {
        try {
          proc.kill("SIGKILL");
        } catch {
          // ignore ESRCH
        }
      }
      setTimeout(onExit, 300);
    }, Math.max(200, graceMs));
    timer.unref?.();
  });
}

class PythonManager {
  constructor(runtimePaths) {
    this.runtime = runtimePaths;
    this.workspaceRoot = "";
    this.secretEnv = {};
    this.ports = {};
    this.urls = {};
    this.services = new Map();
    this.pendingStarts = new Map();
  }

  async setWorkspace(workspaceRoot, secretEnv = {}) {
    await this.stopAll();
    this.workspaceRoot = workspaceRoot ? path.resolve(workspaceRoot) : "";
    this.secretEnv = { ...secretEnv };
    this.ports = {};
    this.urls = {};
    if (!this.workspaceRoot) return {};

    for (const key of Object.keys(SERVICES)) {
      const port = await allocateFreePort();
      this.ports[key] = port;
      this.urls[key] = `http://127.0.0.1:${port}`;
    }
    return { ...this.urls };
  }

  updateSecretEnv(secretEnv = {}) {
    this.secretEnv = { ...secretEnv };
  }

  buildChildEnv(extra = {}) {
    const env = { ...process.env };
    delete env.VIRTUAL_ENV;
    env.PYTHONUNBUFFERED = "1";
    env.PYTHONUTF8 = "1";
    env.PYTHONIOENCODING = "utf-8";
    env.BOOK_CORPUS_APP_DIR = this.runtime.appDir;
    env.BOOKS_SKILLS_DIR = this.runtime.skillsDir;
    if (this.runtime.rgBin) {
      env.BOOKS_RG = this.runtime.rgBin;
    }
    const existingPp = env.PYTHONPATH || "";
    const parts = existingPp ? existingPp.split(path.delimiter).filter(Boolean) : [];
    if (!parts.includes(this.runtime.srcDir)) {
      env.PYTHONPATH = [this.runtime.srcDir, ...parts].join(path.delimiter);
    }
    if (this.workspaceRoot) {
      env.BOOKS_ROOT = this.workspaceRoot;
    }
    for (const [key, svc] of Object.entries(SERVICES)) {
      if (this.urls[key]) {
        env[svc.envVar] = this.urls[key];
      }
    }
    Object.assign(env, this.secretEnv, extra);
    return env;
  }

  keyForUrl(rawUrl) {
    try {
      const parsed = new URL(String(rawUrl || ""));
      if (!["127.0.0.1", "localhost"].includes((parsed.hostname || "").toLowerCase())) {
        return null;
      }
      const port = Number(parsed.port || (parsed.protocol === "https:" ? 443 : 80));
      for (const [key, svcPort] of Object.entries(this.ports)) {
        if (svcPort === port) return key;
      }
      return null;
    } catch {
      return null;
    }
  }

  getServiceUrl(key) {
    return this.urls[key] || "";
  }

  async ensureService(key, timeoutMs = 15000) {
    if (!SERVICES[key]) {
      throw new Error(`未知服务：${key}`);
    }
    if (!this.workspaceRoot) {
      throw new Error("尚未选择书库工作区");
    }
    const existing = this.services.get(key);
    if (existing && existing.proc.exitCode === null && (await isPortOpen(existing.port))) {
      return existing.url;
    }
    if (this.pendingStarts.has(key)) {
      return this.pendingStarts.get(key);
    }

    const startPromise = this._startService(key, timeoutMs).finally(() => {
      this.pendingStarts.delete(key);
    });
    this.pendingStarts.set(key, startPromise);
    return startPromise;
  }

  async _startService(key, timeoutMs) {
    const svc = SERVICES[key];
    const port = this.ports[key];
    const url = this.urls[key];
    const scriptPath = path.join(this.runtime.appDir, svc.script);
    const logs = [];
    const appendLog = (chunk) => {
      for (const line of String(chunk).split(/\r?\n/)) {
        if (line) logs.push(line);
      }
      if (logs.length > 200) {
        logs.splice(0, logs.length - 200);
      }
    };

    const proc = spawn(
      this.runtime.pythonBin,
      [scriptPath, "--port", String(port), "--root", this.workspaceRoot],
      {
        cwd: this.workspaceRoot,
        env: this.buildChildEnv(),
        stdio: ["ignore", "pipe", "pipe"],
        detached: process.platform !== "win32",
        windowsHide: true,
      }
    );
    proc.stdout?.on("data", appendLog);
    proc.stderr?.on("data", appendLog);

    const record = { key, port, url, proc, logs };
    this.services.set(key, record);
    proc.once("exit", () => {
      if (this.services.get(key) === record) {
        this.services.delete(key);
      }
    });

    const deadline = Date.now() + timeoutMs;
    while (Date.now() < deadline) {
      if (proc.exitCode !== null) {
        const tail = logs.slice(-10).join("\n");
        throw new Error(`服务「${svc.label}」提前退出 (code=${proc.exitCode})：${tail}`);
      }
      if (await isPortOpen(port)) {
        return url;
      }
      await sleep(100);
    }

    await terminateChildTree(proc, 1000);
    const tail = logs.slice(-10).join("\n");
    throw new Error(`服务「${svc.label}」启动超时 (${timeoutMs}ms)：${tail}`);
  }

  async stopAll(graceMs = 3000) {
    const entries = Array.from(this.services.values());
    this.services.clear();
    this.pendingStarts.clear();
    await Promise.all(entries.map((entry) => terminateChildTree(entry.proc, graceMs)));
  }

  runDesktopApi(args, stdinJson = null, timeoutMs = 120000) {
    return new Promise((resolve, reject) => {
      const proc = spawn(this.runtime.pythonBin, ["-m", "bookcorpus.desktop_api", ...args], {
        cwd: this.workspaceRoot || this.runtime.runtimeRoot,
        env: this.buildChildEnv(),
        stdio: ["pipe", "pipe", "pipe"],
        windowsHide: true,
      });

      let stdout = "";
      let stderr = "";
      const timer = setTimeout(() => {
        terminateChildTree(proc, 500);
        reject(new Error(`desktop_api 超时 (${timeoutMs}ms)`));
      }, timeoutMs);
      timer.unref?.();

      proc.stdout?.on("data", (d) => {
        stdout += d.toString("utf8");
      });
      proc.stderr?.on("data", (d) => {
        stderr += d.toString("utf8");
      });
      proc.once("error", (err) => {
        clearTimeout(timer);
        reject(err);
      });
      proc.once("close", (code) => {
        clearTimeout(timer);
        const lines = stdout.trim().split(/\r?\n/).filter(Boolean);
        const lastLine = lines.at(-1) || "";
        if (lastLine) {
          try {
            const parsed = JSON.parse(lastLine);
            if (code !== 0 && parsed && parsed.ok === false) {
              reject(new Error(parsed.error || stderr || `desktop_api failed (${code})`));
              return;
            }
            resolve(parsed);
            return;
          } catch {
            // fall through to error handling
          }
        }
        reject(new Error(stderr.trim() || stdout.trim() || `desktop_api exit code ${code}`));
      });

      if (stdinJson !== null) {
        proc.stdin.write(JSON.stringify(stdinJson));
      }
      proc.stdin.end();
    });
  }
}

module.exports = {
  SERVICES,
  PythonManager,
  allocateFreePort,
  isPortOpen,
  terminateChildTree,
};
