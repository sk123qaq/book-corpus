"use strict";

const fs = require("node:fs");
const path = require("node:path");
const { Menu, Tray, nativeImage } = require("electron");

function resolveTrayIcon(resourcesDir) {
  const pngPath = path.join(resourcesDir, "icon.png");
  if (fs.existsSync(pngPath)) {
    const img = nativeImage.createFromPath(pngPath);
    if (!img.isEmpty()) {
      return img.resize({ width: 22, height: 22 });
    }
  }
  const svgPath = path.join(resourcesDir, "icon.svg");
  if (fs.existsSync(svgPath)) {
    const img = nativeImage.createFromPath(svgPath);
    if (!img.isEmpty()) {
      return img.resize({ width: 22, height: 22 });
    }
  }
  return nativeImage.createEmpty();
}

function createAppTray({ resourcesDir, onShow, onImportBooks, onOpenSettings, onQuit }) {
  const tray = new Tray(resolveTrayIcon(resourcesDir));
  tray.setToolTip("书库 · Book Corpus");

  const menu = Menu.buildFromTemplate([
    { label: "打开书库", click: () => onShow() },
    { label: "导入电子书…", click: () => onImportBooks() },
    { label: "设置与环境体检", click: () => onOpenSettings() },
    { type: "separator" },
    { label: "安全退出", click: () => onQuit() },
  ]);
  tray.setContextMenu(menu);
  tray.on("click", () => onShow());
  tray.on("double-click", () => onShow());
  return tray;
}

module.exports = {
  createAppTray,
  resolveTrayIcon,
};
