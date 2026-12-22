"use strict";

const fs = require("node:fs");
const path = require("node:path");
const { BrowserWindow, Menu, WebContentsView, app, dialog, ipcMain, nativeTheme, safeStorage, shell } = require("electron");
const {
  loadDesktopConfig,
  recordWorkspace,
  resolveRuntimePaths,
  saveDesktopConfig,
} = require("./config");
const { PythonManager, SERVICES } = require("./python-manager");
const { buildSecretEnv, loadSecrets, maskStatus, saveSecrets } = require("./secrets");
const { createAppTray } = require("./tray");

const RAIL_WIDTH = 56;
const SHORTCUT_TABS = ["home", "search", "reading", "daily", "ops"];
const ACCEPT_FILTERS = [
  { name: "电子书与文档", extensions: ["epub", "pdf", "mobi", "azw3", "azw", "txt", "md", "docx", "xlsx", "xls", "pptx"] },
  { name: "所有文件", extensions: ["*"] },
];

const REPO_ROOT = path.resolve(__dirname, "..", "..", "..");
const RESOURCES_DIR = path.resolve(__dirname, "..", "..", "resources");

let mainWindow = null;
let contentView = null;
let appTray = null;
let manager = null;
let desktopConfig = null;
let currentTab = "home";
let overlayActive = false;
let isQuitting = false;
let cleanupDone = false;

function userDataDir() {
  return app.getPath("userData");
}

function getRuntime() {
  return resolveRuntimePaths({
    isPackaged: app.isPackaged,
    resourcesPath: process.resourcesPath,
    repoRoot: REPO_ROOT,
  });
}

function layoutContentView() {
  if (!mainWindow || !contentView) return;
  const [width, height] = mainWindow.getContentSize();
  if (overlayActive || !desktopConfig?.currentWorkspace) {
    contentView.setBounds({ x: RAIL_WIDTH, y: 0, width: 0, height: 0 });
    return;
  }
  contentView.setBounds({
    x: RAIL_WIDTH,
    y: 0,
    width: Math.max(0, width - RAIL_WIDTH),
    height: Math.max(0, height),
  });
}

function sendLoadingState(loading, key = "") {
  if (!mainWindow || mainWindow.isDestroyed()) return;
  const label = key && SERVICES[key] ? SERVICES[key].label : "";
  mainWindow.webContents.send("desktop:loading", { loading: Boolean(loading), key, label });
}

function sendShellState() {
  if (!mainWindow || mainWindow.isDestroyed()) return;
  const secrets = loadSecrets(userDataDir(), safeStorage);
  mainWindow.webContents.send("desktop:state-changed", {
    currentWorkspace: desktopConfig.currentWorkspace,
    recentWorkspaces: desktopConfig.recentWorkspaces,
    minimizeToTray: desktopConfig.minimizeToTray,
    currentTab,
    overlayActive,
    secrets: maskStatus(secrets),
    services: Object.fromEntries(
      Object.entries(SERVICES).map(([k, v]) => [k, { key: k, label: v.label, url: manager.getServiceUrl(k) }])
    ),
  });
}

async function navigateToTab(key, relPath = "/") {
  if (!SERVICES[key]) throw new Error(`未知页签：${key}`);
  if (!desktopConfig.currentWorkspace) {
    overlayActive = true;
    layoutContentView();
    sendShellState();
    return { ok: false, error: "尚未选择工作区" };
  }
  const coldStart = !manager.services.has(key);
  if (coldStart) {
    sendLoadingState(true, key);
  }
  try {
    const baseUrl = await manager.ensureService(key);
    currentTab = key;
    overlayActive = false;
    layoutContentView();
    const cleanRel = relPath.startsWith("/") ? relPath : `/${relPath}`;
    await contentView.webContents.loadURL(`${baseUrl}${cleanRel}`);
    sendShellState();
    return { ok: true, url: `${baseUrl}${cleanRel}` };
  } finally {
    sendLoadingState(false, key);
  }
}

async function activateWorkspace(workspaceRoot) {
  const resolved = path.resolve(workspaceRoot);
  if (!fs.existsSync(path.join(resolved, "books.toml"))) {
    throw new Error(`所选目录不是有效书库工作区（缺少 books.toml）：${resolved}`);
  }
  let modelApi = "openai-completions";
  try {
    const ms = await manager.runDesktopApi(["model-get", "--root", resolved]);
    if (ms && ms.api) modelApi = ms.api;
  } catch {
    // fallback to default api mapping
  }

  const secrets = loadSecrets(userDataDir(), safeStorage);
  const secretEnv = buildSecretEnv(secrets, modelApi);
  await manager.setWorkspace(resolved, secretEnv);

  desktopConfig = saveDesktopConfig(userDataDir(), recordWorkspace(desktopConfig, resolved));
  overlayActive = false;
  await navigateToTab("home", "/");
  return { ok: true, root: resolved };
}

