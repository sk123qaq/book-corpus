"use strict";

const api = window.bookDesktop;

const DEFAULT_PRESETS = {
  anthropic: {
    label: "Claude",
    api: "anthropic-messages",
    provider: "anthropic",
    base_url: "https://api.anthropic.com",
    default_model: "claude-sonnet-4-20250514",
  },
  openai: {
    label: "OpenAI",
    api: "openai-completions",
    provider: "openai",
    base_url: "https://api.openai.com/v1",
    default_model: "gpt-4o-mini",
  },
  deepseek: {
    label: "DeepSeek",
    api: "openai-completions",
    provider: "deepseek",
    base_url: "https://api.deepseek.com/v1",
    default_model: "deepseek-chat",
  },
  ollama: {
    label: "Ollama",
    api: "openai-completions",
    provider: "ollama",
    base_url: "http://localhost:11434/v1",
    default_model: "qwen2.5:7b",
  },
  "custom-openai": {
    label: "自定义",
    api: "openai-completions",
    provider: "custom",
    base_url: "",
    default_model: "",
  },
};

const state = {
  currentWorkspace: "",
  recentWorkspaces: [],
  currentTab: "home",
  activeSettingsPane: "workspace",
  presets: { ...DEFAULT_PRESETS },
  wizMode: "new",
  wizPreset: "anthropic",
  setPreset: "",
  clearModelKeyFlag: false,
};

const $ = (id) => document.getElementById(id);

let toastTimer = null;
function showToast(message, { showOps = false } = {}) {
  const toast = $("toast");
  $("toast-text").textContent = message;
  $("toast-ops-btn").hidden = !showOps;
  toast.hidden = false;
  if (toastTimer) clearTimeout(toastTimer);
  toastTimer = setTimeout(() => {
    toast.hidden = true;
  }, 5500);
}

function showMsg(elId, text, kind = "ok") {
  const el = $(elId);
  el.textContent = text;
  el.className = `diag-box ${kind === "err" ? "is-err" : "is-ok"}`;
  el.hidden = false;
}

function hideMsg(elId) {
  $(elId).hidden = true;
}

function renderTopbar(shellState) {
  state.currentWorkspace = shellState.currentWorkspace || "";
  state.recentWorkspaces = shellState.recentWorkspaces || [];
  state.currentTab = shellState.currentTab || "home";

  const wsBtn = $("btn-workspace");
  if (state.currentWorkspace) {
    const parts = state.currentWorkspace.split(/[\\/]/).filter(Boolean);
    const shortName = parts.at(-1) || state.currentWorkspace;
    wsBtn.title = `当前书库：${state.currentWorkspace}（点击切换）`;
    $("set-nav-ws").textContent = shortName;
  } else {
    wsBtn.title = "未选择书库";
    $("set-nav-ws").textContent = "未选择书库";
  }

  for (const btn of document.querySelectorAll("#nav-tabs .rail-btn")) {
    const active = btn.dataset.tab === state.currentTab && !shellState.overlayActive;
    btn.classList.toggle("is-active", active);
    btn.disabled = !state.currentWorkspace;
  }

  $("btn-settings").classList.toggle("is-active", Boolean(shellState.overlayActive) && !$("settings-overlay").hidden);
  $("btn-close-settings").hidden = !state.currentWorkspace;
  $("set-tray-pref").checked = shellState.minimizeToTray !== false;

  const badge = $("set-key-badge");
  if (shellState.secrets?.hasModelApiKey) {
    badge.innerHTML = '<span class="dot dot-ok"></span><span>已加密保存密钥</span>';
  } else {
    badge.innerHTML = '<span class="dot dot-warn"></span><span>未存密钥</span>';
  }
}

function matchPresetKey(apiVal, baseUrlVal, providerVal) {
  const prov = String(providerVal || "").toLowerCase();
  const base = String(baseUrlVal || "").replace(/\/+$/, "");
  for (const [key, item] of Object.entries(state.presets)) {
    if (key.startsWith("custom")) continue;
    if (prov && item.provider === prov && (!base || base === String(item.base_url || "").replace(/\/+$/, ""))) {
      return key;
    }
  }
  if (apiVal === "anthropic-messages" && !base) return "anthropic";
  return "custom-openai";
}

