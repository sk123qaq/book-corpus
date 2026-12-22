"use strict";

const { contextBridge, ipcRenderer, webUtils } = require("electron");

function resolveDroppedPaths(fileList) {
  const paths = [];
  for (const file of Array.from(fileList || [])) {
    try {
      const p = typeof webUtils?.getPathForFile === "function" ? webUtils.getPathForFile(file) : file.path;
      if (p) paths.push(p);
    } catch {
      if (file && file.path) paths.push(file.path);
    }
  }
  return paths;
}

contextBridge.exposeInMainWorld("bookDesktop", {
  getState: () => ipcRenderer.invoke("desktop:get-state"),
  pickDirectory: (opts) => ipcRenderer.invoke("desktop:pick-directory", opts),
  pickBooks: () => ipcRenderer.invoke("desktop:pick-books"),
  openWorkspace: (root) => ipcRenderer.invoke("desktop:open-workspace", root),
  initWorkspace: (opts) => ipcRenderer.invoke("desktop:init-workspace", opts),
  navigateTab: (key, relPath = "/") => ipcRenderer.invoke("desktop:navigate-tab", key, relPath),
  setOverlay: (active) => ipcRenderer.invoke("desktop:set-overlay", active),
  getModelSettings: (root) => ipcRenderer.invoke("desktop:get-model-settings", root),
  saveModelSettings: (payload) => ipcRenderer.invoke("desktop:save-model-settings", payload),
  probeModel: (payload) => ipcRenderer.invoke("desktop:probe-model", payload),
  doctor: (root) => ipcRenderer.invoke("desktop:doctor", root),
  dropFiles: (files) => ipcRenderer.invoke("desktop:drop-files", files),
  resolveDroppedPaths,
  setTrayPref: (minimizeToTray) => ipcRenderer.invoke("desktop:set-tray-pref", minimizeToTray),
  openExternal: (url) => ipcRenderer.invoke("desktop:open-external", url),
  onStateChanged: (cb) => {
    const fn = (_ev, state) => cb(state);
    ipcRenderer.on("desktop:state-changed", fn);
    return () => ipcRenderer.removeListener("desktop:state-changed", fn);
  },
  onTriggerImport: (cb) => {
    const fn = () => cb();
    ipcRenderer.on("desktop:trigger-import", fn);
    return () => ipcRenderer.removeListener("desktop:trigger-import", fn);
  },
  onOpenSettings: (cb) => {
    const fn = () => cb();
    ipcRenderer.on("desktop:open-settings", fn);
    return () => ipcRenderer.removeListener("desktop:open-settings", fn);
  },
  onCloseOverlay: (cb) => {
    const fn = () => cb();
    ipcRenderer.on("desktop:close-overlay", fn);
    return () => ipcRenderer.removeListener("desktop:close-overlay", fn);
  },
  onLoadingChanged: (cb) => {
    const fn = (_ev, payload) => cb(payload);
    ipcRenderer.on("desktop:loading", fn);
    return () => ipcRenderer.removeListener("desktop:loading", fn);
  },
});