async function importFilesFlow(files) {
  if (!desktopConfig.currentWorkspace) {
    return { ok: false, error: "请先完成工作区初始化再导入电子书" };
  }
  const res = await manager.runDesktopApi(["drop-inbox", "--root", desktopConfig.currentWorkspace, ...files]);
  return res;
}

function attachShortcuts(wc) {
  wc.on("before-input-event", (event, input) => {
    if (input.type !== "keyDown") return;
    const mod = process.platform === "darwin" ? input.meta : input.ctrl;
    if (mod && !input.alt && !input.shift) {
      const idx = Number(input.key) - 1;
      if (idx >= 0 && idx < SHORTCUT_TABS.length && desktopConfig?.currentWorkspace) {
        event.preventDefault();
        navigateToTab(SHORTCUT_TABS[idx], "/").catch(() => {});
        return;
      }
      if (input.key === ",") {
        event.preventDefault();
        mainWindow?.webContents.send("desktop:open-settings");
        return;
      }
      if (input.key.toLowerCase() === "o") {
        event.preventDefault();
        mainWindow?.webContents.send("desktop:trigger-import");
        return;
      }
    }
    if (input.key === "Escape" && overlayActive && desktopConfig?.currentWorkspace) {
      event.preventDefault();
      mainWindow?.webContents.send("desktop:close-overlay");
    }
  });
}

function attachViewHandlers(view) {
  const wc = view.webContents;
  attachShortcuts(wc);

  wc.on("will-navigate", async (event, targetUrl) => {
    const key = manager.keyForUrl(targetUrl);
    if (key) {
      try {
        const parsed = new URL(targetUrl);
        const targetServiceUrl = manager.getServiceUrl(key);
        if (targetServiceUrl) {
          event.preventDefault();
          await manager.ensureService(key);
          currentTab = key;
          sendShellState();
          await wc.loadURL(`${targetServiceUrl}${parsed.pathname}${parsed.search}${parsed.hash}`);
        }
      } catch (err) {
        dialog.showErrorBox("服务启动失败", String(err.message || err));
      }
      return;
    }
    if (/^https?:\/\//i.test(targetUrl)) {
      event.preventDefault();
      shell.openExternal(targetUrl);
    }
  });

  wc.on("did-navigate", (_event, url) => {
    const key = manager.keyForUrl(url);
    if (key && key !== currentTab) {
      currentTab = key;
      sendShellState();
    }
  });

  wc.setWindowOpenHandler(({ url }) => {
    const key = manager.keyForUrl(url);
    if (key) {
      const parsed = new URL(url);
      navigateToTab(key, `${parsed.pathname}${parsed.search}${parsed.hash}`).catch(() => {});
      return { action: "deny" };
    }
    if (/^https?:\/\//i.test(url)) {
      shell.openExternal(url);
    }
    return { action: "deny" };
  });
}