function selectProviderPill(gridId, presetKey) {
  for (const pill of document.querySelectorAll(`#${gridId} .provider-pill`)) {
    pill.classList.toggle("is-selected", pill.dataset.preset === presetKey);
  }
}

function applyPresetToFields(prefix, presetKey) {
  const preset = state.presets[presetKey] || DEFAULT_PRESETS[presetKey];
  if (!preset) return;
  selectProviderPill(`${prefix}-provider-grid`, presetKey);
  $(`${prefix}-api`).value = preset.api || "openai-completions";
  if ($(`${prefix}-provider`)) $(`${prefix}-provider`).value = preset.provider || "";
  $(`${prefix}-base-url`).value = preset.base_url || "";
  if (preset.default_model) {
    $(`${prefix}-model`).value = preset.default_model;
  }
  if (prefix === "wiz") {
    state.wizPreset = presetKey;
    $("wiz-adv-details").open = presetKey.startsWith("custom");
  } else {
    state.setPreset = presetKey;
    $("set-adv-details").open = presetKey.startsWith("custom");
  }
}

function setWizardStep(step) {
  for (const idx of [1, 2, 3]) {
    $(`wiz-step-${idx}`).hidden = idx !== step;
    $(`wiz-actions-${idx}`).hidden = idx !== step;
    const chip = $(`wiz-chip-${idx}`);
    const dot = $(`wiz-dot-${idx}`);
    chip.classList.toggle("is-current", idx === step);
    chip.classList.toggle("is-done", idx < step);
    if (idx < step) {
      dot.innerHTML =
        '<svg width="12" height="12" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round"><polyline points="20 6 9 17 4 12"/></svg>';
    } else {
      dot.textContent = String(idx);
    }
  }
}

function setWizardMode(mode) {
  state.wizMode = mode;
  $("wiz-mode-new").classList.toggle("is-selected", mode === "new");
  $("wiz-mode-open").classList.toggle("is-selected", mode === "open");
  $("wiz-new-panel").hidden = mode !== "new";
  $("wiz-open-panel").hidden = mode !== "open";
  $("wiz-create-btn").textContent = mode === "new" ? "创建书库并继续" : "选择书库目录…";
  hideMsg("wiz-step1-msg");
}

async function openWizard(defaultPath) {
  $("settings-overlay").hidden = true;
  $("wizard-overlay").hidden = false;
  await api.setOverlay(true);
  if (defaultPath) $("wiz-root-input").value = defaultPath;
  setWizardMode("new");
  applyPresetToFields("wiz", "anthropic");
  hideMsg("wiz-step1-msg");
  hideMsg("wiz-step2-msg");
  hideMsg("wiz-step3-msg");
  setWizardStep(1);
}

function switchSettingsPane(paneName) {
  state.activeSettingsPane = paneName;
  for (const btn of document.querySelectorAll("#settings-nav-list .snav-btn")) {
    btn.classList.toggle("is-active", btn.dataset.pane === paneName);
  }
  for (const pane of ["workspace", "ai", "doctor"]) {
    $(`pane-${pane}`).hidden = pane !== paneName;
  }
}