function registerIpcHandlers() {
  ipcMain.handle("desktop:get-state", async () => {
    const secrets = loadSecrets(userDataDir(), safeStorage);
    const hasWorkspace =
      Boolean(desktopConfig.currentWorkspace) && fs.existsSync(path.join(desktopConfig.currentWorkspace, "books.toml"));
    return {
      currentWorkspace: hasWorkspace ? desktopConfig.currentWorkspace : "",
      recentWorkspaces: desktopConfig.recentWorkspaces,
      minimizeToTray: desktopConfig.minimizeToTray,
      currentTab,
      overlayActive,
      secrets: maskStatus(secrets),
      defaultNewWorkspace: path.join(app.getPath("documents"), "我的书库"),
      platform: process.platform,
    };
  });

  ipcMain.handle("desktop:pick-directory", async (_ev, opts = {}) => {
    const res = await dialog.showOpenDialog(mainWindow, {
      title: opts.title || "选择书库工作区目录",
      defaultPath: opts.defaultPath || app.getPath("documents"),
      properties: ["openDirectory", "createDirectory"],
    });
    if (res.canceled || !res.filePaths.length) return { canceled: true };
    const dir = res.filePaths[0];
    return {
      canceled: false,
      path: dir,
      isWorkspace: fs.existsSync(path.join(dir, "books.toml")),
    };
  });

  ipcMain.handle("desktop:pick-books", async () => {
    const res = await dialog.showOpenDialog(mainWindow, {
      title: "选择要导入的电子书或文档",
      properties: ["openFile", "multiSelections"],
      filters: ACCEPT_FILTERS,
    });
    if (res.canceled || !res.filePaths.length) return { canceled: true, files: [] };
    return { canceled: false, files: res.filePaths };
  });

  ipcMain.handle("desktop:open-workspace", async (_ev, workspaceRoot) => {
    return activateWorkspace(workspaceRoot);
  });

  ipcMain.handle("desktop:init-workspace", async (_ev, opts = {}) => {
    const target = path.resolve(String(opts.root || path.join(app.getPath("documents"), "我的书库")));
    const args = ["init", "--root", target];
    if (opts.withSample === false) args.push("--no-sample");
    if (opts.force) args.push("--force");
    const initRes = await manager.runDesktopApi(args, null, 180000);
    await activateWorkspace(target);
    return initRes;
  });

  ipcMain.handle("desktop:navigate-tab", async (_ev, key, relPath = "/") => {
    return navigateToTab(key, relPath);
  });

  ipcMain.handle("desktop:set-overlay", async (_ev, active) => {
    overlayActive = Boolean(active);
    layoutContentView();
    sendShellState();
    return { ok: true, overlayActive };
  });

  ipcMain.handle("desktop:get-model-settings", async (_ev, root) => {
    const target = root || desktopConfig.currentWorkspace;
    if (!target) return { ok: false, error: "未选择工作区" };
    const res = await manager.runDesktopApi(["model-get", "--root", target]);
    const secrets = loadSecrets(userDataDir(), safeStorage);
    return { ...res, secrets: maskStatus(secrets) };
  });

  ipcMain.handle("desktop:save-model-settings", async (_ev, payload = {}) => {
    const target = payload.root || desktopConfig.currentWorkspace;
    if (!target) throw new Error("未选择工作区");
    const modelFields = {};
    for (const field of ["api", "provider", "model", "base_url", "thinking", "api_key_env", "session_id"]) {
      if (Object.prototype.hasOwnProperty.call(payload, field)) {
        modelFields[field] = payload[field];
      }
    }
    const saved = await manager.runDesktopApi(["model-save", "--root", target], modelFields);

    const secretPatch = {};
    if (Object.prototype.hasOwnProperty.call(payload, "secretModelApiKey")) {
      secretPatch.modelApiKey = payload.secretModelApiKey;
    }
    if (Object.prototype.hasOwnProperty.call(payload, "secretMineruApiKey")) {
      secretPatch.mineruApiKey = payload.secretMineruApiKey;
    }
    if (Object.prototype.hasOwnProperty.call(payload, "secretPaddleApiKey")) {
      secretPatch.paddleApiKey = payload.secretPaddleApiKey;
    }
    const secrets = saveSecrets(userDataDir(), secretPatch, safeStorage);
    const secretEnv = buildSecretEnv(secrets, saved.api);
    manager.updateSecretEnv(secretEnv);

    if (payload.restartServices !== false) {
      await manager.setWorkspace(target, secretEnv);
    }
    sendShellState();
    return { ...saved, secrets: maskStatus(secrets) };
  });

  ipcMain.handle("desktop:probe-model", async (_ev, payload = {}) => {
    const secrets = loadSecrets(userDataDir(), safeStorage);
    const apiKey = payload.api_key !== undefined && payload.api_key !== "" ? payload.api_key : secrets.modelApiKey;
    return manager.runDesktopApi(["model-probe"], {
      api: payload.api || "openai-completions",
      base_url: payload.base_url || "",
      model: payload.model || "",
      provider: payload.provider || "",
      api_key: apiKey || "",
      session_id: payload.session_id || "",
    });
  });

  ipcMain.handle("desktop:doctor", async (_ev, root) => {
    const target = root || desktopConfig.currentWorkspace || "";
    const args = ["doctor"];
    if (target) args.push("--root", target);
    return manager.runDesktopApi(args);
  });

  ipcMain.handle("desktop:drop-files", async (_ev, files = []) => {
    return importFilesFlow(files);
  });

  ipcMain.handle("desktop:set-tray-pref", async (_ev, minimizeToTray) => {
    desktopConfig = saveDesktopConfig(userDataDir(), { ...desktopConfig, minimizeToTray: Boolean(minimizeToTray) });
    sendShellState();
    return { ok: true, minimizeToTray: desktopConfig.minimizeToTray };
  });

  ipcMain.handle("desktop:open-external", async (_ev, url) => {
    if (/^https?:\/\//i.test(String(url || ""))) {
      await shell.openExternal(url);
    }
    return { ok: true };
  });
}

async function createWindow() {
  desktopConfig = loadDesktopConfig(userDataDir());
  manager = new PythonManager(getRuntime());

  const windowIconPath = path.join(RESOURCES_DIR, "icon.png");
  const bounds = desktopConfig.windowBounds || { width: 1280, height: 840 };
  mainWindow = new BrowserWindow({
    width: bounds.width,
    height: bounds.height,
    minWidth: 960,
    minHeight: 640,
    title: "Book Corpus",
    ...(fs.existsSync(windowIconPath) ? { icon: windowIconPath } : {}),
    autoHideMenuBar: true,
    backgroundColor: nativeTheme.shouldUseDarkColors ? "#131715" : "#F3F4F1",
    webPreferences: {
      preload: path.join(__dirname, "..", "preload", "index.js"),
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: false,
    },
  });
  attachShortcuts(mainWindow.webContents);

  contentView = new WebContentsView({
    webPreferences: {
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: true,
    },
  });
  mainWindow.contentView.addChildView(contentView);
  attachViewHandlers(contentView);

  mainWindow.on("resize", () => {
    layoutContentView();
    if (!mainWindow.isMaximized()) {
      const [width, height] = mainWindow.getContentSize();
      desktopConfig = saveDesktopConfig(userDataDir(), { ...desktopConfig, windowBounds: { width, height } });
    }
  });

  mainWindow.on("close", (event) => {
    if (!isQuitting && desktopConfig.minimizeToTray) {
      event.preventDefault();
      mainWindow.hide();
    }
  });

  const shellHtml = path.join(__dirname, "..", "renderer", "shell.html");
  await mainWindow.loadFile(shellHtml);

  const hasSavedWorkspace =
    Boolean(desktopConfig.currentWorkspace) && fs.existsSync(path.join(desktopConfig.currentWorkspace, "books.toml"));
  if (hasSavedWorkspace) {
    try {
      await activateWorkspace(desktopConfig.currentWorkspace);
    } catch {
      desktopConfig.currentWorkspace = "";
      overlayActive = true;
      layoutContentView();
      sendShellState();
    }
  } else {
    overlayActive = true;
    layoutContentView();
    sendShellState();
  }

  try {
    appTray = createAppTray({
      resourcesDir: RESOURCES_DIR,
      onShow: () => {
        if (!mainWindow) return;
        if (mainWindow.isMinimized()) mainWindow.restore();
        mainWindow.show();
        mainWindow.focus();
      },
      onImportBooks: async () => {
        if (!mainWindow) return;
        mainWindow.show();
        mainWindow.focus();
        mainWindow.webContents.send("desktop:trigger-import");
      },
      onOpenSettings: () => {
        if (!mainWindow) return;
        mainWindow.show();
        mainWindow.focus();
        mainWindow.webContents.send("desktop:open-settings");
      },
      onQuit: () => {
        isQuitting = true;
        app.quit();
      },
    });
  } catch {
    // Headless or tray-less desktop environments should still run cleanly.
    appTray = null;
  }
}

const gotLock = app.requestSingleInstanceLock();
if (!gotLock) {
  app.quit();
} else {
  app.on("second-instance", () => {
    if (mainWindow) {
      if (mainWindow.isMinimized()) mainWindow.restore();
      mainWindow.show();
      mainWindow.focus();
    }
  });

  app.whenReady().then(() => {
    Menu.setApplicationMenu(null);
    registerIpcHandlers();
    return createWindow();
  });

  app.on("before-quit", async (event) => {
    if (cleanupDone) return;
    isQuitting = true;
    event.preventDefault();
    try {
      if (manager) {
        await manager.stopAll();
      }
      if (appTray) {
        appTray.destroy();
        appTray = null;
      }
    } finally {
      cleanupDone = true;
      app.quit();
    }
  });

  app.on("window-all-closed", () => {
    if (process.platform !== "darwin" && !desktopConfig?.minimizeToTray) {
      isQuitting = true;
      app.quit();
    }
  });
}