async function loadSettingsData() {
  $("set-current-ws").textContent = state.currentWorkspace || "未选择";

  const recentEl = $("set-recent-list");
  recentEl.innerHTML = "";
  for (const dir of state.recentWorkspaces) {
    const row = document.createElement("div");
    row.className = "recent-item";
    const left = document.createElement("div");
    left.className = "row-inline";
    left.style.minWidth = "0";
    left.innerHTML =
      '<svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.5" style="flex-shrink:0;color:var(--ink-muted);"><path d="M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2Z"/></svg>';
    const span = document.createElement("span");
    span.className = "mono";
    span.style.overflow = "hidden";
    span.style.textOverflow = "ellipsis";
    span.textContent = dir;
    left.appendChild(span);

    const btn = document.createElement("button");
    btn.className = "btn btn-sm";
    btn.textContent = dir === state.currentWorkspace ? "使用中" : "切换";
    btn.disabled = dir === state.currentWorkspace;
    btn.addEventListener("click", async () => {
      try {
        await api.openWorkspace(dir);
        await closeOverlays();
        showToast(`已切换书库：${dir}`);
      } catch (err) {
        showToast(`切换失败：${err.message || err}`);
      }
    });
    row.append(left, btn);
    recentEl.appendChild(row);
  }

  if (state.currentWorkspace) {
    const ms = await api.getModelSettings(state.currentWorkspace);
    if (ms && ms.ok) {
      state.presets = { ...DEFAULT_PRESETS, ...(ms.presets || {}) };
      const v = ms.values || {};
      const apiVal = ms.api || v.api || "openai-completions";
      $("set-api").value = apiVal;
      $("set-provider").value = v.provider || "";
      $("set-base-url").value = v.base_url || "";
      $("set-model").value = v.model || "";
      $("set-thinking").value = v.thinking || "high";
      $("set-session").value = v.session_id || "";
      $("set-key").value = "";
      state.clearModelKeyFlag = false;
      const matched = matchPresetKey(apiVal, v.base_url, v.provider);
      selectProviderPill("set-provider-grid", matched);
      $("set-adv-details").open = matched.startsWith("custom");
    }
  }

  await refreshDoctor();
}

async function refreshDoctor() {
  const fmtEl = $("set-format-grid");
  const listEl = $("set-doctor-list");
  listEl.innerHTML = '<div style="color: var(--ink-muted); font-size: 12.5px;">正在体检…</div>';
  try {
    const doc = await api.doctor(state.currentWorkspace || "");
    const formats = doc.ebook_formats_builtin || {};
    const fmtItems = [
      { key: "epub", name: "EPUB", sub: formats.epub ? "内置直拆" : "需检查" },
      { key: "pdf", name: "PDF 文本层", sub: formats.pdf ? "PyMuPDF 就绪" : "缺少依赖" },
      { key: "office", name: "Office 文档", sub: formats.office ? "DOCX / XLSX / PPT" : "缺少依赖" },
      { key: "mobi", name: "MOBI / AZW3", sub: formats.mobi ? "内置解包就绪" : "需装 Calibre" },
    ];
    fmtEl.innerHTML = "";
    for (const item of fmtItems) {
      const ok = Boolean(formats[item.key]);
      const card = document.createElement("div");
      card.className = "format-card";
      card.innerHTML = `
        <div class="format-name">
          <span>${item.name}</span>
          <span class="dot ${ok ? "dot-ok" : "dot-warn"}"></span>
        </div>
        <div class="format-sub">${item.sub}</div>
      `;
      fmtEl.appendChild(card);
    }

    listEl.innerHTML = "";
    const appendItem = (level, title, detail, stateText) => {
      const row = document.createElement("div");
      row.className = "doctor-item";
      const dotCls = level === "ok" ? "dot-ok" : level === "fail" ? "dot-fail" : "dot-warn";
      row.innerHTML = `
        <div class="doctor-left">
          <span class="dot ${dotCls}"></span>
          <div style="min-width: 0;">
            <div class="doctor-label">${title}</div>
            <div class="doctor-detail" title="${detail}">${detail}</div>
          </div>
        </div>
        <span class="num" style="font-size: 12px; color: var(--ink-muted); flex-shrink: 0;">${stateText}</span>
      `;
      listEl.appendChild(row);
    };

    for (const item of doc.workspace || []) {
      const st = item.level === "ok" ? "正常" : item.level === "fail" ? "异常" : "提示";
      appendItem(item.level, `工作区 · ${item.label}`, item.detail, st);
    }
    for (const tool of doc.tools || []) {
      const lv = tool.ok ? "ok" : tool.required ? "fail" : "warn";
      appendItem(lv, `工具 · ${tool.label}`, tool.detail, tool.ok ? "就绪" : tool.required ? "缺失" : "可选");
    }
    for (const pf of doc.preflight || []) {
      appendItem(pf.state === "ok" ? "ok" : "warn", `配置 · ${pf.label}`, pf.detail, pf.state === "ok" ? "已配" : "未配");
    }
  } catch (err) {
    listEl.innerHTML = `<div class="diag-box is-err">体检失败：${err.message || err}</div>`;
  }
}

async function openSettings(pane = "workspace") {
  $("wizard-overlay").hidden = true;
  $("settings-overlay").hidden = false;
  switchSettingsPane(pane);
  await api.setOverlay(true);
  await loadSettingsData();
}

async function closeOverlays() {
  $("wizard-overlay").hidden = true;
  $("settings-overlay").hidden = true;
  await api.setOverlay(false);
}

async function handleImportedFiles(paths, msgTargetId = null) {
  if (!paths || !paths.length) return;
  try {
    const res = await api.dropFiles(paths);
    const okCount = (res.accepted || []).length;
    const badCount = (res.rejected || []).length;
    const summary =
      badCount > 0
        ? `已放入收件箱 ${okCount} 本，跳过 ${badCount} 个不支持的文件（${res.rejected[0].reason}）`
        : `已放入收件箱 ${okCount} 本书，可在操作台一键入库`;
    if (msgTargetId) {
      showMsg(msgTargetId, summary, okCount > 0 ? "ok" : "err");
    } else {
      showToast(summary, { showOps: okCount > 0 });
    }
  } catch (err) {
    if (msgTargetId) showMsg(msgTargetId, String(err.message || err), "err");
    else showToast(`导入失败：${err.message || err}`);
  }
}

async function openExistingWorkspaceFlow(msgTargetId = null) {
  const picked = await api.pickDirectory({ title: "选择已有书库目录（含 books.toml）" });
  if (picked.canceled) return;
  try {
    await api.openWorkspace(picked.path);
    await closeOverlays();
    showToast(`已打开书库：${picked.path}`);
  } catch (err) {
    const msg = String(err.message || err);
    if (msgTargetId) showMsg(msgTargetId, msg, "err");
    else showToast(`打开失败：${msg}`);
  }
}

function wireEvents() {
  for (const btn of document.querySelectorAll("#nav-tabs .rail-btn")) {
    btn.addEventListener("click", async () => {
      await closeOverlays();
      await api.navigateTab(btn.dataset.tab, "/");
    });
  }

  $("btn-workspace").addEventListener("click", () => {
    if (state.currentWorkspace) openSettings("workspace");
    else openWizard($("wiz-root-input").value);
  });
  $("btn-settings").addEventListener("click", () => openSettings(state.activeSettingsPane || "workspace"));
  $("btn-close-settings").addEventListener("click", async () => {
    await closeOverlays();
    if (state.currentWorkspace) {
      await api.navigateTab(state.currentTab || "home", "/");
    }
  });

  for (const btn of document.querySelectorAll("#settings-nav-list .snav-btn")) {
    btn.addEventListener("click", () => switchSettingsPane(btn.dataset.pane));
  }

  $("btn-import").addEventListener("click", async () => {
    const picked = await api.pickBooks();
    if (!picked.canceled) await handleImportedFiles(picked.files);
  });

  $("toast-ops-btn").addEventListener("click", async () => {
    $("toast").hidden = true;
    await closeOverlays();
    await api.navigateTab("ops", "/");
  });

  // 向导 Step 1
  $("wiz-mode-new").addEventListener("click", () => setWizardMode("new"));
  $("wiz-mode-open").addEventListener("click", () => setWizardMode("open"));
  $("wiz-browse-new").addEventListener("click", async () => {
    const picked = await api.pickDirectory({ title: "选择新建书库的文件夹" });
    if (!picked.canceled) $("wiz-root-input").value = picked.path;
  });
  $("wiz-open-trigger").addEventListener("click", () => openExistingWorkspaceFlow("wiz-step1-msg"));

  $("wiz-create-btn").addEventListener("click", async () => {
    if (state.wizMode === "open") {
      await openExistingWorkspaceFlow("wiz-step1-msg");
      return;
    }
    const root = $("wiz-root-input").value.trim();
    if (!root) {
      showMsg("wiz-step1-msg", "请先填写或选择书库路径", "err");
      return;
    }
    const btn = $("wiz-create-btn");
    btn.disabled = true;
    btn.textContent = "正在创建书库…";
    try {
      await api.initWorkspace({ root, withSample: $("wiz-sample-check").checked });
      await api.setOverlay(true);
      const ms = await api.getModelSettings(root);
      state.presets = { ...DEFAULT_PRESETS, ...(ms.presets || {}) };
      setWizardStep(2);
    } catch (err) {
      showMsg("wiz-step1-msg", String(err.message || err), "err");
    } finally {
      btn.disabled = false;
      btn.textContent = "创建书库并继续";
    }
  });

  // 向导 Step 2
  for (const pill of document.querySelectorAll("#wiz-provider-grid .provider-pill")) {
    pill.addEventListener("click", () => applyPresetToFields("wiz", pill.dataset.preset));
  }
  $("wiz-skip-ai").addEventListener("click", () => setWizardStep(3));
  $("wiz-test-ai").addEventListener("click", async () => {
    showMsg("wiz-step2-msg", "正在测试连接…", "ok");
    try {
      const res = await api.probeModel({
        api: $("wiz-api").value,
        base_url: $("wiz-base-url").value,
        model: $("wiz-model").value,
        api_key: $("wiz-key").value,
        session_id: $("wiz-session").value.trim(),
      });
      if (res.ok) {
        showMsg("wiz-step2-msg", `连接成功（${res.ms} ms）：${res.model} 回复 "${res.sample}"`, "ok");
      } else {
        showMsg("wiz-step2-msg", `连接失败：${res.error}`, "err");
      }
    } catch (err) {
      showMsg("wiz-step2-msg", `测试失败：${err.message || err}`, "err");
    }
  });
  $("wiz-save-ai").addEventListener("click", async () => {
    try {
      const preset = state.presets[state.wizPreset];
      const saved = await api.saveModelSettings({
        root: state.currentWorkspace,
        api: $("wiz-api").value,
        provider: preset?.provider || "",
        base_url: $("wiz-base-url").value,
        model: $("wiz-model").value,
        session_id: $("wiz-session").value.trim(),
        secretModelApiKey: $("wiz-key").value || undefined,
      });
      if (saved?.values?.session_id) $("wiz-session").value = saved.values.session_id;
      setWizardStep(3);
    } catch (err) {
      showMsg("wiz-step2-msg", `保存失败：${err.message || err}`, "err");
    }
  });

  // 向导 Step 3
  const wizDrop = $("wiz-drop-box");
  wizDrop.addEventListener("click", async () => {
    const picked = await api.pickBooks();
    if (!picked.canceled) await handleImportedFiles(picked.files, "wiz-step3-msg");
  });
  wizDrop.addEventListener("dragover", (ev) => {
    ev.preventDefault();
    wizDrop.classList.add("is-over");
  });
  wizDrop.addEventListener("dragleave", () => wizDrop.classList.remove("is-over"));
  wizDrop.addEventListener("drop", async (ev) => {
    ev.preventDefault();
    wizDrop.classList.remove("is-over");
    const paths = api.resolveDroppedPaths(ev.dataTransfer?.files);
    await handleImportedFiles(paths, "wiz-step3-msg");
  });
  $("wiz-finish").addEventListener("click", async () => {
    await closeOverlays();
    await api.navigateTab("home", "/");
  });

  // 设置页事件
  $("set-open-ws").addEventListener("click", () => openExistingWorkspaceFlow());
  $("set-new-ws").addEventListener("click", () => openWizard($("wiz-root-input").value));
  $("set-tray-pref").addEventListener("change", (ev) => api.setTrayPref(ev.target.checked));
  for (const pill of document.querySelectorAll("#set-provider-grid .provider-pill")) {
    pill.addEventListener("click", () => applyPresetToFields("set", pill.dataset.preset));
  }
  $("set-clear-key").addEventListener("click", () => {
    $("set-key").value = "";
    state.clearModelKeyFlag = true;
    showMsg("set-ai-msg", "已标记清除密钥，点击「保存并应用」后生效", "ok");
  });

  $("set-test-ai").addEventListener("click", async () => {
    showMsg("set-ai-msg", "正在测试连接…", "ok");
    try {
      const res = await api.probeModel({
        api: $("set-api").value,
        base_url: $("set-base-url").value,
        model: $("set-model").value,
        provider: $("set-provider").value,
        api_key: $("set-key").value,
        session_id: $("set-session").value.trim(),
      });
      if (res.ok) {
        showMsg("set-ai-msg", `连接成功（${res.ms} ms）：${res.model} 回复 "${res.sample}"`, "ok");
      } else {
        showMsg("set-ai-msg", `连接失败：${res.error}`, "err");
      }
    } catch (err) {
      showMsg("set-ai-msg", `测试失败：${err.message || err}`, "err");
    }
  });

  $("set-save-ai").addEventListener("click", async () => {
    if (!state.currentWorkspace) {
      showMsg("set-ai-msg", "请先选择工作区", "err");
      return;
    }
    const payload = {
      root: state.currentWorkspace,
      api: $("set-api").value,
      provider: $("set-provider").value,
      base_url: $("set-base-url").value,
      model: $("set-model").value,
      thinking: $("set-thinking").value,
      session_id: $("set-session").value.trim(),
    };
    const newKey = $("set-key").value.trim();
    if (newKey) payload.secretModelApiKey = newKey;
    else if (state.clearModelKeyFlag) payload.secretModelApiKey = "";
    const mineruKey = $("set-mineru-key").value.trim();
    if (mineruKey) payload.secretMineruApiKey = mineruKey;

    try {
      const saved = await api.saveModelSettings(payload);
      if (saved?.values?.session_id) $("set-session").value = saved.values.session_id;
      $("set-key").value = "";
      $("set-mineru-key").value = "";
      state.clearModelKeyFlag = false;
      showMsg("set-ai-msg", "配置已保存，已更新后台服务环境", "ok");
      await refreshDoctor();
    } catch (err) {
      showMsg("set-ai-msg", `保存失败：${err.message || err}`, "err");
    }
  });

  $("set-refresh-doctor").addEventListener("click", refreshDoctor);

  // 全局拖放
  let dragDepth = 0;
  document.addEventListener("dragenter", (ev) => {
    if (!state.currentWorkspace || !$("wizard-overlay").hidden) return;
    if (ev.dataTransfer?.types?.includes("Files")) {
      dragDepth += 1;
      $("drop-curtain").hidden = false;
    }
  });
  document.addEventListener("dragleave", () => {
    if (dragDepth > 0) dragDepth -= 1;
    if (dragDepth === 0) $("drop-curtain").hidden = true;
  });
  document.addEventListener("dragover", (ev) => {
    if (ev.dataTransfer?.types?.includes("Files")) ev.preventDefault();
  });
  document.addEventListener("drop", async (ev) => {
    if (!state.currentWorkspace || !$("wizard-overlay").hidden) return;
    ev.preventDefault();
    dragDepth = 0;
    $("drop-curtain").hidden = true;
    const paths = api.resolveDroppedPaths(ev.dataTransfer?.files);
    await handleImportedFiles(paths);
  });

  api.onStateChanged(renderTopbar);
  api.onTriggerImport(async () => {
    const picked = await api.pickBooks();
    if (!picked.canceled) await handleImportedFiles(picked.files);
  });
  api.onOpenSettings(() => {
    if ($("settings-overlay").hidden) openSettings(state.activeSettingsPane || "workspace");
    else if (state.currentWorkspace) closeOverlays().then(() => api.navigateTab(state.currentTab || "home", "/"));
  });
  if (typeof api.onCloseOverlay === "function") {
    api.onCloseOverlay(async () => {
      if (state.currentWorkspace) {
        await closeOverlays();
        await api.navigateTab(state.currentTab || "home", "/");
      }
    });
  }
  if (typeof api.onLoadingChanged === "function") {
    api.onLoadingChanged((ev) => {
      const box = $("loading-stage");
      if (!ev || !ev.loading) {
        box.hidden = true;
        return;
      }
      $("loading-text").textContent = ev.label ? `正在启动「${ev.label}」…` : "正在启动服务…";
      box.hidden = false;
    });
  }
}

async function init() {
  wireEvents();
  const initial = await api.getState();
  renderTopbar(initial);
  if (!initial.currentWorkspace) {
    await openWizard(initial.defaultNewWorkspace);
  }
}

init().catch((err) => showToast(`初始化失败：${err.message || err}`));
