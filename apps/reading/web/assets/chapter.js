(function () {
  const parts = location.pathname.split('/').filter(Boolean);
  const UID = decodeURIComponent(parts[1] || '');
  const N = parts[2] || '01';

  const urlParams = new URLSearchParams(location.search);
  const hashBid = (location.hash || '').startsWith('#blk-') ? location.hash.slice(5) : '';
  const blocksParam = (urlParams.get('blocks') || '')
    .split(',')
    .map((s) => s.trim())
    .filter(Boolean);

  let arrival = {
    from: (urlParams.get('from') || '').trim(),
    query: (urlParams.get('query') || '').trim(),
    hl: (urlParams.get('hl') || '').trim(),
    fn: (urlParams.get('fn') || '').trim(),
    srcN: (urlParams.get('src_n') || '').trim(),
    blockIds: blocksParam.length ? blocksParam : (hashBid ? [hashBid] : []),
    dismissed: false,
  };

  let data = null;
  let bookChapters = [];
  let bookProgress = null;
  let progressSyncTimer = 0;
  let lastSyncedBlockId = '';
  let ignoreScrollUntil = 0;
  let quietResumeDone = false;
  let statusUpdating = false;
  let showSpine = window.innerWidth >= 1180;
  let spineTab = 'map'; // 'map' | 'terms' | 'toc'
  let showMap = true;
  let showTerms = false;
  let showModelBox = false;
  let drawerOpen = window.innerWidth >= 960;
  let hidePins = false;
  let scopeMode = 'chapter';
  let activeToolKey = '';
  const loadingToolKeys = new Set();
  const inFlightRequests = new Map();
  let nextRequestToken = 0;
  let activeRequestToken = 0;
  let cachedToolKeys = new Set();
  let globalBound = false;
  let currentSelection = { block_ids: [], text: '' };
  let lastResult = null;
  let selectionAbortCtrl = null;
  let mapLoading = false;
  let mapStartedAt = 0;
  let mapTimer = 0;
  let mapError = '';
  let mapAbortCtrl = null;
  let scrollRaf = 0;
  let footnoteReturn = null;
  let lastFnTrigger = null;
  let lastScrollY = window.scrollY || 0;
  let fabVisible = true;
  let companionCtrl = null;
  let companionDoc = null;
  let companionMeta = {};
  let companionLoading = false;
  let companionStartedAt = 0;
  let companionTimer = 0;
  let companionError = '';
  let companionAbortCtrl = null;
  let focusedGlossaryTerm = '';
  let activeQuoteCleanup = null;
  const justPinnedIds = new Set();
  let supportsDisplayTransition;

  // 简体转换 / 对照 / 原文 状态
  const ZH_VIEW_KEY = 'reading-zh-view';
  let zhViewPref = 'zh';
  let zhLang = 'zh-Hans';
  let zhDoc = null;
  let zhArrivalHl = '';
  let zhArrivalHlFor = '';
  const zhOrigExpanded = new Set();
  const zhForeignAutoExpanded = new Set();
  let zhStreamCtrl = null;
  let zhStreamState = { running: false, batchIndex: 0, totalBatches: 0, doneBlocks: 0, totalBlocks: 0, error: '' };
  let zhBookStatus = { running: false, status: 'idle', mode: '', current_chapter: null, done_chapters: 0, total_chapters: 0, current_done_blocks: 0, current_total_blocks: 0, error: '' };
  let zhBookPollTimer = 0;
  let zhBookLastDone = -1;
  let zhBookLastCur = null;
  let zhOpenccBusy = false;

  function canTransitionDisplay() {
    if (supportsDisplayTransition !== undefined) return supportsDisplayTransition;
    if (!window.CSS?.supports?.('transition-behavior', 'allow-discrete') || !document.body) {
      return false;
    }
    const probe = document.createElement('div');
    probe.style.cssText = 'transition: display 1s allow-discrete !important; display: block;';
    document.body.appendChild(probe);
    getComputedStyle(probe).display;
    probe.style.display = 'none';
    supportsDisplayTransition = getComputedStyle(probe).display === 'block';
    probe.remove();
    return supportsDisplayTransition;
  }

  function supportsTopLayerExit() {
    return Boolean(window.CSS?.supports?.('overlay', 'auto') && canTransitionDisplay());
  }

  function openPopoverSafe(pop) {
    if (!pop) return;
    pop.removeAttribute('data-closing');
    if (typeof pop.showPopover === 'function') {
      try {
        if (!pop.matches(':popover-open')) pop.showPopover();
        return;
      } catch (e) {}
    }
    pop.classList.add(':popover-open');
    pop.style.display = 'block';
  }

  async function closePopoverSafe(pop) {
    if (!pop) return;
    if (!supportsTopLayerExit()) {
      pop.setAttribute('data-closing', '');
      const animations = pop.getAnimations ? pop.getAnimations({ subtree: true }) : [];
      if (animations.length > 0) {
        await Promise.race([
          Promise.allSettled(animations.map((a) => a.finished)),
          new Promise((r) => setTimeout(r, 360)),
        ]);
      }
      if (!pop.hasAttribute('data-closing')) return;
      pop.removeAttribute('data-closing');
    }
    if (typeof pop.hidePopover === 'function') {
      try {
        if (pop.matches(':popover-open')) pop.hidePopover();
        return;
      } catch (e) {}
    }
    pop.classList.remove(':popover-open');
    pop.style.display = 'none';
  }

  const FALLBACK_PROFILES = {
    practical: {
      read_type: 'practical', name: '实用型书', adler_category: '实用型书',
      goal: '锁定「目的 → 手段 → 成立条件 → 避坑边界」，提炼可执行 SOP、条件决策与失效复盘',
      blueprints: [
        { blueprint: 'flow_swimlane', label: '执行步骤' },
        { blueprint: 'decision_tree', label: '决策树' },
        { blueprint: 'quadrant_matrix', label: '优先级四象限' },
      ],
      extensions: [
        { action: 'checklist', label: '自检清单', cross_search: false },
        { action: 'failure_postmortem', label: '反例与失效复盘', cross_search: false },
      ],
      post_tools: [
        { kind: 'extension', key: 'checklist', label: '自检清单' },
        { kind: 'diagram', key: 'decision_tree', label: '决策树' },
      ],
      debunked_label: '常见误区',
      debunked_badge: '反例警示',
      uncertain_label: '适用边界与待验证处',
      tensions_label: '',
      people_label: '核心主体 / 角色',
      term_badge: '术语与工具',
      questions_badge: '先想再读',
      show_core_thesis: false,
      show_evidence_note: false,
    },
    literature: {
      read_type: 'literature', name: '想象文学', adler_category: '想象文学',
      goal: '重沉浸与体验：把握叙事张力、人物阵营、舞台/空间动线、伏笔视角与细读意象',
      blueprints: [
        { blueprint: 'tension_curve', label: '叙事张力曲线' },
        { blueprint: 'relation_graph', label: '人物与阵营图谱' },
        { blueprint: 'spatial_route', label: '空间与舞台动线' },
      ],
      extensions: [
        { action: 'narrative_clues', label: '叙事视角与伏笔线索', cross_search: false },
        { action: 'imagery', label: '意象、潜台词与细读', cross_search: false },
      ],
      post_tools: [
        { kind: 'diagram', key: 'relation_graph', label: '人物关系' },
        { kind: 'extension', key: 'imagery', label: '意象与细读' },
      ],
      debunked_label: '误读提醒',
      debunked_badge: '文本依据',
      uncertain_label: '留白与未解处',
      tensions_label: '核心冲突',
      people_label: '出场人物',
      term_badge: '背景与典故',
      questions_badge: '默认不剧透',
      show_core_thesis: false,
      show_evidence_note: false,
    },
    history: {
      read_type: 'history', name: '历史书', adler_category: '历史书',
      goal: '多线并行时空对照、权力阵营拆解、历史因果演进与跨史家视角比对',
      blueprints: [
        { blueprint: 'parallel_timeline', label: '时间轴' },
        { blueprint: 'power_hierarchy', label: '权力与阵营结构' },
        { blueprint: 'spatial_route', label: '地理与空间态势' },
        { blueprint: 'historical_causality', label: '历史因果演进图' },
      ],
      extensions: [
        { action: 'historical_dossier', label: '人物与名物档案', cross_search: false },
        { action: 'compare_context', label: '他书对照', cross_search: true },
      ],
      post_tools: [
        { kind: 'diagram', key: 'parallel_timeline', label: '时间轴' },
        { kind: 'extension', key: 'compare_context', label: '他书对照' },
      ],
      debunked_label: '史料辨伪',
      debunked_badge: '作者实证',
      uncertain_label: '作者没下死话的地方',
      tensions_label: '核心张力对决',
      people_label: '出场人物',
      term_badge: '背景与典故',
      questions_badge: '默认不剧透',
      show_core_thesis: false,
      show_evidence_note: false,
    },
    science: {
      read_type: 'science', name: '科学与数学', adler_category: '科学与数学',
      goal: '理清公理/观测推导、临界相变与真实参数响应、物理/演化机制、核心词典与适用边界',
      blueprints: [
        { blueprint: 'derivation_dag', label: '公理-定理推导图' },
        { blueprint: 'sensitivity_chart', label: '临界条件与参数响应图' },
        { blueprint: 'system_flow', label: '机制与装置流图' },
      ],
      extensions: [
        { action: 'concept_glossary', label: '核心概念与公式词典', cross_search: false },
        { action: 'boundary_check', label: '演进与适用边界', cross_search: false },
      ],
      post_tools: [
        { kind: 'diagram', key: 'derivation_dag', label: '推导链' },
        { kind: 'diagram', key: 'sensitivity_chart', label: '临界与参数' },
      ],
      debunked_label: '旧说澄清',
      debunked_badge: '科学依据',
      uncertain_label: '适用边界与未解处',
      tensions_label: '',
      people_label: '涉及学者 / 团队',
      term_badge: '术语与符号',
      questions_badge: '先想再读',
      show_core_thesis: true,
      show_evidence_note: true,
      core_thesis_label: '核心结论 / 规律',
      evidence_note_label: '理想化前提与检验依据',
      evidence_method_label: '关键前提与检验方式',
      evidence_limits_label: '成立条件与失效边界',
    },
    philosophy: {
      read_type: 'philosophy', name: '哲学书', adler_category: '哲学书',
      goal: '抠紧作者专属词义边界，剥离前提 → 推论 → 结论、批判谱系、论战交锋与反例边界',
      blueprints: [
        { blueprint: 'argument_map', label: '论证逻辑树' },
        { blueprint: 'term_contrast', label: '词义辨析双栏表' },
        { blueprint: 'lineage_dag', label: '批判谱系图' },
      ],
      extensions: [
        { action: 'sparring_dossier', label: '学术交锋档案', cross_search: false },
        { action: 'counterexample_lab', label: '反例与现实检验', cross_search: false },
      ],
      post_tools: [
        { kind: 'diagram', key: 'argument_map', label: '论证树' },
        { kind: 'diagram', key: 'lineage_dag', label: '思想谱系' },
        { kind: 'diagram', key: 'term_contrast', label: '词义辨析' },
      ],
      debunked_label: '常见误读',
      debunked_badge: '论证辨析',
      uncertain_label: '作者未定论与留白',
      tensions_label: '核心论辩',
      people_label: '涉及思想家 / 学派',
      term_badge: '原词与背景',
      questions_badge: '先想再读',
      show_core_thesis: true,
      show_evidence_note: true,
      core_thesis_label: '核心命题 / 立场',
      evidence_note_label: '论证路径与隐含前提',
      evidence_method_label: '主要论证方式 / 思想实验',
      evidence_limits_label: '隐含前提与潜在反驳',
    },
    social: {
      read_type: 'social', name: '社会科学', adler_category: '社会科学',
      goal: '以议题为中心：厘清混杂术语、多变量因果反馈与跨作者对照',
      blueprints: [
        { blueprint: 'causal_loop', label: '因果回路' },
        { blueprint: 'concept_matrix', label: '跨学派概念矩阵' },
        { blueprint: 'metric_chart', label: '实证数据' },
      ],
      extensions: [
        { action: 'method_audit', label: '方法与样本局限', cross_search: true },
        { action: 'actor_incentives', label: '行动者激励与博弈', cross_search: false },
      ],
      post_tools: [
        { kind: 'diagram', key: 'causal_loop', label: '因果回路' },
        { kind: 'diagram', key: 'metric_chart', label: '实证数据' },
        { kind: 'extension', key: 'compare_context', label: '他书对照' },
      ],
      debunked_label: '误区澄清',
      debunked_badge: '作者辨析',
      uncertain_label: '作者没下死话的地方',
      tensions_label: '核心张力',
      people_label: '关键行动者 / 学者',
      term_badge: '制度与背景',
      questions_badge: '先想再读',
      show_core_thesis: true,
      show_evidence_note: true,
    },
    visual: {
      read_type: 'visual', name: '图册与视觉', adler_category: '图册与设定集',
      goal: '建立构图元素、工艺原型与时代流派索引',
      blueprints: [{ blueprint: 'element_matrix', label: '构图元素索引表' }],
      extensions: [{ action: 'craft_notes', label: '工艺流派考据', cross_search: false }],
      post_tools: [],
      debunked_label: '常见误读',
      debunked_badge: '图注依据',
      uncertain_label: '图注缺失与待考处',
      tensions_label: '',
      people_label: '画师 / 工艺与题材',
      term_badge: '技法与名词',
      questions_badge: '先想再读',
      show_core_thesis: false,
      show_evidence_note: false,
    },
  };

  function getPref(key, fallback) {
    try {
      return localStorage.getItem(key) || fallback;
    } catch (e) {
      return fallback;
    }
  }

  function setPref(key, val) {
    try {
      if (val == null || val === '') localStorage.removeItem(key);
      else localStorage.setItem(key, String(val));
    } catch (e) {}
  }

  function applyTypographyPrefs() {
    const size = getPref('reading-font-size', '18');
    const measure = getPref('reading-measure', '680');
    document.documentElement.style.setProperty('--reader-size', size + 'px');
    document.documentElement.style.setProperty('--reader-measure', measure + 'px');
    document.querySelectorAll('[data-font-size]').forEach((btn) => {
      btn.setAttribute('aria-pressed', String(btn.getAttribute('data-font-size') === size));
    });
    document.querySelectorAll('[data-measure]').forEach((btn) => {
      btn.setAttribute('aria-pressed', String(btn.getAttribute('data-measure') === measure));
    });
  }

  function getStoredReadType() {
    return getPref('reading-profile:' + UID, '');
  }

  function setStoredReadType(rt) {
    const def = (data && data.reading_profile && data.reading_profile.read_type) || '';
    if (!rt || rt === def) setPref('reading-profile:' + UID, '');
    else setPref('reading-profile:' + UID, rt);
  }

  function activeProfile() {
    const serverProf = (data && data.reading_profile) || FALLBACK_PROFILES.social;
    const override = getStoredReadType();
    if (override && override !== serverProf.read_type && FALLBACK_PROFILES[override]) {
      return Object.assign({}, serverProf, FALLBACK_PROFILES[override], { overridden: true });
    }
    return Object.assign({}, serverProf, { overridden: false });
  }

  function buildSearchHref(queryText, bookOnly) {
    const targetParams = new URLSearchParams();
    if (queryText) targetParams.set('q', queryText);
    if (bookOnly) targetParams.set('books', UID);
    targetParams.set('from', 'reading');
    targetParams.set('mode', 'trace');
    return '/go/search?to=' + encodeURIComponent('/?' + targetParams.toString());
  }

  function buildRelatedHref(queryText, srcPath, srcLine) {
    const targetParams = new URLSearchParams();
    if (queryText) targetParams.set('q', queryText);
    targetParams.set('from', 'reading');
    targetParams.set('mode', 'related');
    targetParams.set('exclude', UID);
    if (srcPath) targetParams.set('src_path', srcPath);
    if (srcLine) targetParams.set('src_line', String(srcLine));
    targetParams.set('threshold', '0.45');
    return '/go/search?to=' + encodeURIComponent('/?' + targetParams.toString());
  }

  function clipSearchProbe(text) {
    const clean = String(text || '').replace(/^[#>\-\*\s]+/, '').replace(/\s+/g, ' ').trim();
    if (clean.length <= 120) return clean;
    const cut = clean.slice(0, 120);
    const punct = Math.max(cut.lastIndexOf('。'), cut.lastIndexOf('，'), cut.lastIndexOf('；'), cut.lastIndexOf(' '));
    return (punct >= 48 ? cut.slice(0, punct) : cut).trim();
  }

  function loadZhViewPref() {
    const v = getPref(ZH_VIEW_KEY, 'zh');
    return (v === 'zh' || v === 'bilingual' || v === 'orig') ? v : 'zh';
  }

  function normalizeZhDoc(raw) {
    if (!raw || typeof raw !== 'object') {
      return {
        status: 'none',
        method: '',
        profile: '',
        model: '',
        title: '',
        done_blocks: 0,
        total_blocks: 0,
        running: false,
        stale: false,
        refused_blocks: [],
        failed_blocks: [],
        blocks: {},
        opencc_available: true,
        companion_needs_refresh: false,
        updated_at: '',
      };
    }
    return {
      status: String(raw.status || 'none'),
      method: String(raw.method || ''),
      profile: String(raw.profile || ''),
      model: String(raw.model || ''),
      title: String(raw.title || ''),
      done_blocks: Number(raw.done_blocks || 0),
      total_blocks: Number(raw.total_blocks || 0),
      running: Boolean(raw.running),
      stale: Boolean(raw.stale),
      refused_blocks: Array.isArray(raw.refused_blocks) ? raw.refused_blocks.slice() : [],
      failed_blocks: Array.isArray(raw.failed_blocks) ? raw.failed_blocks.slice() : [],
      blocks: (raw.blocks && typeof raw.blocks === 'object') ? Object.assign({}, raw.blocks) : {},
      opencc_available: raw.opencc_available !== false,
      companion_needs_refresh: Boolean(raw.companion_needs_refresh),
      updated_at: String(raw.updated_at || ''),
    };
  }

  function hasZhBlocks() {
    if (!zhDoc) return false;
    if (zhDoc.status === 'ready' || zhDoc.status === 'partial') return true;
    return Object.keys(zhDoc.blocks || {}).length > 0;
  }

  function isChapterZhRunning() {
    return Boolean(zhStreamState.running || (zhDoc && zhDoc.running));
  }

  function effectiveZhView() {
    if (!hasZhBlocks()) return 'orig';
    return (zhViewPref === 'zh' || zhViewPref === 'bilingual' || zhViewPref === 'orig') ? zhViewPref : 'zh';
  }

  function zhEntryForBlock(bid) {
    if (!zhDoc || !zhDoc.blocks || !bid) return null;
    const entry = zhDoc.blocks[bid];
    return (entry && typeof entry === 'object') ? entry : null;
  }

  function hasValidZhEntry(blk, entry) {
    if (!entry) return false;
    const st = String(entry.status || 'ok');
    if (st === 'refused' || st === 'failed') return false;
    const kind = blk.kind || 'paragraph';
    if (kind === 'list') return Array.isArray(entry.items) && entry.items.length > 0;
    if (kind === 'table') return Array.isArray(entry.head) || Array.isArray(entry.rows);
    return typeof entry.text === 'string' && entry.text.length > 0;
  }

  function displayChapterTitle() {
    const orig = (data && data.chapter && data.chapter.title) || '';
    if (effectiveZhView() !== 'orig' && zhDoc && zhDoc.title) return zhDoc.title;
    return orig;
  }

  function displayTocTitle(ch) {
    if (!ch) return '';
    if (effectiveZhView() !== 'orig' && ch.zh_title) return ch.zh_title;
    return ch.title || '';
  }

  function findHighlightRange(raw, probe) {
    if (!probe || arrival.dismissed) return null;
    const probeList = Array.isArray(probe) ? probe : [probe];
    for (const item of probeList) {
      const cleanProbe = String(item || '').trim();
      if (!cleanProbe) continue;
      const candidates = [cleanProbe];
      if (cleanProbe.length > 32) candidates.push(cleanProbe.slice(0, 32));
      if (cleanProbe.length > 16) candidates.push(cleanProbe.slice(0, 16));
      for (const cand of candidates) {
        const idx = raw.indexOf(cand);
        if (idx >= 0) return [idx, idx + cand.length];
      }
    }
    return null;
  }

  function highlightEscaped(text, probe) {
    const raw = String(text || '');
    const range = findHighlightRange(raw, probe);
    if (!range) return RD.esc(raw);
    return (
      RD.esc(raw.slice(0, range[0])) +
      '<mark class="hl-hit">' + RD.esc(raw.slice(range[0], range[1])) + '</mark>' +
      RD.esc(raw.slice(range[1]))
    );
  }

  function alignedFnRefs(origRefs, fnOffsets, fnPreviews) {
    if (!Array.isArray(origRefs) || !origRefs.length) return origRefs;
    const hasOff = Array.isArray(fnOffsets);
    const hasPrev = Array.isArray(fnPreviews);
    if (!hasOff && !hasPrev) return origRefs;
    return origRefs.map((ref, idx) => {
      const next = Object.assign({}, ref);
      if (hasOff && idx < fnOffsets.length) {
        const off = Number(fnOffsets[idx]);
        if (Number.isFinite(off)) next.pos = off;
      }
      if (hasPrev && idx < fnPreviews.length && fnPreviews[idx]) {
        next.preview = String(fnPreviews[idx]);
      }
      return next;
    });
  }

  function buildExternalFootnoteHref(chN, blockId, marker) {
    if (blockId) {
      const targetParams = new URLSearchParams();
      targetParams.set('from', 'footnote');
      if (marker) targetParams.set('fn', marker);
      targetParams.set('src_n', String(N).padStart(2, '0'));
      return RD.chapterHref(UID, chN) + '?' + targetParams.toString() + '#blk-' + encodeURIComponent(blockId);
    }
    return RD.chapterHref(UID, chN);
  }

  function renderFnRefButton(ref, opts) {
    const omitIds = Boolean(opts && opts.omitIds);
    const marker = String(ref.marker || '');
    const isLocal = Boolean(ref.target_block);
    const cls = 'fn-ref' + (isLocal ? '' : ' is-external');
    const ch = ref.target_chapter || null;
    const preview = String(ref.preview || (ch && ch.preview) || '').trim();
    const shortPreview = preview.length > 120 ? (preview.slice(0, 120) + '…') : preview;
    const title = shortPreview
      ? ('注 [' + marker + ']：' + shortPreview)
      : (isLocal
          ? ('查看注释 [' + marker + ']')
          : ('注释 [' + marker + '] 不在本章正文，点击查看提示'));
    return (
      '<sup class="fn-ref-wrap">' +
        '<button type="button" class="' + cls + '"' +
          (!omitIds && ref.id ? ' id="' + RD.esc(ref.id) + '"' : '') +
          ' data-fn-ref="' + RD.esc(ref.id || '') + '"' +
          ' data-fn-marker="' + RD.esc(marker) + '"' +
          (isLocal ? ' data-fn-target="' + RD.esc(ref.target_block) + '"' : '') +
          ' data-fn-status="' + RD.esc(ref.status || (isLocal ? 'local' : 'unresolved')) + '"' +
          (ref.target_file ? ' data-fn-target-file="' + RD.esc(ref.target_file) + '"' : '') +
          (ch ? ' data-fn-target-ch-n="' + RD.esc(ch.n) + '" data-fn-target-ch-title="' + RD.esc(ch.title || '') + '"' : '') +
          (ch && ch.block_id ? ' data-fn-target-block="' + RD.esc(ch.block_id) + '"' : '') +
          (preview ? ' data-fn-preview="' + RD.esc(preview) + '"' : '') +
          ' title="' + RD.esc(title) + '"' +
          ' aria-label="注释 ' + RD.esc(marker) + '">' +
          RD.esc(marker) +
        '</button>' +
      '</sup>'
    );
  }

  function renderRichText(text, probe, fnRefs, opts) {
    if (!fnRefs || !fnRefs.length) return highlightEscaped(text, probe);
    const raw = String(text || '');
    const hl = findHighlightRange(raw, probe);
    const byPos = new Map();
    const pts = new Set([0, raw.length]);
    if (hl) {
      pts.add(hl[0]);
      pts.add(hl[1]);
    }
    for (const ref of fnRefs) {
      const p = Math.max(0, Math.min(raw.length, Number(ref.pos || 0)));
      pts.add(p);
      if (!byPos.has(p)) byPos.set(p, []);
      byPos.get(p).push(ref);
    }
    const sorted = Array.from(pts).sort((a, b) => a - b);
    let out = '';
    if (byPos.has(0)) {
      out += byPos.get(0).map((r) => renderFnRefButton(r, opts)).join('');
    }
    for (let i = 0; i < sorted.length - 1; i++) {
      const a = sorted[i];
      const b = sorted[i + 1];
      if (b > a) {
        const chunk = RD.esc(raw.slice(a, b));
        const inHl = Boolean(hl && a >= hl[0] && b <= hl[1]);
        out += inHl ? ('<mark class="hl-hit">' + chunk + '</mark>') : chunk;
      }
      if (byPos.has(b)) {
        out += byPos.get(b).map((r) => renderFnRefButton(r, opts)).join('');
      }
    }
    return out;
  }

  function arrivalBlockText() {
    const blocks = (data && data.blocks) || [];
    if (!arrival.blockIds.length) return arrival.hl || '';
    const picked = blocks.filter((b) => arrival.blockIds.includes(b.id));
    return picked.map((b) => b.text || '').filter(Boolean).join('\n') || arrival.hl || '';
  }

  function arrivalActive() {
    return !arrival.dismissed && Boolean(arrival.from || arrival.query || arrival.hl || arrival.blockIds.length);
  }

  function renderArrivalBanner() {
    const el = RD.mount('arrival-banner');
    if (!el) return;
    if (!arrivalActive()) {
      el.hidden = true;
      el.innerHTML = '';
      return;
    }
    el.hidden = false;
    const sourceLabel = arrival.from === 'daily'
      ? '来自往期日课'
      : (arrival.from === 'footnote' ? '来自正文注释' : '来自书库检索');
    const bidLabel = arrival.blockIds.length ? arrival.blockIds.join(', ') : '';
    const primaryBid = arrival.blockIds[0] || '';
    const queryOrFn = arrival.query
      ? '<span class="arrival-query">「' + RD.esc(arrival.query) + '」</span>'
      : (arrival.fn ? '<span class="arrival-query">注 [' + RD.esc(arrival.fn) + ']</span>' : '');
    el.innerHTML =
      '<div class="arrival-row">' +
        '<div class="arrival-info">' +
          '<span class="arrival-badge">' + RD.esc(sourceLabel) + '</span>' +
          queryOrFn +
          (bidLabel && primaryBid
            ? '<button type="button" class="wb-btn arrival-loc" id="btn-arrival-focus">定位到 ' + RD.esc(bidLabel) + '</button>'
            : '') +
        '</div>' +
        '<div class="arrival-actions">' +
          '<button type="button" class="wb-btn primary" id="btn-arrival-explain">解释这段</button>' +
          (arrival.query
            ? '<button type="button" class="wb-btn" id="btn-arrival-ask">带原问题追问</button>'
            : '') +
          (arrival.from === 'search'
            ? '<a class="wb-btn" href="' + buildSearchHref(arrival.query, false) + '" target="_blank" rel="noopener">去书库重搜 ↗</a>'
            : '') +
          (arrival.from === 'footnote' && arrival.srcN
            ? '<a class="wb-btn" href="' + RD.chapterHref(UID, arrival.srcN) + '">回到第 ' + RD.esc(arrival.srcN) + ' 章</a>'
            : '') +
          '<button type="button" class="wb-btn arrival-close" id="btn-arrival-close" aria-label="收起提示">×</button>' +
        '</div>' +
      '</div>';

    const focusBtn = RD.mount('btn-arrival-focus');
    if (focusBtn && primaryBid) {
      focusBtn.addEventListener('click', () => focusBlock(primaryBid));
    }
    const explainBtn = RD.mount('btn-arrival-explain');
    if (explainBtn) {
      explainBtn.addEventListener('click', () => {
        const ids = arrival.blockIds.length ? arrival.blockIds : (data.blocks && data.blocks[0] ? [data.blocks[0].id] : []);
        currentSelection = { block_ids: ids, text: arrivalBlockText() };
        runAssist('explain', '');
      });
    }
    const askBtn = RD.mount('btn-arrival-ask');
    if (askBtn) {
      askBtn.addEventListener('click', () => {
        const ids = arrival.blockIds.length ? arrival.blockIds : (data.blocks && data.blocks[0] ? [data.blocks[0].id] : []);
        currentSelection = { block_ids: ids, text: arrivalBlockText() };
        setDrawerOpen(true);
        const cpHost = RD.mount('companion-host');
        if (cpHost) cpHost.hidden = true;
        RD.mount('drawer-empty').hidden = true;
        RD.mount('drawer-quote').hidden = false;
        RD.mount('drawer-quote').textContent = currentSelection.text || ('已选 ' + ids.length + ' 段');
        const qEl = RD.mount('drawer-ask-input');
        if (qEl) {
          qEl.value = arrival.query;
          qEl.focus();
        }
      });
    }
    const closeBtn = RD.mount('btn-arrival-close');
    if (closeBtn) {
      closeBtn.addEventListener('click', () => {
        const wasFn = arrival.from === 'footnote';
        arrival.dismissed = true;
        renderArrivalBanner();
        renderBlocks();
        if (wasFn) clearActiveFootnoteDef();
      });
    }
  }

  function syncBackdrop() {
    const bd = RD.mount('desk-backdrop');
    if (!bd) return;
    const narrowSpine = window.innerWidth <= 1180 && showSpine;
    const narrowDrawer = window.innerWidth <= 920 && drawerOpen;
    bd.hidden = !(narrowSpine || narrowDrawer);
  }

  function toolCacheKey(readType, action, blueprint) {
    const keyPart = (action === 'diagram' && blueprint) ? blueprint : action;
    return String(readType || 'social') + '_' + String(action || '') + '_' + String(keyPart || '');
  }

  function renderToolButtonsHtml(prof) {
    const bps = prof.blueprints || [];
    const exts = prof.extensions || [];
    const checkSvg = '<svg class="tool-cache-ico" width="11" height="11" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="2.1" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M3.2 8.4 6.5 11.7 12.8 4.6"/></svg>';
    const bpButtons = bps.map((bp) => {
      const key = 'diagram:' + bp.blueprint;
      const ckey = toolCacheKey(prof.read_type, 'diagram', bp.blueprint);
      const isCached = cachedToolKeys.has(ckey);
      const isAct = activeToolKey === key;
      const isLoad = loadingToolKeys.has(key);
      const cls = 'marg-tool-btn' +
        (isCached ? ' is-cached' : ' is-uncached') +
        (isAct ? ' active' : '') +
        (isLoad ? ' is-loading' : '');
      const tip = (bp.description ? bp.description + ' · ' : '') +
        (scopeMode === 'selection'
          ? (isCached ? '已有全章缓存；当前针对所选段即时生成，不覆盖缓存' : '当前针对所选段即时生成')
          : (isCached ? '已有全章缓存，点击立即查看' : '尚未生成全章缓存，点击调用模型'));
      return '<button type="button" class="' + cls + '"' +
        ' data-run-blueprint="' + RD.esc(bp.blueprint) + '"' +
        ' data-tool-key="' + RD.esc(key) + '"' +
        ' data-cache-key="' + RD.esc(ckey) + '"' +
        ' aria-pressed="' + String(isAct) + '"' +
        ' title="' + RD.esc(tip) + '">' +
        (isLoad ? '<span class="tool-spin-dot" aria-hidden="true"></span>' : (isCached ? checkSvg : '')) +
        '<span>' + RD.esc(bp.label) + '</span>' +
        '</button>';
    }).join('');
    const extButtons = exts.map((ext) => {
      const key = 'ext:' + ext.action;
      const ckey = toolCacheKey(prof.read_type, ext.action, '');
      const isCached = cachedToolKeys.has(ckey);
      const isAct = activeToolKey === key;
      const isLoad = loadingToolKeys.has(key);
      const cls = 'marg-tool-btn' +
        (isCached ? ' is-cached' : ' is-uncached') +
        (isAct ? ' active' : '') +
        (isLoad ? ' is-loading' : '');
      const tip = (ext.hint ? ext.hint + ' · ' : '') +
        (scopeMode === 'selection'
          ? (isCached ? '已有全章缓存；当前针对所选段即时生成，不覆盖缓存' : '当前针对所选段即时生成')
          : (isCached ? '已有全章缓存，点击立即查看' : '尚未生成全章缓存，点击调用模型'));
      return '<button type="button" class="' + cls + '"' +
        ' data-run-ext="' + RD.esc(ext.action) + '"' +
        ' data-tool-key="' + RD.esc(key) + '"' +
        ' data-cache-key="' + RD.esc(ckey) + '"' +
        ' aria-pressed="' + String(isAct) + '"' +
        ' title="' + RD.esc(tip) + '">' +
        (isLoad ? '<span class="tool-spin-dot" aria-hidden="true"></span>' : (isCached ? checkSvg : '')) +
        '<span>' + RD.esc(ext.label) + '</span>' +
        '</button>' +
        (ext.cross_search ? '<button type="button" class="marg-tool-btn is-link" data-cross-book title="在书库其他书中查找相关论述">跨书对照 ↗</button>' : '');
    }).join('');
    return bpButtons + extButtons;
  }

  function syncToolButtons() {
    const strip = RD.mount('wb-profile-strip');
    if (!strip) return;
    const prof = activeProfile();
    const btnsWrap = strip.querySelector('.marg-ribbon-btns');
    if (btnsWrap) {
      btnsWrap.innerHTML = renderToolButtonsHtml(prof);
    }
    updateScopeIndicator();
  }

  function isBookFinished() {
    return Boolean(bookProgress && bookProgress.status === 'finished');
  }

  function formatYmd(iso) {
    const s = String(iso || '').trim();
    return s.length >= 10 ? s.slice(0, 10) : '';
  }

  function syncSpineStatusButton() {
    const btn = RD.mount('btn-spine-status');
    if (!btn) return;
    const finished = isBookFinished();
    btn.classList.toggle('is-finished', finished);
    btn.disabled = statusUpdating;
    btn.textContent = finished ? '已读 ✓' : '标为已读';
    btn.title = finished ? '点击改回在读' : '将本书标为已读完';
    btn.setAttribute('aria-pressed', String(finished));
  }

  function applyReadChaptersToToc() {
    if (!bookChapters.length) return false;
    const readSet = new Set(
      bookProgress && Array.isArray(bookProgress.read_chapters)
        ? bookProgress.read_chapters.map((x) => Number(x))
        : []
    );
    if (data && (data.blocks || []).length) {
      readSet.add(Number(N));
    }
    let changed = false;
    bookChapters.forEach((c) => {
      const next = Boolean(c.is_read || readSet.has(Number(c.n)));
      if (next !== Boolean(c.is_read)) {
        c.is_read = next;
        changed = true;
      }
    });
    return changed;
  }

  function recordChapterProgress(chapterNum, blockId) {
    const chN = Number(chapterNum);
    if (!(chN > 0)) return Promise.resolve(null);
    const bid = String(blockId || '');
    return RD.api('/api/reading-progress/' + encodeURIComponent(UID), {
      method: 'POST',
      body: { action: 'touch', chapter: chN, block_id: bid },
    }).then((res) => {
      if (res && res.progress) {
        const prevStatus = bookProgress ? bookProgress.status : '';
        bookProgress = res.progress;
        lastSyncedBlockId = String(res.progress.last_block_id || bid);
        const tocChanged = applyReadChaptersToToc();
        if (tocChanged) renderTocDrawer();
        if (prevStatus !== res.progress.status) {
          syncSpineStatusButton();
          if (bookChapters.length) renderChapterPager();
        }
      }
      return res;
    }).catch(() => null);
  }

  function scheduleProgressSync(blockId) {
    const bid = String(blockId || '');
    if (!bid || bid === lastSyncedBlockId || Date.now() < ignoreScrollUntil) return;
    if (progressSyncTimer) clearTimeout(progressSyncTimer);
    progressSyncTimer = setTimeout(() => {
      progressSyncTimer = 0;
      if (bid === lastSyncedBlockId) return;
      lastSyncedBlockId = bid;
      recordChapterProgress(Number(N), bid);
    }, 1800);
  }

  async function toggleBookFinished() {
    if (statusUpdating) return;
    const finished = isBookFinished();
    const nextStatus = finished ? 'reading' : 'finished';
    statusUpdating = true;
    syncSpineStatusButton();
    const finishBtn = RD.mount('btn-ch-finish');
    if (finishBtn) finishBtn.disabled = true;
    try {
      const res = await RD.api('/api/reading-progress/' + encodeURIComponent(UID), {
        method: 'POST',
        body: { action: 'status', status: nextStatus, chapter: Number(N) },
      });
      if (res && res.progress) {
        bookProgress = res.progress;
        const readSet = new Set((res.progress.read_chapters || []).map((x) => Number(x)));
        bookChapters.forEach((c) => {
          c.is_read = readSet.has(Number(c.n));
        });
      }
      statusUpdating = false;
      syncSpineStatusButton();
      renderTocDrawer();
      renderChapterPager();
      RD.toast(nextStatus === 'finished' ? '已标为本书已读完' : '已改回在读');
    } catch (err) {
      statusUpdating = false;
      syncSpineStatusButton();
      if (finishBtn) finishBtn.disabled = false;
      RD.toast((err && err.message) || '更新阅读状态失败', true);
    }
  }

  function renderShell() {
    const book = data.book;
    const ch = data.chapter;
    const pinCount = (data.assist_notes || []).length;
    const mapReady = Boolean(data.chapter_map && data.chapter_map.supported !== false);
    const blockCount = (data.blocks || []).length;
    const prof = activeProfile();
    const avail = (data.reading_profile && data.reading_profile.available_profiles) ||
      Object.values(FALLBACK_PROFILES).map((p) => ({ read_type: p.read_type, name: p.name, adler_category: p.adler_category }));

    RD.mount('crumb').innerHTML =
      '<a class="crumb-book" href="' + RD.bookHref(book.uid) + '" title="' + RD.esc(book.title) + '">' +
        RD.esc(book.title_short || book.title) +
      '</a><i>/</i>' +
      '<span class="crumb-ch">第 ' + RD.esc(ch.n) + ' 章</span>';
    document.title = displayChapterTitle() + ' · ' + (book.title_short || book.title);

    const profileOpts = avail.map((item) =>
      '<option value="' + RD.esc(item.read_type) + '"' + (item.read_type === prof.read_type ? ' selected' : '') + '>' +
      RD.esc(item.name) + '</option>'
    ).join('');

    const hintNote = prof.boundary_hint || prof.sub_kind_hint || '';
    const bps = prof.blueprints || [];
    const toolButtonsHtml = renderToolButtonsHtml(prof);

    const spineBtn = RD.mount('btn-spine');
    if (spineBtn) spineBtn.setAttribute('aria-pressed', String(showSpine));
    const fabEl = RD.mount('btn-drawer-fab');
    if (fabEl) fabEl.hidden = drawerOpen;
    const drawerTopBtn = RD.mount('btn-drawer-top');
    if (drawerTopBtn) drawerTopBtn.setAttribute('aria-pressed', String(drawerOpen));

    const firstBp = bps[0] || null;
    const bookColor = book.color || '#1E3A36';
    const gridCls = 'wb-grid folio-grid' + (drawerOpen ? ' has-drawer' : '') + (showSpine ? '' : ' hide-spine');

    RD.mount('wb-root').innerHTML =
      '<div class="' + gridCls + '" id="wb-grid">' +
        '<aside class="left-spine" id="left-spine" aria-label="章节导览">' +
          '<div class="spine-book-head" style="--book-cloth:' + RD.esc(bookColor) + '">' +
            '<a class="spine-book-link" href="' + RD.bookHref(book.uid) + '">' +
              '<span class="spine-cloth-bar" aria-hidden="true"></span>' +
              '<span class="spine-book-meta">' +
                '<strong class="spine-book-title">' + RD.esc(book.title_short || book.title) + '</strong>' +
                '<small class="spine-book-sub" id="spine-book-sub">' +
                  RD.esc(book.author_display || book.author || '') +
                  (book.subject ? ' · ' + RD.esc(book.subject) : '') +
                '</small>' +
              '</span>' +
            '</a>' +
            '<div class="spine-book-status-row">' +
              '<button type="button" class="spine-status-btn' + (isBookFinished() ? ' is-finished' : '') + '" id="btn-spine-status" aria-pressed="' + String(isBookFinished()) + '" title="' + (isBookFinished() ? '点击改回在读' : '将本书标为已读完') + '">' +
                (isBookFinished() ? '已读 ✓' : '标为已读') +
              '</button>' +
            '</div>' +
          '</div>' +

          '<div class="spine-tabs wb-toolbar" id="wb-toolbar" role="tablist" aria-label="导览视图">' +
            '<button type="button" class="spine-tab" id="btn-map" role="tab" aria-pressed="' + (spineTab === 'map') + '">' +
              mapTabInnerHtml(mapReady) +
            '</button>' +
            '<button type="button" class="spine-tab" id="btn-terms" role="tab" aria-pressed="' + (spineTab === 'terms') + '">术语表</button>' +
            '<button type="button" class="spine-tab" id="btn-toc" role="tab" aria-pressed="' + (spineTab === 'toc') + '">全书目录</button>' +
          '</div>' +

          '<div class="spine-scroll" id="spine-scroll">' +
            '<div class="spine-panel" id="map-drawer"' + (spineTab === 'toc' ? ' hidden' : '') + '></div>' +
            '<div class="spine-panel" id="toc-drawer"' + (spineTab === 'toc' ? '' : ' hidden') + '>' +
              '<div class="spine-muted-empty">正在载入全书目录…</div>' +
            '</div>' +
          '</div>' +

          '<div class="spine-foot">' +
            '<div class="spine-model-wrap" id="model-box"' + (showModelBox ? '' : ' hidden') + '>' +
              '<div class="spine-model-head"><span>伴读模型配置</span></div>' +
              RD.modelSettingsHtml() +
            '</div>' +

            '<div class="spine-perspective-row">' +
              '<label class="spine-persp-lbl" for="profile-select" title="仅调整本章伴读工具视角，不改动书库人账分类">视角</label>' +
              '<div class="spine-select-wrap">' +
                '<select class="spine-select" id="profile-select" aria-label="切换阅读视角">' + profileOpts + '</select>' +
                '<svg class="spine-select-caret" width="12" height="12" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="m6 9 6 6 6-6"/></svg>' +
              '</div>' +
              (prof.overridden ? '<span class="override-dot" title="已临时切换阅读视角">已切换</span>' : '') +
            '</div>' +
            (hintNote ? '<p class="spine-persp-note">' + RD.esc(hintNote) + '</p>' : '') +

            '<div class="spine-util-row">' +
              '<button type="button" class="spine-util-btn" id="btn-toggle-pins" aria-pressed="' + (!hidePins) + '" title="显示或隐藏正文内钉住的旁批">' +
                '旁批 <b id="pin-count">' + pinCount + '</b>' +
              '</button>' +
              '<button type="button" class="spine-util-btn" id="btn-model-box" aria-pressed="' + showModelBox + '" title="模型与推理深度设置">模型</button>' +
              '<button type="button" class="spine-util-btn" id="btn-drawer" aria-pressed="' + drawerOpen + '" title="展开或收起右侧伴读">伴读</button>' +
            '</div>' +

            '<div class="spine-quick-links">' +
              '<a href="' + buildSearchHref('', true) + '" target="_blank" rel="noopener">本书内检索 ↗</a>' +
              '<span aria-hidden="true">·</span>' +
              '<a href="/records?uid=' + encodeURIComponent(UID) + '">本章日志 →</a>' +
            '</div>' +
          '</div>' +
        '</aside>' +

        '<section class="center-page" id="center-page">' +
          '<div class="page-inner">' +
            '<div class="arrival-banner" id="arrival-banner" hidden></div>' +
            '<div class="zh-progress-bar" id="zh-progress-bar" hidden></div>' +
            '<header class="book-chapter-title">' +
              '<div class="kicker">' +
                '<span>' + RD.esc(book.title) + '</span>' +
                (book.subject ? '<span class="kicker-sep">·</span><span>' + RD.esc(book.subject) + '</span>' : '') +
                '<span class="kicker-sep">·</span><span class="kicker-persp">' + RD.esc(prof.name) + '</span>' +
              '</div>' +
              '<h1 id="chapter-heading">' + RD.esc(displayChapterTitle()) + '</h1>' +
              '<div class="colophon">' +
                '<span class="colophon-stats">' +
                  RD.fmt(ch.chars) + ' 字' +
                  '<em>·</em>约 ' + RD.fmt(ch.minutes) + ' 分钟' +
                  '<em>·</em>' + RD.fmt(blockCount) + ' 段' +
                  '<em>·</em>100% 完整正文直出' +
                '</span>' +
                '<button type="button" class="colophon-drawer-btn" id="btn-drawer-reopen"' + (drawerOpen ? ' hidden' : '') + '>打开伴读 →</button>' +
              '</div>' +
            '</header>' +
            '<article class="reader-column"><div class="reader-body" id="reader-body"></div></article>' +
            '<nav class="chapter-pager" id="chapter-pager" aria-label="章节翻页"></nav>' +
          '</div>' +
        '</section>' +

        '<aside class="assist-drawer right-marginalia" id="assist-drawer"' + (drawerOpen ? '' : ' hidden') + ' aria-label="朱批伴读">' +
          '<div class="drawer-head">' +
            '<div class="drawer-head-left">' +
              '<span class="drawer-seal" aria-hidden="true">批</span>' +
              '<h3 id="drawer-title">伴读</h3>' +
            '</div>' +
            '<div class="drawer-head-actions">' +
              '<button type="button" class="desk-ghost-btn" id="btn-pin" disabled title="将当前回答固定到对应段落下方">钉住到段落</button>' +
              '<button type="button" class="desk-icon-btn sm" id="btn-drawer-close" aria-label="收起抽屉" title="收起伴读（]）">' +
                '<svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8"><path d="M18 6 6 18M6 6l12 12"/></svg>' +
              '</button>' +
            '</div>' +
          '</div>' +

          '<div class="marg-deck" hidden>' +
            '<div class="marg-scope-row">' +
              '<div class="marg-tabs" role="tablist">' +
                '<button type="button" id="tab-scope-chapter" data-scope-tab="chapter">全章 · ' + RD.fmt(blockCount) + '段</button>' +
                '<button type="button" id="tab-scope-selection" data-scope-tab="selection">选段精读</button>' +
              '</div>' +
              '<span class="scope-pill" id="strip-scope-pill"></span>' +
            '</div>' +
            (toolButtonsHtml
              ? '<div class="marg-tool-ribbon" id="wb-profile-strip">' +
                  '<div class="marg-ribbon-btns">' + toolButtonsHtml + '</div>' +
                '</div>'
              : '') +
          '</div>' +

          '<div class="drawer-scope-bar" id="drawer-scope-bar" hidden></div>' +

          '<div class="drawer-body" id="drawer-body">' +
            '<div class="cp-zh-refresh-bar" id="cp-zh-refresh-bar" hidden></div>' +
            '<div class="cp-host" id="companion-host"></div>' +
            '<div class="marg-empty" id="drawer-empty" hidden>' +
              '<div class="marg-empty-kicker">' + RD.esc(prof.name) + ' · 随文伴读</div>' +
              '<p class="marg-empty-lead">在正文里划选任意句子，或点击段尾 <b>✦</b>，即可说透这句、查词义/译注、拆解前提或追问。</p>' +
              (prof.goal ? '<p class="marg-empty-goal">' + RD.esc(prof.goal) + '</p>' : '') +
              '<div class="marg-empty-actions">' +
                (firstBp ? '<button type="button" class="desk-primary-btn" id="btn-quick-first-bp">用「' + RD.esc(firstBp.label) + '」总览全章 →</button>' : '') +
              '</div>' +
            '</div>' +
            '<div class="drawer-quote" id="drawer-quote" hidden></div>' +
            '<div class="drawer-diagram" id="drawer-diagram"></div>' +
            '<div class="drawer-answer" id="drawer-answer"></div>' +
            '<div class="drawer-meta" id="drawer-meta"></div>' +
          '</div>' +

          '<div class="drawer-foot">' +
            '<form class="drawer-ask" id="drawer-ask-form">' +
              '<input id="drawer-ask-input" placeholder="对全章或所选段落提问…" aria-label="追问内容">' +
              '<button type="submit" class="drawer-send-btn">追问</button>' +
            '</form>' +
          '</div>' +
        '</aside>' +
      '</div>';

    RD.bindModelSettings();
    const profSel = RD.mount('profile-select');
    if (profSel) {
      profSel.addEventListener('change', () => {
        setStoredReadType(profSel.value);
        activeToolKey = '';
        activeRequestToken = 0;
        renderShell();
        renderZhTopCtrl();
        renderZhProgressBar();
        renderCompanionZhRefreshBanner();
        mountCompanion();
        renderMapDrawer();
        renderTocDrawer();
        renderChapterPager();
        renderBlocks();
        renderSelectionBarButtons();
        bindEvents();
        RD.toast('已切换阅读视角为「' + (FALLBACK_PROFILES[profSel.value] ? FALLBACK_PROFILES[profSel.value].name : profSel.value) + '」');
      });
    }
    updateScopeIndicator();
    renderArrivalBanner();
    syncBackdrop();
  }

  function formatSelectionSpan(ids) {
    if (!ids || !ids.length) return '';
    const firstMeta = companionMeta[ids[0]];
    const secLabel = firstMeta && firstMeta.section ? (' · § ' + firstMeta.section) : '';
    return '已选 ' + ids.length + ' 段' + secLabel;
  }

  function updateScopeIndicator() {
    const ids = (currentSelection && currentSelection.block_ids) || [];
    const total = (data && data.blocks && data.blocks.length) || 0;
    if (!ids.length) scopeMode = 'chapter';

    const tabCh = RD.mount('tab-scope-chapter');
    const tabSel = RD.mount('tab-scope-selection');
    if (tabCh) {
      tabCh.classList.toggle('active', scopeMode === 'chapter');
      tabCh.textContent = '全章 · ' + RD.fmt(total) + '段';
    }
    if (tabSel) {
      tabSel.classList.toggle('active', scopeMode === 'selection' && ids.length > 0);
      tabSel.textContent = ids.length ? ('选段 · ' + formatSelectionSpan(ids)) : '选段精读';
      tabSel.disabled = ids.length === 0;
    }

    const pill = RD.mount('strip-scope-pill');
    if (!pill) return;
    if (scopeMode === 'selection' && ids.length) {
      pill.hidden = false;
      pill.className = 'scope-pill is-sel';
      pill.innerHTML = '<button type="button" class="scope-reset" id="btn-clear-scope" title="清除选段并切回全章">切回全章 ×</button>';
      const clr = RD.mount('btn-clear-scope');
      if (clr) {
        clr.addEventListener('click', (e) => {
          e.stopPropagation();
          clearSelectionScope();
        });
      }
    } else {
      const prof = activeProfile();
      const allKeys = []
        .concat((prof.blueprints || []).map((bp) => toolCacheKey(prof.read_type, 'diagram', bp.blueprint)))
        .concat((prof.extensions || []).map((ext) => toolCacheKey(prof.read_type, ext.action, '')));
      const hitCount = allKeys.filter((k) => cachedToolKeys.has(k)).length;
      if (allKeys.length) {
        pill.hidden = false;
        pill.className = 'scope-pill cache-legend';
        pill.title = '实线带 ✓ 标记的工具已有全章缓存，点击立即可看；虚线框工具尚未缓存，点击将调用模型';
        pill.innerHTML =
          '<span class="cache-legend-mark" aria-hidden="true">✓</span>' +
          '<span>已缓存 ' + hitCount + '/' + allKeys.length + '</span>';
      } else {
        pill.hidden = true;
        pill.innerHTML = '';
      }
    }
  }

  function clearSelectionScope() {
    currentSelection = { block_ids: [], text: '' };
    scopeMode = 'chapter';
    const reader = RD.mount('reader-body');
    if (reader) reader.querySelectorAll('.reader-block.active').forEach((n) => n.classList.remove('active'));
    hideSelectionBar();
    updateScopeIndicator();
  }

  function arrivalProbeForZh() {
    if (!arrival.hl || arrival.dismissed) return '';
    if (zhArrivalHl && zhArrivalHl !== arrival.hl) return [zhArrivalHl, arrival.hl];
    return arrival.hl;
  }

  function renderBlockContentHtml(blk, useZh, zhEntry, probe, opts) {
    const kind = blk.kind || 'paragraph';
    const text = useZh ? (zhEntry.text || '') : (blk.text || '');
    const fnRefs = useZh ? alignedFnRefs(blk.fn_refs, zhEntry.fn_offsets, zhEntry.fn_previews) : blk.fn_refs;
    if (kind === 'heading') {
      const lvl = Math.min(4, Math.max(1, Number(blk.level || 2)));
      return '<h' + lvl + '>' + renderRichText(text, probe, fnRefs, opts) + '</h' + lvl + '>';
    }
    if (kind === 'quote') return '<blockquote>' + renderRichText(text, probe, fnRefs, opts) + '</blockquote>';
    if (kind === 'code') return '<pre><code>' + highlightEscaped(blk.text || '', probe) + '</code></pre>';
    if (kind === 'list') {
      const tag = blk.ordered ? 'ol' : 'ul';
      const origItems = blk.items || [];
      const listItems = useZh ? (zhEntry.items || origItems) : origItems;
      const itemRefs = blk.item_fn_refs || [];
      const zhOffs = useZh ? (zhEntry.item_fn_offsets || []) : [];
      const zhPrevs = useZh ? (zhEntry.item_fn_previews || []) : [];
      const items = listItems.map((x, idx) => {
        const refs = useZh ? alignedFnRefs(itemRefs[idx], zhOffs[idx], zhPrevs[idx]) : itemRefs[idx];
        return '<li>' + renderRichText(x, probe, refs, opts) + '</li>';
      }).join('');
      return '<' + tag + '>' + items + '</' + tag + '>';
    }
    if (kind === 'table') {
      const headList = useZh ? (zhEntry.head || blk.head || []) : (blk.head || []);
      const rowList = useZh ? (zhEntry.rows || blk.rows || []) : (blk.rows || []);
      const head = headList.length
        ? '<thead><tr>' + headList.map((c) => '<th>' + highlightEscaped(c, probe) + '</th>').join('') + '</tr></thead>' : '';
      const rows = rowList.map((r) => '<tr>' + (r || []).map((c) => '<td>' + highlightEscaped(c, probe) + '</td>').join('') + '</tr>').join('');
      return '<div class="reader-table-wrap"><table>' + head + '<tbody>' + rows + '</tbody></table></div>';
    }
    if (kind === 'image') {
      const rel = blk.rel || '';
      const src = rel ? '/api/asset?uid=' + encodeURIComponent(UID) + '&rel=' + encodeURIComponent(rel) : '';
      const cap = useZh && zhEntry && zhEntry.text ? zhEntry.text : (blk.text || '');
      return src
        ? '<figure><img src="' + src + '" alt="' + RD.esc(cap || '插图') + '">' +
          (cap ? '<figcaption class="wb-sub">' + RD.esc(cap) + '</figcaption>' : '') + '</figure>'
        : '<p class="wb-sub">[图片] ' + RD.esc(cap) + '</p>';
    }
    if (kind === 'footnote') {
      if (blk.marker) {
        const backRefs = blk.ref_blocks || [];
        const backBtn = (backRefs.length && !(opts && opts.omitIds))
          ? '<button type="button" class="fn-back-inline" data-fn-back-block="' + RD.esc(backRefs[0]) + '" title="返回正文注释点">↩ 返回正文</button>'
          : '';
        return (
          '<div class="reader-footnote-item" data-fn-def-marker="' + RD.esc(blk.marker) + '">' +
            '<span class="fn-def-num">[' + RD.esc(blk.marker) + ']</span>' +
            '<p class="reader-footnote">' + renderRichText(text, probe, fnRefs, opts) + '</p>' +
            backBtn +
          '</div>'
        );
      }
      return '<p class="reader-footnote">' + renderRichText(text, probe, fnRefs, opts) + '</p>';
    }
    return '<p>' + renderRichText(text, probe, fnRefs, opts) + '</p>';
  }

  function renderBlockInnerHtml(blk, notesByAnchor) {
    const bid = blk.id || '';
    const isHit = arrivalActive() && arrival.blockIds.includes(bid);
    const mode = effectiveZhView();
    const zhEntry = zhEntryForBlock(bid);
    const status = zhEntry ? String(zhEntry.status || 'ok') : '';
    const isRefused = mode !== 'orig' && status === 'refused';
    const isFailed = mode !== 'orig' && status === 'failed';
    const validZh = mode !== 'orig' && hasValidZhEntry(blk, zhEntry);
    const isPeekExpanded = validZh && mode === 'zh' && zhOrigExpanded.has(bid);

    const origProbe = isHit ? arrival.hl : '';
    const zhProbe = isHit ? arrivalProbeForZh() : '';

    let badgeHtml = '';
    if (isRefused) {
      const rTip = zhEntry.reason ? (' title="' + RD.esc(zhEntry.reason) + '"') : '';
      badgeHtml = '<div class="zh-blk-badge is-refused"' + rTip + '>模型拒译 · 已保留原文</div>';
    } else if (isFailed) {
      const fTip = zhEntry.reason ? (' title="' + RD.esc(zhEntry.reason) + '"') : '';
      badgeHtml = '<div class="zh-blk-badge is-failed"' + fTip + '>翻译失败 · 已保留原文</div>';
    }

    let bodyHtml = '';
    if (validZh && mode === 'bilingual') {
      bodyHtml =
        renderBlockContentHtml(blk, true, zhEntry, zhProbe, null) +
        '<div class="zh-bilingual-orig">' +
          renderBlockContentHtml(blk, false, null, origProbe, { omitIds: true }) +
        '</div>';
    } else if (validZh && mode === 'zh') {
      bodyHtml = renderBlockContentHtml(blk, true, zhEntry, zhProbe, null);
      if (isPeekExpanded) {
        bodyHtml +=
          '<div class="zh-orig-peek" data-orig-peek="' + RD.esc(bid) + '">' +
            '<div class="zh-orig-peek-head">' +
              '<span>本段原文</span>' +
              '<button type="button" class="zh-orig-peek-close" data-toggle-orig="' + RD.esc(bid) + '" aria-label="收起本段原文">收起</button>' +
            '</div>' +
            renderBlockContentHtml(blk, false, null, origProbe, { omitIds: true }) +
          '</div>';
      }
    } else {
      bodyHtml = renderBlockContentHtml(blk, false, null, origProbe, null);
    }

    const origToggleHtml = (validZh && mode === 'zh')
      ? '<button type="button" class="zh-orig-toggle" data-toggle-orig="' + RD.esc(bid) + '"' +
          ' aria-expanded="' + String(isPeekExpanded) + '"' +
          ' aria-label="' + (isPeekExpanded ? '收起本段原文' : '查看本段原文') + '"' +
          ' title="' + (isPeekExpanded ? '收起本段原文' : '速览本段原文') + '">原</button>'
      : '';

    const pinned = notesByAnchor.get(bid) || [];
    const pinsHtml = pinned.length
      ? '<div class="pinned-notes">' + pinned.map((note) => {
          const kindLabel = RD.actionNames[note.action] || note.action || '旁批';
          const rawExcerpt = String(note.title || note.selected_text || note.content || '').replace(/\s+/g, ' ').trim();
          const excerpt = rawExcerpt.length > 44 ? rawExcerpt.slice(0, 44) + '…' : rawExcerpt;
          const metaLabel = (note.block_ids || []).join(', ') + (note.stale ? ' · 原文已变' : '');
          return '<details class="pin-card pin-note" data-note-id="' + RD.esc(note.id) + '"' + (justPinnedIds.has(note.id) ? ' open' : '') + '>' +
            '<summary class="pin-note-sum">' +
              '<span class="pin-sum-tag">批注 · ' + RD.esc(kindLabel) + '</span>' +
              '<span class="pin-sum-excerpt">' + RD.esc(excerpt || '点击展开查看旁批') + '</span>' +
              (metaLabel ? '<span class="pin-sum-meta">' + RD.esc(metaLabel) + '</span>' : '') +
            '</summary>' +
            '<div class="pin-note-body">' +
              (note.figure ? '<div class="pin-figure-mount" data-pin-figure="' + RD.esc(note.id) + '"></div>' : (note.diagram_html ? '<div>' + note.diagram_html + '</div>' : '')) +
              (note.content ? '<div class="drawer-answer">' + RD.renderMarkdown(note.content) + '</div>' : '') +
              '<div class="pin-note-foot">' +
                '<button type="button" class="pin-del" data-del-pin="' + RD.esc(note.id) + '">移除</button>' +
              '</div>' +
            '</div>' +
          '</details>';
        }).join('') + '</div>'
      : '';

    return badgeHtml + bodyHtml + origToggleHtml +
      '<button type="button" class="blk-trigger" data-trigger="' + RD.esc(bid) + '" title="伴读这一段">✦</button>' +
      pinsHtml;
  }

  function buildNotesByAnchorMap() {
    const blocks = (data && data.blocks) || [];
    const notesByAnchor = new Map();
    for (const note of ((data && data.assist_notes) || [])) {
      const ids = note.block_ids || [];
      const anchor = ids[ids.length - 1] || (blocks[0] && blocks[0].id);
      if (!anchor) continue;
      if (!notesByAnchor.has(anchor)) notesByAnchor.set(anchor, []);
      notesByAnchor.get(anchor).push(note);
    }
    return notesByAnchor;
  }

  function renderBlockCardClasses(blk) {
    const bid = blk.id || '';
    const isHit = arrivalActive() && arrival.blockIds.includes(bid);
    const mode = effectiveZhView();
    const validZh = mode !== 'orig' && hasValidZhEntry(blk, zhEntryForBlock(bid));
    return 'reader-block' +
      (isHit ? ' hit' : '') +
      (validZh && mode === 'bilingual' ? ' is-bilingual' : '') +
      (validZh && mode === 'zh' ? ' has-zh-orig-toggle' : '');
  }

  function mountPinFiguresIn(rootEl) {
    if (!rootEl || !RD.diagrams || !data) return;
    const noteById = new Map((data.assist_notes || []).map((n) => [n.id, n]));
    rootEl.querySelectorAll('[data-pin-figure]').forEach((mountEl) => {
      const note = noteById.get(mountEl.getAttribute('data-pin-figure'));
      if (note && note.figure) {
        RD.diagrams.renderBlueprintCard(mountEl, note.figure, { onFocusBlock: focusBlock, compact: true });
      }
    });
  }

  function applyForeignArrivalAutoExpand() {
    if (zhLang !== 'foreign' || effectiveZhView() !== 'zh' || !arrivalActive() || !arrival.hl) return;
    for (const bid of arrival.blockIds) {
      if (!zhForeignAutoExpanded.has(bid)) {
        zhForeignAutoExpanded.add(bid);
        zhOrigExpanded.add(bid);
      }
    }
  }

  function renderBlocks() {
    applyForeignArrivalAutoExpand();
    const blocks = (data && data.blocks) || [];
    const notesByAnchor = buildNotesByAnchorMap();
    const reader = RD.mount('reader-body');
    if (!reader) return;
    reader.innerHTML = blocks.map((blk) => {
      const bid = blk.id || '';
      return '<div class="' + renderBlockCardClasses(blk) + '" id="blk-' + RD.esc(bid) + '" data-block="' + RD.esc(bid) + '" data-kind="' + RD.esc(blk.kind || 'paragraph') + '">' +
        renderBlockInnerHtml(blk, notesByAnchor) +
      '</div>';
    }).join('');

    mountPinFiguresIn(reader);
    if (companionCtrl && companionCtrl.applyInlineMarks) {
      companionCtrl.applyInlineMarks();
    }

    const countEl = RD.mount('pin-count');
    if (countEl) countEl.textContent = String((data.assist_notes || []).length);
  }

  function patchBlocksInPlace(blockIds) {
    if (!blockIds || !blockIds.length || !data) return;
    const byId = new Map((data.blocks || []).map((b) => [b.id, b]));
    const notesByAnchor = buildNotesByAnchorMap();
    for (const bid of blockIds) {
      const blk = byId.get(bid);
      const el = document.getElementById('blk-' + bid);
      if (!blk || !el) continue;
      el.className = renderBlockCardClasses(blk) +
        (el.classList.contains('active') ? ' active' : '') +
        (el.classList.contains('flash') ? ' flash' : '') +
        (el.classList.contains('fn-active-def') ? ' fn-active-def' : '');
      el.innerHTML = renderBlockInnerHtml(blk, notesByAnchor);
      mountPinFiguresIn(el);
    }
    if (companionCtrl && companionCtrl.applyInlineMarks) {
      companionCtrl.applyInlineMarks();
    }
  }

  function renderLocalHeadingsFallback() {
    const headings = ((data && data.blocks) || []).filter((b) => b.kind === 'heading' && b.text);
    if (!headings.length) return '';
    return (
      '<div class="local-headings">' +
        '<div class="local-headings-lbl">正文小节</div>' +
        headings.map((h) =>
          '<button type="button" class="tree-leaf" data-jump="' + RD.esc(h.id) + '">' +
            '<span class="tree-leaf-txt">' + RD.esc(h.text) + '</span>' +
            '<span class="tree-leaf-ref" aria-hidden="true">↗</span>' +
          '</button>'
        ).join('') +
      '</div>'
    );
  }

  function mapTabInnerHtml() {
    if (mapLoading) return '本章小节<span class="tab-loading">（生成中…）</span>';
    return '本章小节';
  }

  function syncMapTabLabel() {
    const btn = RD.mount('btn-map');
    if (!btn) return;
    btn.innerHTML = mapTabInnerHtml();
  }

  function mapElapsedText() {
    const secs = Math.max(0, Math.floor((Date.now() - mapStartedAt) / 1000));
    return secs > 0 ? ('已用时 ' + secs + ' 秒') : '正在请求模型…';
  }

  function renderMapDrawer() {
    const box = RD.mount('map-drawer');
    const tocBox = RD.mount('toc-drawer');
    if (!box) return;
    if (spineTab === 'toc') {
      box.hidden = true;
      if (tocBox) tocBox.hidden = false;
      return;
    }
    if (tocBox) tocBox.hidden = true;
    box.hidden = false;

    if (mapLoading) {
      box.innerHTML =
        '<div class="spine-cta-card spine-loading-card" aria-busy="true">' +
          '<div class="spine-loading-head">' +
            '<span class="spine-pulse-dot" aria-hidden="true"></span>' +
            '<strong>正在提炼全章脉络与术语…</strong>' +
          '</div>' +
          '<p class="spine-loading-sub"><span id="map-elapsed">' + RD.esc(mapElapsedText()) + '</span> · 切换目录或继续阅读不会中断任务</p>' +
          '<button type="button" class="desk-ghost-btn" id="btn-cancel-map">取消生成</button>' +
        '</div>' + renderLocalHeadingsFallback();
      bindMapButtons();
      return;
    }

    const cmap = data.chapter_map;
    const gate = (data.preflight && data.preflight.chapter_map) || { supported: true, reason: '' };
    const errHtml = mapError ? '<p class="spine-error-note">' + RD.esc(mapError) + '</p>' : '';

    if (!cmap) {
      if (!gate.supported) {
        box.innerHTML =
          '<div class="spine-cta-card">' +
            '<strong>无需强行展开导图</strong>' +
            '<p>' + RD.esc(gate.reason) + '</p>' +
            errHtml +
            '<button type="button" class="desk-ghost-btn" id="btn-gen-map-force">仍要展开简图</button>' +
          '</div>' + renderLocalHeadingsFallback();
      } else {
        box.innerHTML =
          '<div class="spine-cta-card">' +
            '<strong>本章小节与术语表</strong>' +
            '<p>按需提取本章的小节标题与关键术语，生成后自动缓存以便随时跳转。</p>' +
            errHtml +
            '<button type="button" class="desk-primary-btn" id="btn-gen-map">生成本章小节 →</button>' +
          '</div>' + renderLocalHeadingsFallback();
      }
      bindMapButtons();
      return;
    }

    if (cmap.supported === false) {
      box.innerHTML =
        '<div class="spine-cta-card">' +
          '<strong>直读建议</strong>' +
          '<p>' + RD.esc(cmap.reason) + '</p>' +
          '<button type="button" class="desk-ghost-btn" id="btn-gen-map-force">仍要展开简图</button>' +
        '</div>' + renderLocalHeadingsFallback();
      bindMapButtons();
      return;
    }

    const glossary = (RD.companion && RD.companion.buildUnifiedGlossary)
      ? RD.companion.buildUnifiedGlossary(data, companionDoc)
      : (cmap.terms || []).map((t) => ({ term: t.term, def: t.definition, group: 'background', blocks: t.source_block ? [t.source_block] : [] }));

    let html =
      '<div class="spine-map-bar">' +
        '<span class="spine-map-stat">' +
          RD.fmt((cmap.sections || []).length) + ' 节 · ' +
          RD.fmt(glossary.length) + ' 术语' +
          (cmap.stale ? ' · 原文已变' : '') +
        '</span>' +
        '<button type="button" class="spine-text-btn" id="btn-gen-map-force" title="忽略缓存重新生成">↻ 更新</button>' +
      '</div>';

    if (spineTab === 'map') {
      const sections = cmap.sections || [];
      html += sections.length
        ? '<nav class="sec-nav-list" aria-label="本章小节">' + sections.map((sec, idx) => {
            const target = (sec.block_ids || [])[0] || '';
            const num = String(idx + 1).padStart(2, '0');
            return (
              '<button type="button" class="sec-nav-item" data-jump="' + RD.esc(target) + '" data-sec-idx="' + idx + '">' +
                '<span class="sec-nav-num">' + num + '</span>' +
                '<span class="sec-nav-title">' + RD.esc(sec.title || ('第 ' + (idx + 1) + ' 节')) + '</span>' +
              '</button>'
            );
          }).join('') + '</nav>'
        : '<div class="spine-muted-empty">本章暂无小节划分。</div>';
    } else if (spineTab === 'terms') {
      const concepts = glossary.filter((t) => t.group === 'concept');
      const backgrounds = glossary.filter((t) => t.group !== 'concept');
      const renderGroup = (title, items, badgeLabel, badgeCls) => {
        if (!items.length) return '';
        return (
          '<div class="glossary-group">' +
            '<div class="glossary-group-lbl"><span>' + RD.esc(title) + '</span><span class="glossary-group-cnt">' + items.length + '</span></div>' +
            '<div class="glossary-cards">' + items.map((t) => {
              const isFocus = focusedGlossaryTerm && focusedGlossaryTerm === t.term;
              const pills = (t.blocks || []).slice(0, 3).map((b, i) => {
                const m = companionMeta[b];
                const tip = m && m.section ? ('§ ' + m.section + ' · 全文 ' + m.pct + '%') : ('定位第 ' + (i + 1) + ' 处');
                return '<button type="button" class="blk-anchor" data-jump="' + RD.esc(b) + '" title="' + RD.esc(tip) + '">' + (i + 1) + '</button>';
              }).join('');
              return (
                '<div class="glossary-card' + (isFocus ? ' is-focused' : '') + '" data-glossary-term="' + RD.esc(t.term) + '">' +
                  '<div class="glossary-card-head">' +
                    '<b>' + RD.esc(t.term) + '</b>' +
                    '<span class="cp-badge ' + badgeCls + '">' + RD.esc(badgeLabel) + '</span>' +
                  '</div>' +
                  (t.def ? '<p class="glossary-card-def">' + RD.esc(t.def) + '</p>' : '') +
                  (pills ? '<div class="glossary-card-foot">' + pills + '</div>' : '') +
                '</div>'
              );
            }).join('') + '</div>' +
          '</div>'
        );
      };
      html += (concepts.length || backgrounds.length)
        ? renderGroup('作者核心概念', concepts, '核心概念', 'cp-badge-primary') +
          renderGroup('背景词与典故', backgrounds, '正文标线', 'cp-badge-context')
        : '<div class="spine-muted-empty">本章未提取出术语。</div>';
    }
    box.innerHTML = html;
    bindMapButtons();
  }

  function renderTocDrawer() {
    const box = RD.mount('toc-drawer');
    if (!box) return;
    if (!bookChapters.length) {
      box.innerHTML = '<div class="spine-muted-empty">暂无章节目录</div>';
      return;
    }
    const curNum = Number(data && data.chapter && data.chapter.n);
    const subEl = RD.mount('spine-book-sub');
    if (subEl && data && data.book) {
      const curIdx = bookChapters.findIndex((c) => Number(c.n) === curNum);
      const posTxt = curIdx >= 0 ? ('第 ' + (curIdx + 1) + ' / ' + bookChapters.length + ' 章') : (bookChapters.length + ' 章');
      const author = data.book.author_display || data.book.author || '';
      subEl.textContent = (author ? author + ' · ' : '') + posTxt;
    }
    const renderTocItem = (c) => {
      const active = Number(c.n) === curNum;
      const isRead = Boolean(c.is_read);
      const titleTxt = displayTocTitle(c);
      const hasZh = Boolean(c.has_zh_hans || c.zh_hans_status === 'ready');
      const marks = (isRead ? '<i class="toc-dot read" title="已读"></i>' : '') +
        (hasZh ? '<span class="toc-zh-badge" title="已有简体版">简</span>' : '') +
        (c.has_map ? '<i class="toc-dot map" title="已建导图"></i>' : '') +
        (c.note_count ? '<i class="toc-dot pin" title="' + c.note_count + ' 条旁批"></i>' : '');
      return (
        '<a class="toc-item' + (active ? ' active' : '') + (isRead ? ' is-read' : '') + '" href="' + RD.chapterHref(UID, c.n) + '"' +
        (active ? ' aria-current="page"' : '') + '>' +
          '<span class="toc-n">' + RD.esc(String(c.n).padStart(2, '0')) + '</span>' +
          '<span class="toc-t">' + RD.esc(titleTxt) + '</span>' +
          (marks ? '<span class="toc-marks">' + marks + '</span>' : '') +
        '</a>'
      );
    };
    const mainChapters = bookChapters.filter((c) => c.chapter_role !== 'front_back');
    const frontBackChapters = bookChapters.filter((c) => c.chapter_role === 'front_back');
    const openFrontBack = frontBackChapters.some((c) => Number(c.n) === curNum);
    let tocHtml = '<div class="toc-list">' + mainChapters.map(renderTocItem).join('');
    if (frontBackChapters.length) {
      tocHtml += '<details class="toc-fold-group"' + (openFrontBack ? ' open' : '') + '>' +
        '<summary class="toc-fold-summary">前置 / 后置页（' + frontBackChapters.length + '）</summary>' +
        '<div class="toc-fold-body">' + frontBackChapters.map(renderTocItem).join('') + '</div>' +
        '</details>';
    }
    tocHtml += '</div>';
    box.innerHTML = tocHtml;
    const actEl = box.querySelector('.toc-item.active');
    if (actEl && spineTab === 'toc') {
      actEl.scrollIntoView({ block: 'center' });
    }
  }

  function renderChapterPager() {
    const pager = RD.mount('chapter-pager');
    if (!pager || !bookChapters.length) return;
    const curNum = Number(data && data.chapter && data.chapter.n);
    const idx = bookChapters.findIndex((c) => Number(c.n) === curNum);
    if (idx < 0) return;
    const prev = idx > 0 ? bookChapters[idx - 1] : null;
    const next = idx < bookChapters.length - 1 ? bookChapters[idx + 1] : null;

    const isLast = idx === bookChapters.length - 1;
    let finishHtml = '';
    if (isLast) {
      const finished = isBookFinished();
      const finishedDate = formatYmd(bookProgress && bookProgress.finished_at);
      finishHtml = finished
        ? '<div class="ch-finish-card is-finished">' +
            '<div class="ch-finish-copy">' +
              '<strong class="ch-finish-title">✓ 本书已读完' + (finishedDate ? ' · ' + RD.esc(finishedDate) : '') + '</strong>' +
              '<span class="ch-finish-sub">已收录进「阅读历程」，随时可以重读或改回在读。</span>' +
            '</div>' +
            '<button type="button" class="btn btn-ghost" id="btn-ch-finish">改回在读</button>' +
          '</div>'
        : '<div class="ch-finish-card">' +
            '<div class="ch-finish-copy">' +
              '<strong class="ch-finish-title">已读到全书最后一章</strong>' +
              '<span class="ch-finish-sub">标为已读完后，将收录进「阅读历程」并更新书架状态。</span>' +
            '</div>' +
            '<button type="button" class="btn btn-primary" id="btn-ch-finish">标为已读完</button>' +
          '</div>';
    }

    pager.innerHTML =
      finishHtml +
      '<div class="ch-pager-grid">' +
        (prev
          ? '<a class="ch-pager-card prev" href="' + RD.chapterHref(UID, prev.n) + '">' +
              '<span class="ch-pager-dir">← 上一章</span>' +
              '<strong>' + RD.esc(displayTocTitle(prev)) + '</strong>' +
            '</a>'
          : '<div class="ch-pager-card empty-slot"></div>') +
        '<a class="ch-pager-mid" href="' + RD.bookHref(UID) + '">全部章目（' + bookChapters.length + '）</a>' +
        (next
          ? '<a class="ch-pager-card next" href="' + RD.chapterHref(UID, next.n) + '">' +
              '<span class="ch-pager-dir">下一章 →</span>' +
              '<strong>' + RD.esc(displayTocTitle(next)) + '</strong>' +
            '</a>'
          : '<div class="ch-pager-card empty-slot"></div>') +
      '</div>';

    const finishBtn = RD.mount('btn-ch-finish');
    if (finishBtn) finishBtn.addEventListener('click', toggleBookFinished);
  }

  function bindMapButtons() {
    const genBtn = RD.mount('btn-gen-map');
    if (genBtn) genBtn.addEventListener('click', () => requestChapterMap(false));
    const forceBtn = RD.mount('btn-gen-map-force');
    if (forceBtn) forceBtn.addEventListener('click', () => requestChapterMap(true));
    const cancelBtn = RD.mount('btn-cancel-map');
    if (cancelBtn) {
      cancelBtn.addEventListener('click', () => {
        if (mapAbortCtrl) mapAbortCtrl.abort();
      });
    }
    const drawer = RD.mount('map-drawer');
    if (!drawer) return;
    drawer.querySelectorAll('[data-jump]').forEach((el) => {
      el.addEventListener('click', () => {
        const bid = el.getAttribute('data-jump');
        if (bid) {
          focusBlock(bid);
          if (window.innerWidth <= 1180) setSpineOpen(false);
        }
      });
    });
  }

  function stopMapTimer() {
    if (mapTimer) {
      clearInterval(mapTimer);
      mapTimer = 0;
    }
  }

  async function requestChapterMap(force) {
    if (mapLoading) return;
    const settings = RD.modelSettings();
    mapLoading = true;
    mapError = '';
    mapStartedAt = Date.now();
    mapAbortCtrl = new AbortController();
    syncMapTabLabel();
    renderMapDrawer();
    stopMapTimer();
    mapTimer = setInterval(() => {
      const el = RD.mount('map-elapsed');
      if (el) el.textContent = mapElapsedText();
    }, 1000);

    try {
      const res = await RD.api('/api/chapter-map/' + encodeURIComponent(UID) + '/' + encodeURIComponent(N), {
        method: 'POST',
        signal: mapAbortCtrl.signal,
        body: { force: Boolean(force), model: settings.model, effort: settings.effort },
      });
      mapLoading = false;
      mapAbortCtrl = null;
      stopMapTimer();
      data.chapter_map = res;

      const curNum = Number(data && data.chapter && data.chapter.n);
      const tocEntry = bookChapters.find((c) => Number(c.n) === curNum);
      if (tocEntry && res.supported !== false) tocEntry.has_map = true;

      syncMapTabLabel();
      syncBlockLookup();
      renderMapDrawer();
      mountCompanion();
      renderTocDrawer();
      if (res.supported === false) {
        RD.toast(res.reason || '篇幅较短，建议直读原文');
      } else if (spineTab === 'toc') {
        RD.toast('本章小节已就绪，点击左侧「本章小节」查看');
      } else {
        RD.toast('知识地图已就绪');
      }
    } catch (err) {
      mapLoading = false;
      mapAbortCtrl = null;
      stopMapTimer();
      syncMapTabLabel();
      if (err && err.name === 'AbortError') {
        RD.toast('已取消生成知识地图');
      } else {
        mapError = (err && err.message) || '知识地图生成失败';
        RD.toast(mapError, true);
      }
      renderMapDrawer();
    }
  }

  function renderSelectionBarButtons() {
    const bar = RD.mount('selection-bar');
    const toolbar = (data && data.toolbar) || [
      { action: 'explain', label: '说透这句' },
      { action: 'translate', label: '词义/译注' },
      { action: 'critique', label: '拆解前提' },
      { action: 'ask', label: '问这段' },
    ];
    const localTools = toolbar.filter((item) => item.action !== 'diagram');
    const commonRow =
      '<div class="selection-bar-row">' +
        localTools.map((item) =>
          '<button type="button" data-action="' + RD.esc(item.action) + '">' + RD.esc(item.label) + '</button>'
        ).join('') +
        '<span class="selection-bar-sep" aria-hidden="true"></span>' +
        '<button type="button" data-action="search-related" title="在本地书库其他书中检索相关论述">他书提及 ↗</button>' +
      '</div>';
    const queryRow =
      '<form class="selection-bar-query" hidden>' +
        '<input type="text" class="selection-bar-input" placeholder="输入检索词…" aria-label="他书检索词" />' +
        '<button type="submit" class="selection-bar-go">检索 ↗</button>' +
        '<button type="button" class="selection-bar-cancel" aria-label="取消">取消</button>' +
      '</form>';

    bar.innerHTML = commonRow + queryRow;
  }

  function seedRelatedQuery(text) {
    const clean = String(text || '').replace(/^[#>\-\*\s]+/, '').replace(/\s+/g, ' ').trim();
    if (clean.length <= 32) return clean;
    const cut = clean.slice(0, 32);
    const punct = Math.max(cut.lastIndexOf('。'), cut.lastIndexOf('，'), cut.lastIndexOf('；'), cut.lastIndexOf(' '));
    return (punct >= 8 ? cut.slice(0, punct) : cut).trim();
  }

  function openRelatedSearch(queryText) {
    const probe = clipSearchProbe(queryText);
    if (!probe) {
      RD.toast('请先输入或选中有效检索词', true);
      return;
    }
    const firstBid = (currentSelection.block_ids || [])[0] || '';
    const blk = ((data && data.blocks) || []).find((b) => b.id === firstBid);
    const srcPath = (blk && blk.source_file) ? ('books/' + UID + '/md/' + blk.source_file) : '';
    const srcLine = (blk && blk.start_line) ? blk.start_line : 0;
    window.open(buildRelatedHref(probe, srcPath, srcLine), '_blank', 'noopener');
    hideSelectionBar();
  }

  function currentViewportBlockId() {
    const reader = RD.mount('reader-body');
    if (!reader) return '';
    const mid = window.innerHeight * 0.34;
    const allBlks = reader.querySelectorAll('.reader-block[data-block]');
    let curBid = '';
    for (const blk of allBlks) {
      if (blk.getBoundingClientRect().top <= mid) curBid = blk.getAttribute('data-block') || '';
    }
    return curBid;
  }

  function setDrawerOpen(open) {
    drawerOpen = Boolean(open);
    const drawer = RD.mount('assist-drawer');
    const grid = RD.mount('wb-grid');
    const btn = RD.mount('btn-drawer');
    const topBtn = RD.mount('btn-drawer-top');
    const reopenBtn = RD.mount('btn-drawer-reopen');
    const fabBtn = RD.mount('btn-drawer-fab');
    if (drawer) drawer.hidden = !drawerOpen;
    if (grid) grid.classList.toggle('has-drawer', drawerOpen);
    if (btn) btn.setAttribute('aria-pressed', String(drawerOpen));
    if (topBtn) topBtn.setAttribute('aria-pressed', String(drawerOpen));
    if (reopenBtn) reopenBtn.hidden = drawerOpen;
    if (fabBtn) {
      fabBtn.hidden = drawerOpen;
      if (!drawerOpen) fabBtn.classList.toggle('is-revealed', fabVisible);
    }
    syncBackdrop();
  }

  function setSpineOpen(open) {
    showSpine = Boolean(open);
    const grid = RD.mount('wb-grid');
    const btn = RD.mount('btn-spine');
    if (grid) grid.classList.toggle('hide-spine', !showSpine);
    if (btn) btn.setAttribute('aria-pressed', String(showSpine));
    syncBackdrop();
  }

  function toggleFocusMode() {
    const isFocused = !showSpine && !drawerOpen;
    if (isFocused) {
      setSpineOpen(window.innerWidth >= 1180);
      setDrawerOpen(window.innerWidth >= 960);
    } else {
      setSpineOpen(false);
      setDrawerOpen(false);
    }
    const focused = !showSpine && !drawerOpen;
    const fBtn = RD.mount('btn-focus-mode');
    if (fBtn) {
      fBtn.setAttribute('aria-pressed', String(focused));
      fBtn.textContent = focused ? '退出专注模式（恢复双栏）' : '专注阅读（隐藏左右栏）';
    }
  }

  function setSpineTab(tab) {
    spineTab = tab;
    showMap = tab === 'map';
    showTerms = tab === 'terms';
    const bMap = RD.mount('btn-map');
    const bTerms = RD.mount('btn-terms');
    const bToc = RD.mount('btn-toc');
    if (bMap) bMap.setAttribute('aria-pressed', String(tab === 'map'));
    if (bTerms) bTerms.setAttribute('aria-pressed', String(tab === 'terms'));
    if (bToc) bToc.setAttribute('aria-pressed', String(tab === 'toc'));
    renderMapDrawer();
    if (tab === 'toc') renderTocDrawer();
  }

  function highlightActiveTool() {
    syncToolButtons();
  }

  function clearQuoteHighlight() {
    if (activeQuoteCleanup) {
      activeQuoteCleanup();
      activeQuoteCleanup = null;
    }
  }

  function highlightQuoteInBlock(el, quoteText) {
    clearQuoteHighlight();
    if (!el || !quoteText) return;
    const needle = String(quoteText).trim();
    if (needle.length < 2) return;
    const walker = document.createTreeWalker(el, NodeFilter.SHOW_TEXT);
    const nodes = [];
    let cur;
    while ((cur = walker.nextNode())) {
      if (cur.nodeValue && cur.nodeValue.includes(needle)) nodes.push(cur);
    }
    if (!nodes.length) return;
    const targetNode = nodes[0];
    const idx = targetNode.nodeValue.indexOf(needle);
    if (idx < 0) return;
    const range = document.createRange();
    range.setStart(targetNode, idx);
    range.setEnd(targetNode, idx + needle.length);
    const mark = document.createElement('mark');
    mark.className = 'cp-quote-hit';
    try {
      range.surroundContents(mark);
    } catch (e) {
      return;
    }
    const remove = () => {
      if (mark.parentNode) {
        mark.replaceWith(document.createTextNode(mark.textContent || ''));
        el.normalize();
      }
    };
    const timer = setTimeout(remove, 6000);
    activeQuoteCleanup = () => {
      clearTimeout(timer);
      remove();
    };
  }

  function focusBlock(bid, instant, quoteText) {
    const el = document.getElementById('blk-' + bid);
    if (!el) return;
    el.scrollIntoView({ behavior: instant ? 'auto' : 'smooth', block: 'center' });
    el.classList.add('flash');
    setTimeout(() => el.classList.remove('flash'), 2000);
    if (quoteText) highlightQuoteInBlock(el, quoteText);
  }

  function syncBlockLookup() {
    if (!data) return;
    if (RD.companion && RD.companion.buildBlockMetaMap) {
      companionMeta = RD.companion.buildBlockMetaMap(data);
    }
    if (RD.diagrams && RD.diagrams.setBlockLookup) {
      RD.diagrams.setBlockLookup((bid) => companionMeta[bid] || null);
    }
  }

  function stopCompanionTimer() {
    if (companionTimer) {
      clearInterval(companionTimer);
      companionTimer = 0;
    }
  }

  function companionElapsedText() {
    const secs = Math.max(0, Math.floor((Date.now() - companionStartedAt) / 1000));
    return secs > 0 ? ('已用时 ' + secs + ' 秒') : '正在请求模型…';
  }

  async function requestCompanion(force) {
    if (companionLoading) return;
    const settings = RD.modelSettings();
    companionLoading = true;
    companionError = '';
    companionStartedAt = Date.now();
    companionAbortCtrl = new AbortController();
    mountCompanion(undefined, true);
    stopCompanionTimer();
    companionTimer = setInterval(() => {
      const el = RD.mount('cp-gen-elapsed');
      if (el) el.textContent = companionElapsedText();
    }, 1000);

    try {
      const prof = activeProfile();
      const res = await RD.api('/api/chapter-companion/' + encodeURIComponent(UID) + '/' + encodeURIComponent(N), {
        method: 'POST',
        signal: companionAbortCtrl.signal,
        body: {
          force: Boolean(force),
          model: settings.model,
          effort: settings.effort || 'medium',
          read_type: prof.read_type || '',
          sub_kind: prof.sub_kind || '',
        },
      });
      companionLoading = false;
      companionAbortCtrl = null;
      stopCompanionTimer();
      companionDoc = res;
      if (zhDoc && zhDoc.companion_needs_refresh) {
        zhDoc.companion_needs_refresh = false;
        renderCompanionZhRefreshBanner();
      }
      syncBlockLookup();
      mountCompanion(undefined, true);
      renderMapDrawer();
      RD.toast(res.cached ? '已加载缓存的三态伴读' : '三态伴读已生成');
    } catch (err) {
      companionLoading = false;
      companionAbortCtrl = null;
      stopCompanionTimer();
      if (err && err.name === 'AbortError') {
        companionError = '';
        RD.toast('已取消生成三态伴读');
      } else {
        companionError = (err && err.message) || '生成失败，请稍后重试';
        RD.toast(companionError, true);
      }
      mountCompanion(undefined, true);
    }
  }

  function mountCompanion(initialStage, preserveStage) {
    const host = RD.mount('companion-host');
    if (!host || !RD.companion || !data) return;
    const prevTabEl = preserveStage ? host.querySelector('.cp-tab[aria-selected="true"]') : null;
    const prevStage = prevTabEl ? prevTabEl.getAttribute('data-cp-tab') : '';
    host.hidden = false;
    const emptyEl = RD.mount('drawer-empty');
    if (emptyEl) emptyEl.hidden = true;
    const stage = initialStage || prevStage || (window.scrollY > 360 || (location.hash || '').startsWith('#blk-') ? 'during' : 'pre');
    const prof = activeProfile();
    companionCtrl = RD.companion.createController({
      container: host,
      chapterData: data,
      companion: companionDoc,
      initialStage: stage,
      postTools: Array.isArray(prof.post_tools) ? prof.post_tools : [],
      profileLabels: {
        debunked_label: prof.debunked_label || '',
        debunked_badge: prof.debunked_badge || '',
        uncertain_label: prof.uncertain_label || '',
        tensions_label: Object.prototype.hasOwnProperty.call(prof, 'tensions_label') ? prof.tensions_label : '核心张力',
        people_label: prof.people_label || '出场人物',
        term_badge: prof.term_badge || '背景与术语',
        questions_badge: prof.questions_badge || '先想再读',
        show_core_thesis: Boolean(prof.show_core_thesis),
        show_evidence_note: Boolean(prof.show_evidence_note),
        core_thesis_label: prof.core_thesis_label || '核心论点',
        evidence_note_label: prof.evidence_note_label || '证据与方法',
        evidence_method_label: prof.evidence_method_label || '主要证据与方法',
        evidence_limits_label: prof.evidence_limits_label || '识别与样本局限',
      },
      genState: {
        loading: companionLoading,
        elapsedText: companionLoading ? companionElapsedText() : '',
        error: companionError,
      },
      onGenerate: (force) => requestCompanion(force),
      onCancelGenerate: () => {
        if (companionAbortCtrl) companionAbortCtrl.abort();
      },
      onJump: (bid, quoteText) => focusBlock(bid, false, quoteText),
      onOpenDrawer: () => setDrawerOpen(true),
      onRunPostTool: (tool) => {
        setDrawerOpen(true);
        if (tool.kind === 'diagram') {
          runAssist('diagram', '', tool.key, 'chapter', false);
        } else {
          runAssist(tool.key, '', '', 'chapter', false);
        }
      },
      onFocusGlossaryTerm: (term) => {
        focusedGlossaryTerm = term || '';
        if (window.innerWidth <= 920 && drawerOpen) setDrawerOpen(false);
        setSpineOpen(true);
        setSpineTab('terms');
        setTimeout(() => {
          const card = Array.from(document.querySelectorAll('.glossary-card')).find(
            (el) => el.getAttribute('data-glossary-term') === term
          );
          if (card) card.scrollIntoView({ behavior: 'smooth', block: 'center' });
        }, 220);
      },
      getReaderRoot: () => RD.mount('reader-body'),
    });
    if (companionCtrl.applyInlineMarks) companionCtrl.applyInlineMarks();
  }

  function returnToCompanion() {
    const host = RD.mount('companion-host');
    if (host) host.hidden = false;
    const bar = RD.mount('drawer-scope-bar');
    if (bar) bar.hidden = true;
    const qEl = RD.mount('drawer-quote');
    if (qEl) { qEl.hidden = true; qEl.textContent = ''; }
    const dEl = RD.mount('drawer-diagram');
    if (dEl) dEl.innerHTML = '';
    const aEl = RD.mount('drawer-answer');
    if (aEl) aEl.innerHTML = '';
    const mEl = RD.mount('drawer-meta');
    if (mEl) mEl.textContent = '';
    RD.mount('drawer-title').textContent = '伴读';
    RD.mount('btn-pin').disabled = true;
    if (!companionCtrl) mountCompanion('during');
  }

  function renderFootnoteReturnBar() {
    const bar = RD.mount('fn-return-bar');
    if (!bar) return;
    if (!footnoteReturn) {
      bar.hidden = true;
      bar.innerHTML = '';
      return;
    }
    bar.hidden = false;
    bar.innerHTML =
      '<span class="fn-ret-label">正在查看注 <b>[' + RD.esc(footnoteReturn.marker || '') + ']</b></span>' +
      '<button type="button" class="fn-ret-btn" id="btn-fn-return">↩ 返回正文</button>' +
      '<button type="button" class="fn-ret-close" id="btn-fn-return-close" aria-label="关闭返回条" title="关闭">×</button>';
  }

  function hideFootnoteTip() {
    const pop = RD.mount('fn-tip-popover');
    if (!pop) return;
    closePopoverSafe(pop);
  }

  function clearActiveFootnoteDef() {
    const reader = RD.mount('reader-body');
    if (reader) reader.querySelectorAll('.reader-block.fn-active-def').forEach((n) => n.classList.remove('fn-active-def'));
  }

  function jumpToFootnote(refBtn) {
    hideFootnoteTip();
    const refId = refBtn.getAttribute('data-fn-ref') || '';
    const marker = refBtn.getAttribute('data-fn-marker') || '';
    const targetBid = refBtn.getAttribute('data-fn-target') || '';
    const sourceBlk = refBtn.closest('.reader-block[data-block]');
    const sourceBid = sourceBlk ? sourceBlk.getAttribute('data-block') : '';
    if (!targetBid) {
      showFootnoteTip(refBtn);
      return;
    }
    clearActiveFootnoteDef();
    const targetEl = document.getElementById('blk-' + targetBid);
    if (targetEl) targetEl.classList.add('fn-active-def');
    footnoteReturn = { refId, sourceBlockId: sourceBid, targetBlockId: targetBid, marker };
    renderFootnoteReturnBar();
    focusBlock(targetBid);
  }

  function returnFromFootnote(defBlockId) {
    let refEl = null;
    let blkEl = null;
    if (footnoteReturn && (!defBlockId || footnoteReturn.targetBlockId === defBlockId)) {
      refEl = footnoteReturn.refId ? document.getElementById(footnoteReturn.refId) : null;
      blkEl = footnoteReturn.sourceBlockId ? document.getElementById('blk-' + footnoteReturn.sourceBlockId) : null;
    } else if (defBlockId) {
      const reader = RD.mount('reader-body');
      if (reader) {
        refEl = Array.from(reader.querySelectorAll('.fn-ref[data-fn-target]'))
          .find((el) => el.getAttribute('data-fn-target') === defBlockId) || null;
      }
      const defEl = document.getElementById('blk-' + defBlockId);
      const backBtn = defEl ? defEl.querySelector('[data-fn-back-block]') : null;
      const fallbackBid = backBtn ? backBtn.getAttribute('data-fn-back-block') : '';
      blkEl = (refEl && refEl.closest('.reader-block')) || (fallbackBid ? document.getElementById('blk-' + fallbackBid) : null);
    }
    const scrollTarget = refEl || blkEl;
    if (scrollTarget) {
      scrollTarget.scrollIntoView({ behavior: 'smooth', block: 'center' });
    }
    if (blkEl) {
      blkEl.classList.add('flash');
      setTimeout(() => blkEl.classList.remove('flash'), 2000);
    }
    if (refEl) {
      refEl.classList.add('fn-return-flash');
      setTimeout(() => refEl.classList.remove('fn-return-flash'), 2200);
    }
    clearActiveFootnoteDef();
    footnoteReturn = null;
    renderFootnoteReturnBar();
  }

  function showFootnoteTip(refBtn) {
    const pop = RD.mount('fn-tip-popover');
    if (!pop) return;
    lastFnTrigger = refBtn;
    const marker = refBtn.getAttribute('data-fn-marker') || '';
    const status = refBtn.getAttribute('data-fn-status') || 'unresolved';
    const targetFile = refBtn.getAttribute('data-fn-target-file') || '';
    const targetChN = refBtn.getAttribute('data-fn-target-ch-n') || '';
    const targetChTitle = refBtn.getAttribute('data-fn-target-ch-title') || '';
    const targetBlock = refBtn.getAttribute('data-fn-target-block') || '';
    const preview = refBtn.getAttribute('data-fn-preview') || '';
    const noteChapters = (data && data.footnotes && data.footnotes.note_chapters) || [];
    const previewHtml = preview
      ? '<p class="fn-tip-preview">' + RD.esc(preview) + '</p>'
      : '';

    let bodyHtml = '';
    let actionsHtml = '';
    if (status === 'external_chapter' && targetChN) {
      bodyHtml = previewHtml + '<p>该条注释位于本书另一章节「第 ' + RD.esc(targetChN) + ' 章 · ' + RD.esc(targetChTitle || '注释') + '」。</p>';
      const href = buildExternalFootnoteHref(targetChN, targetBlock, marker);
      const label = targetBlock
        ? ('新标签直达注 [' + marker + '] ↗')
        : ('打开第 ' + targetChN + ' 章 · ' + (targetChTitle || '注释') + ' ↗');
      actionsHtml = '<a class="fn-tip-link" href="' + href + '" target="_blank" rel="noopener">' + RD.esc(label) + '</a>';
    } else if (status === 'external_candidate' && (noteChapters.length || (targetChN && targetBlock))) {
      if (targetChN && targetBlock) {
        bodyHtml = previewHtml + '<p>正文与注释分属不同文件，已在「第 ' + RD.esc(targetChN) + ' 章 · ' + RD.esc(targetChTitle || '注释') + '」中定位到对应注文：</p>';
        const href = buildExternalFootnoteHref(targetChN, targetBlock, marker);
        actionsHtml =
          '<a class="fn-tip-link" href="' + href + '" target="_blank" rel="noopener">' +
            RD.esc('新标签直达注 [' + marker + ']（第 ' + targetChN + ' 章）↗') +
          '</a>';
      } else {
        bodyHtml = previewHtml + '<p>当前章节未包含该条注文，正文与注释可能分属两个文件。可在以下注释章节中查看：</p>';
        actionsHtml = noteChapters.slice(0, 3).map((ch) =>
          '<a class="fn-tip-link" href="' + RD.chapterHref(UID, ch.n) + '" target="_blank" rel="noopener">' +
            '查看第 ' + RD.esc(ch.n) + ' 章 · ' + RD.esc(ch.title) + ' ↗' +
          '</a>'
        ).join('');
      }
    } else {
      bodyHtml =
        previewHtml +
        '<p>当前章节末尾未找到对应注释，正文与注释可能分属不同文件（例如汇总在后续小节末尾或全书注释页），或原书转档时未保留。</p>' +
        (targetFile ? '<p class="fn-tip-meta">原链接指向：<code>' + RD.esc(targetFile) + '</code></p>' : '');
      actionsHtml = '<button type="button" class="fn-tip-toc" data-fn-open-toc>查看全书目录</button>';
    }

    pop.innerHTML =
      '<div class="fn-tip-head">' +
        '<strong>注 [' + RD.esc(marker) + '] 不在本章中</strong>' +
        '<button type="button" class="fn-tip-close" id="btn-fn-tip-close" aria-label="关闭提示">×</button>' +
      '</div>' +
      '<div class="fn-tip-body">' + bodyHtml + '</div>' +
      '<div class="fn-tip-actions">' + actionsHtml + '</div>';

    openPopoverSafe(pop);
    const rect = refBtn.getBoundingClientRect();
    const popW = pop.offsetWidth || 320;
    const popH = pop.offsetHeight || 130;
    const left = Math.min(window.innerWidth - popW - 12, Math.max(12, rect.left + rect.width / 2 - popW / 2));
    const spaceBelow = window.innerHeight - rect.bottom;
    const top = spaceBelow >= popH + 16 ? (rect.bottom + 8) : Math.max(64, rect.top - popH - 8);
    pop.style.left = left + 'px';
    pop.style.top = top + 'px';
  }

  function jumpToHash(initial) {
    const h = (location.hash || '').replace(/^#/, '');
    if (!h.startsWith('blk-')) return;
    const bid = h.slice(4);
    const blocks = (data && data.blocks) || [];
    const idx = blocks.findIndex((b) => b.id === bid);
    const targetEl = document.getElementById('blk-' + bid);
    if (arrival.from === 'footnote' && !arrival.dismissed && targetEl) {
      clearActiveFootnoteDef();
      targetEl.classList.add('fn-active-def');
    }
    if (arrivalActive() && idx >= 0 && idx <= 1) {
      window.scrollTo({ top: 0, behavior: initial ? 'auto' : 'smooth' });
      if (targetEl) {
        targetEl.classList.add('flash');
        setTimeout(() => targetEl.classList.remove('flash'), 2000);
      }
      return;
    }
    focusBlock(bid, Boolean(initial));
  }

  function updateScrollProgress() {
    scrollRaf = 0;
    if (!window.CSS?.supports?.('animation-timeline', 'scroll()')) {
      const bar = RD.mount('reading-progress-bar');
      if (bar) {
        const doc = document.documentElement;
        const max = Math.max(1, doc.scrollHeight - window.innerHeight);
        const ratio = Math.min(1, Math.max(0, window.scrollY / max));
        bar.style.transform = 'scaleX(' + ratio.toFixed(4) + ')';
      }
    }
    const curScrollY = window.scrollY || 0;
    const scrollDelta = curScrollY - lastScrollY;
    const fabBtn = RD.mount('btn-drawer-fab');
    if (fabBtn && !drawerOpen) {
      if (curScrollY <= 240 || scrollDelta < -6) fabVisible = true;
      else if (scrollDelta > 6) fabVisible = false;
      fabBtn.classList.toggle('is-revealed', fabVisible);
    }
    lastScrollY = curScrollY;
    const mid = window.innerHeight * 0.34;
    let curViewportBid = '';
    const readerForScroll = RD.mount('reader-body');
    if (readerForScroll) {
      const allBlks = readerForScroll.querySelectorAll('.reader-block[data-block]');
      for (const blk of allBlks) {
        if (blk.getBoundingClientRect().top <= mid) curViewportBid = blk.getAttribute('data-block') || '';
      }
      if (companionCtrl && curViewportBid) companionCtrl.onActiveBlock(curViewportBid);
      if (curViewportBid && data && (data.blocks || []).length) {
        scheduleProgressSync(curViewportBid);
      }
    }
    const mapBox = RD.mount('map-drawer');
    if (!mapBox || mapBox.hidden) return;
    const secItems = mapBox.querySelectorAll('.sec-nav-item[data-sec-idx]');
    if (secItems.length && data && data.chapter_map && Array.isArray(data.chapter_map.sections)) {
      const secs = data.chapter_map.sections;
      let activeIdx = -1;
      for (let i = 0; i < secs.length; i++) {
        if (Array.isArray(secs[i].block_ids) && secs[i].block_ids.includes(curViewportBid)) {
          activeIdx = i;
          break;
        }
      }
      if (activeIdx < 0 && curViewportBid) {
        // Fallback: highlight last section whose first block is above viewport midline
        secItems.forEach((btn, i) => {
          const bid = btn.getAttribute('data-jump');
          const blk = bid ? document.getElementById('blk-' + bid) : null;
          if (blk && blk.getBoundingClientRect().top <= mid) activeIdx = i;
        });
      }
      secItems.forEach((btn, i) => {
        btn.classList.toggle('is-reading', i === activeIdx);
      });
      return;
    }
    const leaves = mapBox.querySelectorAll('.tree-leaf[data-jump]');
    if (!leaves.length) return;
    let activeBid = '';
    for (const leaf of leaves) {
      const bid = leaf.getAttribute('data-jump');
      const blk = bid ? document.getElementById('blk-' + bid) : null;
      if (!blk) continue;
      if (blk.getBoundingClientRect().top <= mid) activeBid = bid;
    }
    leaves.forEach((leaf) => {
      leaf.classList.toggle('is-reading', Boolean(activeBid && leaf.getAttribute('data-jump') === activeBid));
    });
  }

  function blockOfNode(node) {
    const el = node && (node.nodeType === 1 ? node : node.parentElement);
    return el ? el.closest('.reader-block[data-block]') : null;
  }

  function captureSelection() {
    const sel = window.getSelection();
    if (!sel || sel.isCollapsed) return null;
    const text = sel.toString().trim();
    if (!text) return null;
    const reader = RD.mount('reader-body');
    if (!reader) return null;
    const range = sel.getRangeAt(0);
    const startBlk = blockOfNode(range.startContainer);
    const endBlk = blockOfNode(range.endContainer);
    if (!startBlk && !endBlk) return null;
    const all = Array.from(reader.querySelectorAll('.reader-block[data-block]'));
    const i1 = startBlk ? all.indexOf(startBlk) : 0;
    const i2 = endBlk ? all.indexOf(endBlk) : i1;
    const lo = Math.min(i1, i2);
    const hi = Math.max(i1, i2);
    const ids = all.slice(lo, hi + 1).map((el) => el.getAttribute('data-block')).filter(Boolean);
    const rect = range.getBoundingClientRect();
    return { block_ids: ids, text, rect };
  }

  function positionSelectionBar(rect) {
    const bar = RD.mount('selection-bar');
    // 预渲染隐藏靠 .selection-bar { display: none }，不靠 [hidden]；
    // [hidden] { display: none !important } 会压过 .selection-bar.show，必须显式清掉。
    bar.hidden = false;
    bar.classList.add('show');
    const barH = bar.offsetHeight || 72;
    const barW = bar.offsetWidth || 380;
    const top = rect.top > barH + 72 ? (rect.top - barH - 10) : Math.min(window.innerHeight - barH - 12, rect.bottom + 10);
    const left = Math.min(window.innerWidth - barW - 14, Math.max(12, rect.left + (rect.width - barW) / 2));
    bar.style.top = Math.max(58, top) + 'px';
    bar.style.left = left + 'px';
  }

  function hideSelectionBar() {
    const bar = RD.mount('selection-bar');
    bar.classList.remove('show');
    bar.hidden = true;
    const qForm = bar.querySelector('.selection-bar-query');
    if (qForm) qForm.hidden = true;
  }

  function bindEvents() {
    RD.mount('btn-map').addEventListener('click', () => setSpineTab('map'));
    RD.mount('btn-terms').addEventListener('click', () => setSpineTab('terms'));
    const tocBtn = RD.mount('btn-toc');
    if (tocBtn) tocBtn.addEventListener('click', () => setSpineTab('toc'));
    const spineStatusBtn = RD.mount('btn-spine-status');
    if (spineStatusBtn) spineStatusBtn.addEventListener('click', toggleBookFinished);

    RD.mount('btn-toggle-pins').addEventListener('click', () => {
      hidePins = !hidePins;
      document.body.classList.toggle('hide-pins', hidePins);
      RD.mount('btn-toggle-pins').setAttribute('aria-pressed', String(!hidePins));
    });
    RD.mount('btn-model-box').addEventListener('click', () => {
      showModelBox = !showModelBox;
      RD.mount('model-box').hidden = !showModelBox;
      RD.mount('btn-model-box').setAttribute('aria-pressed', String(showModelBox));
    });
    RD.mount('btn-drawer').addEventListener('click', () => setDrawerOpen(!drawerOpen));
    RD.mount('btn-drawer-close').addEventListener('click', () => setDrawerOpen(false));
    const fabBtn = RD.mount('btn-drawer-fab');
    if (fabBtn) {
      fabBtn.hidden = drawerOpen;
      fabBtn.onclick = () => {
        setDrawerOpen(true);
        if (companionCtrl && window.scrollY > 260) {
          const curBid = currentViewportBlockId();
          if (curBid) companionCtrl.setStage('during', curBid);
          else companionCtrl.setStage('during');
        }
      };
    }
    const reopenBtn = RD.mount('btn-drawer-reopen');
    if (reopenBtn) reopenBtn.addEventListener('click', () => setDrawerOpen(true));
    RD.mount('btn-pin').addEventListener('click', pinCurrentResult);

    const quickBp = RD.mount('btn-quick-first-bp');
    if (quickBp) {
      quickBp.addEventListener('click', () => {
        const prof = activeProfile();
        const firstBp = prof.blueprints && prof.blueprints[0];
        if (firstBp) {
          scopeMode = 'chapter';
          updateScopeIndicator();
          runAssist('diagram', '', firstBp.blueprint, 'chapter', false);
        }
      });
    }

    const tabCh = RD.mount('tab-scope-chapter');
    if (tabCh) {
      tabCh.addEventListener('click', () => {
        scopeMode = 'chapter';
        syncToolButtons();
      });
    }
    const tabSel = RD.mount('tab-scope-selection');
    if (tabSel) {
      tabSel.addEventListener('click', () => {
        if (currentSelection.block_ids && currentSelection.block_ids.length) {
          scopeMode = 'selection';
          syncToolButtons();
        } else {
          RD.toast('请先在正文划选段落或点击段尾 ✦');
        }
      });
    }

    const strip = RD.mount('wb-profile-strip');
    if (strip) {
      strip.addEventListener('click', (e) => {
        const hasSel = Boolean(currentSelection.block_ids && currentSelection.block_ids.length);
        const activeScope = (scopeMode === 'selection' && hasSel) ? 'selection' : 'chapter';
        const bpBtn = e.target.closest('[data-run-blueprint]');
        if (bpBtn) {
          runAssist('diagram', '', bpBtn.getAttribute('data-run-blueprint'), activeScope, false);
          return;
        }
        const extBtn = e.target.closest('[data-run-ext]');
        if (extBtn) {
          runAssist(extBtn.getAttribute('data-run-ext'), '', '', activeScope, false);
          return;
        }
        if (e.target.closest('[data-cross-book]')) {
          const fallbackText = (data.chapter && data.chapter.title) || ((data.blocks && data.blocks[0] && data.blocks[0].text) || '');
          const probe = clipSearchProbe((activeScope === 'selection' ? currentSelection.text : '') || fallbackText);
          const firstBid = activeScope === 'selection' ? ((currentSelection.block_ids || [])[0] || '') : '';
          const blk = ((data && data.blocks) || []).find((b) => b.id === firstBid);
          const srcPath = (blk && blk.source_file) ? ('books/' + UID + '/md/' + blk.source_file) : '';
          const srcLine = (blk && blk.start_line) ? blk.start_line : 0;
          window.open(buildRelatedHref(probe, srcPath, srcLine), '_blank', 'noopener');
        }
      });
    }

    RD.mount('drawer-ask-form').addEventListener('submit', (e) => {
      e.preventDefault();
      const input = RD.mount('drawer-ask-input');
      const q = (input.value || '').trim();
      if (!q) return;
      const hasSel = Boolean(currentSelection.block_ids && currentSelection.block_ids.length);
      const askScope = (scopeMode === 'selection' && hasSel) ? 'selection' : 'chapter';
      input.value = '';
      runAssist('ask', q, '', askScope, false);
    });

    const reader = RD.mount('reader-body');
    reader.addEventListener('mouseup', (e) => {
      if (e.target && e.target.closest('.fn-ref, .fn-back-inline, .zh-orig-toggle, .zh-orig-peek-close')) return;
      setTimeout(() => {
        const cap = captureSelection();
        if (!cap) return;
        currentSelection = { block_ids: cap.block_ids, text: cap.text };
        scopeMode = 'selection';
        updateScopeIndicator();
        positionSelectionBar(cap.rect);
      }, 10);
    });

    reader.addEventListener('click', async (e) => {
      const origToggle = e.target.closest('[data-toggle-orig]');
      if (origToggle) {
        e.stopPropagation();
        e.preventDefault();
        const bid = origToggle.getAttribute('data-toggle-orig');
        if (bid) {
          if (zhOrigExpanded.has(bid)) zhOrigExpanded.delete(bid);
          else zhOrigExpanded.add(bid);
          patchBlocksInPlace([bid]);
        }
        return;
      }
      const fnRefBtn = e.target.closest('.fn-ref');
      if (fnRefBtn) {
        e.stopPropagation();
        e.preventDefault();
        hideSelectionBar();
        if (fnRefBtn.getAttribute('data-fn-target')) {
          jumpToFootnote(fnRefBtn);
        } else {
          showFootnoteTip(fnRefBtn);
        }
        return;
      }
      const fnBackBtn = e.target.closest('.fn-back-inline');
      if (fnBackBtn) {
        e.stopPropagation();
        const defBlk = fnBackBtn.closest('.reader-block[data-block]');
        returnFromFootnote(defBlk ? defBlk.getAttribute('data-block') : '');
        return;
      }
      const delBtn = e.target.closest('[data-del-pin]');
      if (delBtn) {
        e.stopPropagation();
        const noteId = delBtn.getAttribute('data-del-pin');
        await deletePin(noteId);
        return;
      }
      const trig = e.target.closest('[data-trigger]');
      if (trig) {
        e.stopPropagation();
        const bid = trig.getAttribute('data-trigger');
        const blk = (data.blocks || []).find((b) => b.id === bid);
        currentSelection = { block_ids: [bid], text: (blk && blk.text) || '' };
        scopeMode = 'selection';
        reader.querySelectorAll('.reader-block.active').forEach((n) => n.classList.remove('active'));
        trig.closest('.reader-block').classList.add('active');
        updateScopeIndicator();
        positionSelectionBar(trig.getBoundingClientRect());
      }
    });

    if (!globalBound) {
      globalBound = true;
      const spineBtn = RD.mount('btn-spine');
      if (spineBtn) spineBtn.addEventListener('click', () => setSpineOpen(!showSpine));

      const drawerTopBtn = RD.mount('btn-drawer-top');
      if (drawerTopBtn) drawerTopBtn.addEventListener('click', () => setDrawerOpen(!drawerOpen));

      const backdrop = RD.mount('desk-backdrop');
      if (backdrop) {
        backdrop.addEventListener('click', () => {
          if (window.innerWidth <= 1180) setSpineOpen(false);
          if (window.innerWidth <= 920) setDrawerOpen(false);
        });
      }

      const supportsPopover = Object.hasOwn(HTMLElement.prototype, 'popover');
      const typoBtn = RD.mount('btn-typo');
      const typoPop = RD.mount('typo-popover');
      if (typoBtn && typoPop) {
        if (supportsPopover) {
          typoPop.addEventListener('toggle', (e) => {
            typoBtn.setAttribute('aria-expanded', String(e.newState === 'open'));
          });
        } else {
          typoBtn.addEventListener('click', (e) => {
            e.stopPropagation();
            const isOpen = typoPop.classList.contains(':popover-open');
            if (isOpen) closePopoverSafe(typoPop);
            else openPopoverSafe(typoPop);
            typoBtn.setAttribute('aria-expanded', String(!isOpen));
          });
        }
        typoPop.addEventListener('click', (e) => {
          const fsBtn = e.target.closest('[data-font-size]');
          if (fsBtn) {
            setPref('reading-font-size', fsBtn.getAttribute('data-font-size'));
            applyTypographyPrefs();
            return;
          }
          const msBtn = e.target.closest('[data-measure]');
          if (msBtn) {
            setPref('reading-measure', msBtn.getAttribute('data-measure'));
            applyTypographyPrefs();
            return;
          }
          if (e.target.closest('#btn-focus-mode')) {
            toggleFocusMode();
            closePopoverSafe(typoPop);
            typoBtn.setAttribute('aria-expanded', 'false');
            return;
          }
          if (e.target.closest('#btn-manual-opencc')) {
            closePopoverSafe(typoPop);
            typoBtn.setAttribute('aria-expanded', 'false');
            runManualOpenccChapter();
            return;
          }
          if (e.target.closest('#btn-manual-llm')) {
            closePopoverSafe(typoPop);
            typoBtn.setAttribute('aria-expanded', 'false');
            startChapterLlmTranslate(false);
          }
        });
      }

      bindZhGlobalEvents();

      document.addEventListener('mousedown', (e) => {
        if (!supportsPopover) {
          if (typoPop && typoPop.classList.contains(':popover-open') && !typoPop.contains(e.target) && !e.target.closest('#btn-typo')) {
            closePopoverSafe(typoPop);
            if (typoBtn) typoBtn.setAttribute('aria-expanded', 'false');
          }
          const fnPop = RD.mount('fn-tip-popover');
          if (fnPop && fnPop.classList.contains(':popover-open') && !fnPop.contains(e.target) && !e.target.closest('.fn-ref')) {
            hideFootnoteTip();
          }
        }
        const bar = RD.mount('selection-bar');
        const curReader = RD.mount('reader-body');
        if (bar.contains(e.target) || e.target.closest('[data-trigger]')) return;
        if (!curReader || !curReader.contains(e.target)) hideSelectionBar();
        else setTimeout(() => { if (!window.getSelection() || window.getSelection().isCollapsed) hideSelectionBar(); }, 10);
      });

      document.addEventListener('keydown', (e) => {
        if (e.key === 'Escape') {
          hideSelectionBar();
          if (!supportsPopover) {
            const fnPop = RD.mount('fn-tip-popover');
            const fnWasOpen = fnPop && fnPop.classList.contains(':popover-open');
            hideFootnoteTip();
            if (fnWasOpen && lastFnTrigger && typeof lastFnTrigger.focus === 'function') lastFnTrigger.focus();
            if (typoPop && typoPop.classList.contains(':popover-open')) {
              closePopoverSafe(typoPop);
              if (typoBtn) {
                typoBtn.setAttribute('aria-expanded', 'false');
                typoBtn.focus();
              }
            }
          }
          if (footnoteReturn) {
            clearActiveFootnoteDef();
            footnoteReturn = null;
            renderFootnoteReturnBar();
          }
          return;
        }
        if (/^(INPUT|TEXTAREA|SELECT)$/.test(document.activeElement.tagName) || e.metaKey || e.ctrlKey || e.altKey) return;
        if (e.key === '[') {
          e.preventDefault();
          setSpineOpen(!showSpine);
        } else if (e.key === ']') {
          e.preventDefault();
          setDrawerOpen(!drawerOpen);
        } else if (e.key === 'f' || e.key === 'F') {
          e.preventDefault();
          toggleFocusMode();
        }
      });

      const fnRetBar = RD.mount('fn-return-bar');
      if (fnRetBar) {
        fnRetBar.addEventListener('click', (e) => {
          if (e.target.closest('#btn-fn-return')) {
            returnFromFootnote(footnoteReturn ? footnoteReturn.targetBlockId : '');
            return;
          }
          if (e.target.closest('#btn-fn-return-close')) {
            clearActiveFootnoteDef();
            footnoteReturn = null;
            renderFootnoteReturnBar();
          }
        });
      }

      const fnTipPop = RD.mount('fn-tip-popover');
      if (fnTipPop) {
        fnTipPop.addEventListener('click', (e) => {
          if (e.target.closest('#btn-fn-tip-close')) {
            hideFootnoteTip();
            if (lastFnTrigger && typeof lastFnTrigger.focus === 'function') lastFnTrigger.focus();
            return;
          }
          if (e.target.closest('[data-fn-open-toc]')) {
            hideFootnoteTip();
            setSpineOpen(true);
            setSpineTab('toc');
          }
        });
      }

      window.addEventListener('scroll', () => {
        if (!scrollRaf) scrollRaf = requestAnimationFrame(updateScrollProgress);
      }, { passive: true });

      window.addEventListener('resize', syncBackdrop);

      const selBar = RD.mount('selection-bar');
      selBar.addEventListener('submit', (e) => {
        const qForm = e.target.closest('.selection-bar-query');
        if (!qForm) return;
        e.preventDefault();
        const input = qForm.querySelector('.selection-bar-input');
        openRelatedSearch(input ? input.value : '');
      });
      selBar.addEventListener('click', (e) => {
        if (e.target.closest('.selection-bar-cancel')) {
          const qForm = selBar.querySelector('.selection-bar-query');
          if (qForm) qForm.hidden = true;
          return;
        }
        const btn = e.target.closest('button[data-action]');
        if (!btn) return;
        const action = btn.getAttribute('data-action');
        const bp = btn.getAttribute('data-blueprint') || '';
        scopeMode = 'selection';
        updateScopeIndicator();
        if (action === 'search-related') {
          const raw = String(currentSelection.text || '').replace(/\s+/g, ' ').trim();
          if (!raw) {
            RD.toast('请先选中一段有效正文', true);
            return;
          }
          if (raw.length > 40) {
            const qForm = selBar.querySelector('.selection-bar-query');
            const input = selBar.querySelector('.selection-bar-input');
            if (qForm && input) {
              qForm.hidden = false;
              input.value = seedRelatedQuery(raw);
              input.focus();
              input.select();
              return;
            }
          }
          openRelatedSearch(raw);
          return;
        }
        hideSelectionBar();
        if (action === 'ask') {
          setDrawerOpen(true);
          const cpHost = RD.mount('companion-host');
          if (cpHost) cpHost.hidden = true;
          const qEl = RD.mount('drawer-ask-input');
          if (qEl) { qEl.focus(); qEl.placeholder = '输入想问这段话的问题…'; }
          RD.mount('drawer-empty').hidden = true;
          RD.mount('drawer-quote').hidden = false;
          RD.mount('drawer-quote').textContent = currentSelection.text || ('已选 ' + currentSelection.block_ids.length + ' 段');
          return;
        }
        runAssist(action, '', bp, 'selection', false);
      });
    }
  }

  function renderDrawerScopeBar(opts) {
    const bar = RD.mount('drawer-scope-bar');
    if (!bar) return;
    const scope = opts.scope || 'selection';
    const action = opts.action || 'diagram';
    const blueprint = opts.blueprint || '';
    const covered = opts.covered_blocks || ((data && data.blocks && data.blocks.length) || 0);
    const sampled = Boolean(opts.sampled);
    const cached = Boolean(opts.cached);
    const selIds = (opts.block_ids && opts.block_ids.length) ? opts.block_ids : ((currentSelection && currentSelection.block_ids) || []);

    bar.hidden = false;
    const scopeText = scope === 'chapter'
      ? ('全章 ' + RD.fmt(covered) + ' 段' + (sampled ? ' · 均匀骨架' : '') + (cached ? ' · 已缓存' : ''))
      : ('已选 ' + (formatSelectionSpan(selIds) || '片段'));

    const switchScopeBtn = scope === 'selection'
      ? '<button type="button" class="drawer-inline-act" data-switch-scope="chapter">改按全章</button>'
      : (currentSelection.block_ids && currentSelection.block_ids.length
          ? '<button type="button" class="drawer-inline-act" data-switch-scope="selection">仅看所选段</button>'
          : '');

    const regenBtn = (scope === 'chapter' || cached)
      ? '<button type="button" class="drawer-inline-act" data-regen-chapter title="忽略缓存重新生成">↻ 重生成</button>'
      : '';

    const backBtn = '<button type="button" class="drawer-inline-act" data-back-companion>← 返回三态伴读</button>';
    bar.innerHTML =
      '<span class="drawer-scope-txt' + (scope === 'selection' ? ' is-sel' : '') + '">' + RD.esc(scopeText) + '</span>' +
      '<span class="drawer-scope-acts">' + backBtn + switchScopeBtn + regenBtn + '</span>';

    const bkBtn = bar.querySelector('[data-back-companion]');
    if (bkBtn) bkBtn.addEventListener('click', () => returnToCompanion());

    const swBtn = bar.querySelector('[data-switch-scope]');
    if (swBtn) {
      swBtn.addEventListener('click', () => {
        const nextScope = swBtn.getAttribute('data-switch-scope');
        if (nextScope === 'chapter') clearSelectionScope();
        runAssist(action, (lastResult && lastResult.question) || '', blueprint, nextScope, false);
      });
    }
    const rBtn = bar.querySelector('[data-regen-chapter]');
    if (rBtn) {
      rBtn.addEventListener('click', () => {
        runAssist(action, (lastResult && lastResult.question) || '', blueprint, scope, true);
      });
    }
  }

  function reconcileCachedTools(payload, requestedCacheKey) {
    if (payload && Array.isArray(payload.cached_tools)) {
      cachedToolKeys = new Set(payload.cached_tools);
      return;
    }
    if (
      payload &&
      payload.scope === 'chapter' &&
      !payload.question &&
      (payload.figure || payload.cached)
    ) {
      const prof = activeProfile();
      if (requestedCacheKey) cachedToolKeys.add(requestedCacheKey);
      const derivedKey = toolCacheKey(prof.read_type, payload.action, payload.blueprint);
      if (derivedKey) cachedToolKeys.add(derivedKey);
    }
  }

  async function refreshCachedTools() {
    try {
      const res = await RD.api('/api/chapter/' + encodeURIComponent(UID) + '/' + encodeURIComponent(N) + '/cached-tools');
      if (res && Array.isArray(res.cached_tools)) {
        cachedToolKeys = new Set(res.cached_tools);
        syncToolButtons();
      }
    } catch (e) {}
  }

  function renderFigureToDrawer(figure, html) {
    if (figure && RD.diagrams && RD.diagrams.renderBlueprintCard) {
      RD.diagrams.renderBlueprintCard(RD.mount('drawer-diagram'), figure, { onFocusBlock: focusBlock });
    } else if (html) {
      RD.mount('drawer-diagram').innerHTML = html;
    }
  }

  function prepareDrawerForTool(opts) {
    setDrawerOpen(true);
    const cpHost = RD.mount('companion-host');
    if (cpHost) cpHost.hidden = true;
    RD.mount('btn-pin').disabled = true;
    RD.mount('drawer-empty').hidden = true;
    RD.mount('drawer-title').textContent = opts.title;
    renderDrawerScopeBar({
      scope: opts.scope,
      action: opts.action,
      blueprint: opts.blueprint,
      block_ids: opts.scope === 'chapter' ? [] : currentSelection.block_ids,
      covered_blocks: (data && data.blocks && data.blocks.length) || 0,
      sampled: false,
      cached: false,
    });
    const quoteEl = RD.mount('drawer-quote');
    if (opts.scope === 'chapter') {
      quoteEl.hidden = true;
      quoteEl.textContent = '';
    } else {
      quoteEl.hidden = false;
      quoteEl.textContent = currentSelection.text || ('已选 ' + currentSelection.block_ids.length + ' 段');
    }
    RD.mount('drawer-diagram').innerHTML = '';
    if (opts.figure || opts.diagramHtml) {
      renderFigureToDrawer(opts.figure, opts.diagramHtml);
    }
    RD.mount('drawer-answer').innerHTML = opts.streamBuf
      ? RD.renderMarkdown(opts.streamBuf)
      : '<div class="drawer-thinking">正在细读与组织回答…</div>';
    RD.mount('drawer-meta').textContent = '';
  }

  function dispatchSseFrame(frame, onEvent) {
    let evName = 'message';
    const dataLines = [];
    for (const line of frame.split('\n')) {
      if (line.startsWith('event:')) evName = line.slice(6).trim();
      else if (line.startsWith('data:')) dataLines.push(line.slice(5).trim());
    }
    const dataText = dataLines.join('\n');
    if (!dataText) return;
    onEvent(evName, JSON.parse(dataText));
  }

  async function runAssist(action, question, blueprint, scopeOverride, force) {
    const settings = RD.modelSettings();
    const prof = activeProfile();
    const scope = scopeOverride || ((scopeMode === 'selection' && currentSelection.block_ids && currentSelection.block_ids.length) ? 'selection' : 'chapter');
    const chosenBp = blueprint || (action === 'diagram' && prof.blueprints && prof.blueprints[0] ? prof.blueprints[0].blueprint : '');
    const bpMeta = (prof.blueprints || []).find((b) => b.blueprint === chosenBp);
    const toolKey = action === 'diagram' && chosenBp ? ('diagram:' + chosenBp) : ('ext:' + action);
    const titleBase = (action === 'diagram' && bpMeta) ? bpMeta.label : (RD.actionNames[action] || action);
    const isChapterTool = scope === 'chapter' && !String(question || '').trim();
    const reqKey = isChapterTool ? ('chapter:' + toolKey) : 'selection';
    const requestedCacheKey = toolCacheKey(prof.read_type, action, chosenBp);

    if (isChapterTool && !force && inFlightRequests.has(reqKey)) {
      const existing = inFlightRequests.get(reqKey);
      scopeMode = scope;
      activeToolKey = toolKey;
      activeRequestToken = existing.token;
      syncToolButtons();
      prepareDrawerForTool({
        title: titleBase,
        scope,
        action,
        blueprint: chosenBp,
        streamBuf: existing.streamBuf,
        figure: existing.figure,
        diagramHtml: existing.diagramHtml,
      });
      existing.diagramRendered = Boolean(existing.figure || existing.diagramHtml);
      return;
    }

    if (isChapterTool && force && inFlightRequests.has(reqKey)) {
      inFlightRequests.get(reqKey).controller.abort();
    }
    if (!isChapterTool && selectionAbortCtrl) {
      selectionAbortCtrl.abort();
    }

    const ctrl = new AbortController();
    if (!isChapterTool) selectionAbortCtrl = ctrl;

    const reqToken = ++nextRequestToken;
    activeRequestToken = reqToken;
    scopeMode = scope;
    activeToolKey = toolKey;
    loadingToolKeys.add(toolKey);
    const entry = {
      controller: ctrl,
      token: reqToken,
      toolKey,
      label: titleBase,
      streamBuf: '',
      figure: null,
      diagramHtml: '',
      diagramRendered: false,
      doneReceived: false,
    };
    inFlightRequests.set(reqKey, entry);

    const releaseRequest = () => {
      if (inFlightRequests.get(reqKey) === entry) {
        inFlightRequests.delete(reqKey);
      }
      if (!isChapterTool && selectionAbortCtrl === ctrl) {
        selectionAbortCtrl = null;
      }
      let stillLoading = false;
      for (const item of inFlightRequests.values()) {
        if (item.toolKey === toolKey) {
          stillLoading = true;
          break;
        }
      }
      if (!stillLoading) loadingToolKeys.delete(toolKey);
    };

    syncToolButtons();
    lastResult = null;
    prepareDrawerForTool({ title: titleBase, scope, action, blueprint: chosenBp });

    try {
      const res = await fetch('/api/assist', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', Accept: 'text/event-stream' },
        signal: ctrl.signal,
        body: JSON.stringify({
          uid: UID,
          n: N,
          action,
          scope,
          force: Boolean(force),
          blueprint: chosenBp,
          read_type: prof.read_type || '',
          sub_kind: prof.sub_kind || '',
          block_ids: scope === 'chapter' ? [] : currentSelection.block_ids,
          selected_text: scope === 'chapter' ? '' : currentSelection.text,
          question,
          model: settings.model,
          effort: settings.effort,
          stream: true,
        }),
      });
      if (!res.ok) {
        const errJson = await res.json().catch(() => ({}));
        throw new Error(errJson.error || ('请求失败：' + res.status));
      }
      const ctype = res.headers.get('Content-Type') || '';
      if (!ctype.includes('text/event-stream')) {
        const json = await res.json();
        entry.doneReceived = true;
        releaseRequest();
        applyDoneResult(json, requestedCacheKey, entry);
        return;
      }
      const reader = res.body.getReader();
      const decoder = new TextDecoder('utf-8');
      let rest = '';
      const onSseEvent = (evName, payload) => {
        if (evName === 'delta') {
          entry.streamBuf += payload.text || '';
          if (activeRequestToken === reqToken) {
            RD.mount('drawer-answer').innerHTML = RD.renderMarkdown(entry.streamBuf);
          }
        } else if (evName === 'diagram') {
          entry.figure = payload.figure || null;
          entry.diagramHtml = payload.html || '';
          if (activeRequestToken === reqToken) {
            try {
              renderFigureToDrawer(entry.figure, entry.diagramHtml);
              entry.diagramRendered = true;
            } catch (e) {
              entry.diagramRendered = false;
            }
          }
        } else if (evName === 'done') {
          entry.doneReceived = true;
          releaseRequest();
          applyDoneResult(payload, requestedCacheKey, entry);
        } else if (evName === 'error') {
          throw new Error(payload.error || '伴读调用失败');
        }
      };

      while (true) {
        const { value, done } = await reader.read();
        if (done) break;
        rest += decoder.decode(value, { stream: true }).replace(/\r\n/g, '\n');
        let idx;
        while ((idx = rest.indexOf('\n\n')) >= 0) {
          const frame = rest.slice(0, idx);
          rest = rest.slice(idx + 2);
          dispatchSseFrame(frame, onSseEvent);
        }
      }
      rest += decoder.decode().replace(/\r\n/g, '\n');
      let idx;
      while ((idx = rest.indexOf('\n\n')) >= 0) {
        const frame = rest.slice(0, idx);
        rest = rest.slice(idx + 2);
        dispatchSseFrame(frame, onSseEvent);
      }
      if (rest.trim()) {
        dispatchSseFrame(rest, onSseEvent);
      }
      if (!entry.doneReceived) {
        releaseRequest();
        syncToolButtons();
        await refreshCachedTools();
      }
    } catch (err) {
      releaseRequest();
      syncToolButtons();
      if (err.name === 'AbortError') {
        await refreshCachedTools();
        return;
      }
      await refreshCachedTools();
      if (activeRequestToken === reqToken) {
        RD.mount('drawer-answer').innerHTML = '<p class="job-error">' + RD.esc(err.message) + '</p>';
        RD.toast(err.message, true);
      }
    }
  }

  function isRedundantSummary(summary, readingNote) {
    const clean = (s) => String(s || '')
      .replace(/\[(原文|补充|举例)\]/g, '')
      .replace(/[\s，。、；：！？“”"'‘’（）()·—\-]/g, '')
      .toLowerCase();
    const a = clean(summary);
    const b = clean(readingNote);
    if (!a) return true;
    if (!b) return false;
    if (a === b || b.includes(a)) return true;
    if (a.includes(b) && a.length <= b.length * 1.45) return true;
    if (a.length < 4 || b.length < 4) return false;
    const bigrams = (str) => {
      const counts = new Map();
      for (let i = 0; i < str.length - 1; i++) {
        const bg = str.slice(i, i + 2);
        counts.set(bg, (counts.get(bg) || 0) + 1);
      }
      return counts;
    };
    const ma = bigrams(a);
    const mb = bigrams(b);
    let hit = 0;
    ma.forEach((cnt, bg) => {
      if (mb.has(bg)) hit += Math.min(cnt, mb.get(bg));
    });
    const dice = (2 * hit) / ((a.length - 1) + (b.length - 1));
    return dice >= 0.68 && a.length <= b.length * 1.65;
  }

  function applyDoneResult(payload, requestedCacheKey, entry) {
    reconcileCachedTools(payload, requestedCacheKey);
    syncToolButtons();
    if (entry && activeRequestToken !== entry.token) {
      if (payload && payload.scope === 'chapter' && !payload.question && (payload.figure || payload.cached)) {
        RD.toast('「' + entry.label + '」已生成并缓存');
      }
      return;
    }
    lastResult = payload;
    renderDrawerScopeBar({
      scope: payload.scope || 'selection',
      action: payload.action || 'diagram',
      blueprint: payload.blueprint || '',
      block_ids: payload.block_ids || [],
      covered_blocks: payload.covered_blocks || ((data && data.blocks && data.blocks.length) || 0),
      sampled: Boolean(payload.sampled),
      cached: Boolean(payload.cached),
    });
    if (!entry || !entry.diagramRendered) {
      renderFigureToDrawer(payload.figure, payload.diagram_html);
    }
    const noteText = payload.figure && payload.figure.reading_note;
    const contentText = String(payload.content || '').trim();
    if (contentText && !(payload.figure && isRedundantSummary(contentText, noteText))) {
      RD.mount('drawer-answer').innerHTML = RD.renderMarkdown(contentText);
    } else if (payload.figure) {
      RD.mount('drawer-answer').innerHTML = '';
    }
    const sources = Array.isArray(payload.sources) ? payload.sources : [];
    const recallMeta = payload.recall_meta || null;
    if (sources.length || recallMeta) {
      const ansEl = RD.mount('drawer-answer');
      let srcHtml = '<div class="cross-sources-card">';
      const qList = recallMeta && Array.isArray(recallMeta.queries) ? recallMeta.queries.filter(Boolean) : [];
      srcHtml += '<div class="cross-sources-head"><b>本地书库召回来源</b>' +
        (qList.length ? '<span class="cp-muted">词：' + RD.esc(qList.join(' / ')) + '</span>' : '') +
        '</div>';
      if (sources.length) {
        srcHtml += '<ul class="cross-sources-list">' + sources.map((s) => {
          const metaLine = [s.author, s.subject].filter(Boolean).join(' · ');
          const linkHtml = s.href
            ? '<a class="cross-source-link" href="' + RD.esc(s.href) + '" target="_blank" rel="noopener">打开该章 ↗</a>'
            : '<a class="cross-source-link" href="' + RD.esc(buildRelatedHref((s.matched_queries && s.matched_queries[0]) || s.title, '', 0)) + '" target="_blank" rel="noopener">检索页查看 ↗</a>';
          return '<li class="cross-source-item">' +
            '<div class="cross-source-top"><b>《' + RD.esc(s.title || s.uid) + '》</b>' + linkHtml + '</div>' +
            (metaLine ? '<div class="cp-muted">' + RD.esc(metaLine) + '</div>' : '') +
            (s.excerpt ? '<p class="cross-source-excerpt">' + RD.esc(s.excerpt) + '</p>' : '') +
          '</li>';
        }).join('') + '</ul>';
      } else {
        srcHtml += '<p class="cp-muted">' + RD.esc((recallMeta && recallMeta.reason) || '本地书库暂未命中相关他书段落，未编造他书对照。') + '</p>';
      }
      srcHtml += '</div>';
      ansEl.insertAdjacentHTML('beforeend', srcHtml);
    }
    const metaParts = [];
    if (payload.cached) metaParts.push('命中全章缓存');
    if (payload.model) metaParts.push(payload.model);
    if (payload.tokens) metaParts.push(RD.fmt(payload.tokens) + ' tokens');
    if (payload.elapsed_ms) metaParts.push(RD.elapsed(payload.elapsed_ms));
    RD.mount('drawer-meta').textContent = metaParts.join(' · ');
    RD.mount('btn-pin').disabled = false;
  }

  function firstValidAnchorForFigure(fig) {
    const valid = new Set(((data && data.blocks) || []).map((b) => b.id).filter(Boolean));
    const pick = (arr) => (Array.isArray(arr) ? arr.find((b) => valid.has(b)) : '');
    if (fig && fig.data) {
      for (const nd of (fig.data.nodes || [])) { const hit = pick(nd.blocks); if (hit) return hit; }
      for (const rg of (fig.data.regimes || [])) { const hit = pick(rg.blocks); if (hit) return hit; }
      for (const hl of (fig.data.highlights || [])) { const hit = pick(hl.blocks); if (hit) return hit; }
      for (const pt of (fig.data.points || [])) { const hit = pick(pt.blocks); if (hit) return hit; }
      for (const rw of (fig.data.rows || [])) {
        const hit = pick(rw.blocks);
        if (hit) return hit;
        for (const cl of (rw.cells || [])) { if (cl) { const ch = pick(cl.blocks); if (ch) return ch; } }
      }
      for (const af of (fig.data.aftermath || [])) { const hit = pick(af.blocks); if (hit) return hit; }
      for (const qd of (fig.data.quadrants || [])) {
        for (const it of (qd.items || [])) { const hit = pick(it.blocks); if (hit) return hit; }
      }
    }
    if (fig && Array.isArray(fig.sections)) {
      for (const sec of fig.sections) {
        for (const it of (sec && sec.items) || []) { const hit = pick(it.blocks); if (hit) return hit; }
      }
    }
    if (fig && Array.isArray(fig.items)) {
      for (const it of fig.items) { const hit = pick(it.blocks); if (hit) return hit; }
    }
    return (data && data.blocks && data.blocks[0] && data.blocks[0].id) || 'B01';
  }

  async function pinCurrentResult() {
    if (!lastResult) return;
    const btn = RD.mount('btn-pin');
    btn.disabled = true;
    try {
      const rawTitle = (lastResult.figure && lastResult.figure.caption) || '';
      const isChapter = lastResult.scope === 'chapter';
      const title = isChapter && rawTitle && !rawTitle.startsWith('全章') ? ('全章 · ' + rawTitle) : rawTitle;
      const pinBlocks = (lastResult.block_ids && lastResult.block_ids.length)
        ? lastResult.block_ids
        : (isChapter ? [firstValidAnchorForFigure(lastResult.figure)] : currentSelection.block_ids);
      const saved = await RD.api('/api/assist/pin', {
        method: 'POST',
        body: {
          uid: UID,
          n: N,
          action: lastResult.action,
          title,
          block_ids: pinBlocks,
          selected_text: lastResult.selected_text || (isChapter ? '全章范围生成' : currentSelection.text),
          question: lastResult.question || '',
          content: lastResult.content || '',
          diagram_html: lastResult.diagram_html || '',
          figure: lastResult.figure || null,
        },
      });
      justPinnedIds.add(saved.id);
      data.assist_notes = (data.assist_notes || []).concat([saved]);
      renderBlocks();
      RD.toast('已钉住到正文旁');
      focusBlock(saved.block_ids[saved.block_ids.length - 1]);
    } catch (err) {
      RD.toast(err.message, true);
      btn.disabled = false;
    }
  }

  async function deletePin(noteId) {
    try {
      await RD.api('/api/assist/pin/' + encodeURIComponent(UID) + '/' + encodeURIComponent(N) + '/' + encodeURIComponent(noteId), {
        method: 'DELETE',
      });
      data.assist_notes = (data.assist_notes || []).filter((n) => n.id !== noteId);
      renderBlocks();
      RD.toast('已移除旁批');
    } catch (err) {
      RD.toast(err.message, true);
    }
  }

  function syncChapterHeading() {
    const title = displayChapterTitle();
    const h1 = RD.mount('chapter-heading');
    if (h1 && title) h1.textContent = title;
    if (data && data.book && title) {
      document.title = title + ' · ' + (data.book.title_short || data.book.title);
    }
  }

  function captureScrollAnchor() {
    const reader = RD.mount('reader-body');
    if (!reader) return null;
    const topbarH = (RD.mount('topbar') && RD.mount('topbar').offsetHeight) || 50;
    const threshold = topbarH + 12;
    const blks = reader.querySelectorAll('.reader-block[data-block]');
    for (const el of blks) {
      const rect = el.getBoundingClientRect();
      if (rect.bottom > threshold) {
        return { bid: el.getAttribute('data-block') || '', top: rect.top };
      }
    }
    return null;
  }

  function restoreScrollAnchor(anchor) {
    if (!anchor || !anchor.bid) return;
    const el = document.getElementById('blk-' + anchor.bid);
    if (!el) return;
    el.scrollIntoView({ behavior: 'auto', block: 'start' });
    const rect = el.getBoundingClientRect();
    const delta = rect.top - anchor.top;
    if (Math.abs(delta) > 1) {
      window.scrollBy({ top: delta, left: 0, behavior: 'auto' });
    }
  }

  function positionMenuBelow(pop, anchorEl) {
    if (!pop || !anchorEl) return;
    const rect = anchorEl.getBoundingClientRect();
    const popW = pop.offsetWidth || 244;
    const left = Math.min(window.innerWidth - popW - 12, Math.max(12, rect.right - popW));
    const top = Math.min(window.innerHeight - 160, rect.bottom + 8);
    pop.style.left = left + 'px';
    pop.style.top = top + 'px';
  }

  function closeZhMenus() {
    closePopoverSafe(RD.mount('zh-foreign-menu'));
    closePopoverSafe(RD.mount('zh-more-menu'));
  }

  function renderCompanionZhRefreshBanner() {
    const bar = RD.mount('cp-zh-refresh-bar');
    if (!bar) return;
    const show = Boolean(zhDoc && zhDoc.companion_needs_refresh && effectiveZhView() !== 'orig');
    if (!show) {
      bar.hidden = true;
      bar.innerHTML = '';
      return;
    }
    bar.hidden = false;
    bar.innerHTML =
      '<span>当前伴读基于原文生成</span>' +
      '<button type="button" class="cp-zh-refresh-btn" id="btn-cp-zh-refresh">重新生成简体伴读</button>';
    const btn = RD.mount('btn-cp-zh-refresh');
    if (btn) {
      btn.addEventListener('click', () => {
        if (companionLoading) return;
        requestCompanion(true);
      });
    }
  }

  function renderZhTopCtrl() {
    const host = RD.mount('zh-top-ctrl');
    if (!host || !data) return;
    const hasZh = hasZhBlocks();
    const chRunning = isChapterZhRunning();
    const bookRunning = Boolean(zhBookStatus && zhBookStatus.running);

    if (!hasZh && !chRunning && !bookRunning && zhLang === 'zh-Hans') {
      host.hidden = true;
      host.innerHTML = '';
      return;
    }

    host.hidden = false;
    if (hasZh || chRunning) {
      const mode = effectiveZhView();
      const isPartial = zhDoc && zhDoc.status === 'partial';
      const segHtml = hasZh
        ? '<div class="zh-seg" role="group" aria-label="正文语言视图">' +
            '<button type="button" data-zh-view="zh" aria-pressed="' + String(mode === 'zh') + '">简体</button>' +
            '<button type="button" data-zh-view="bilingual" aria-pressed="' + String(mode === 'bilingual') + '">对照</button>' +
            '<button type="button" data-zh-view="orig" aria-pressed="' + String(mode === 'orig') + '">原文</button>' +
          '</div>'
        : '';
      const actBtn = chRunning
        ? '<button type="button" class="zh-ctrl-btn warn" id="btn-zh-top-cancel">取消</button>'
        : (isPartial
            ? '<button type="button" class="zh-ctrl-btn primary" id="btn-zh-top-continue" title="继续翻译剩余段落">继续翻译</button>'
            : '');
      const moreBtn = '<button type="button" class="zh-ctrl-btn icon-more" id="btn-zh-more-trigger" aria-label="简体更多操作" title="重新转换、译全书或清除">⋯</button>';
      host.innerHTML = segHtml + actBtn + moreBtn;
      return;
    }

    if (zhLang === 'zh-Hant') {
      host.innerHTML =
        '<button type="button" class="zh-ctrl-btn primary" id="btn-zh-opencc-book"' +
        (zhOpenccBusy ? ' disabled' : '') +
        ' title="使用 OpenCC 将全书繁体转为简体">' +
        (zhOpenccBusy ? '转换中…' : '转为简体') +
        '</button>';
      return;
    }

    if (zhLang === 'foreign') {
      host.innerHTML =
        '<button type="button" class="zh-ctrl-btn primary" id="btn-zh-foreign-trigger"' +
        ' aria-expanded="false" aria-haspopup="menu">' +
        (bookRunning ? '整书翻译中' : '译为简体') +
        '<span class="zh-caret" aria-hidden="true">▾</span>' +
        '</button>';
      return;
    }

    host.hidden = true;
    host.innerHTML = '';
  }

  function renderZhMoreMenu() {
    const menu = RD.mount('zh-more-menu');
    if (!menu) return;
    const isOpencc = (zhDoc && zhDoc.method === 'opencc') || zhLang === 'zh-Hant';
    const isPartial = zhDoc && zhDoc.status === 'partial';
    const chRunning = isChapterZhRunning();
    const bookRunning = Boolean(zhBookStatus && zhBookStatus.running);
    menu.innerHTML =
      (isPartial && !chRunning
        ? '<button type="button" class="zh-menu-item" data-zh-menu-act="continue">' +
            '<strong>继续翻译本章</strong><small>跳过已完成段落，从断点继续</small>' +
          '</button>'
        : '') +
      '<button type="button" class="zh-menu-item" data-zh-menu-act="reconvert"' + (chRunning ? ' disabled' : '') + '>' +
        '<strong>重新转换本章</strong>' +
        '<small>' + (isOpencc ? '使用 OpenCC 重新繁转简' : '忽略缓存，用 AI 重新翻译本章') + '</small>' +
      '</button>' +
      (zhLang === 'zh-Hant'
        ? '<button type="button" class="zh-menu-item" data-zh-menu-act="opencc-book"' + (zhOpenccBusy ? ' disabled' : '') + '>' +
            '<strong>转为全书简体（OpenCC）</strong><small>毫秒级完成全书繁转简</small>' +
          '</button>'
        : '<button type="button" class="zh-menu-item" data-zh-menu-act="llm-book"' + (bookRunning ? ' disabled' : '') + '>' +
            '<strong>AI 译全书</strong><small>估算待译章数与字数后后台队列执行</small>' +
          '</button>') +
      '<div class="zh-menu-sep"></div>' +
      '<button type="button" class="zh-menu-item danger" data-zh-menu-act="clear">' +
        '<strong>清除本章简体译文</strong><small>恢复仅显示原文，不删原书文件</small>' +
      '</button>';
  }

  function renderZhProgressBar() {
    const bar = RD.mount('zh-progress-bar');
    if (!bar) return;

    if (zhStreamState.running || (zhDoc && zhDoc.running)) {
      const bi = Number(zhStreamState.batchIndex || 0);
      const tb = Number(zhStreamState.totalBatches || 0);
      const done = Number(zhStreamState.doneBlocks || (zhDoc && zhDoc.done_blocks) || 0);
      const total = Number(zhStreamState.totalBlocks || (zhDoc && zhDoc.total_blocks) || 0);
      const pct = total > 0 ? Math.min(100, Math.round((done / total) * 100)) : (tb > 0 ? Math.min(100, Math.round((bi / tb) * 100)) : 8);
      const parts = ['翻译中'];
      if (tb > 0) parts.push(bi + '/' + tb + ' 批');
      if (total > 0) parts.push(done + '/' + total + ' 段');
      bar.hidden = false;
      bar.className = 'zh-progress-bar';
      bar.innerHTML =
        '<div class="zh-progress-row">' +
          '<span class="zh-progress-info"><span class="spine-pulse-dot" aria-hidden="true"></span><span>' + RD.esc(parts.join(' · ')) + '</span></span>' +
          '<button type="button" class="zh-progress-cancel" id="btn-zh-bar-cancel-ch">取消</button>' +
        '</div>' +
        '<div class="zh-progress-track"><div class="zh-progress-fill" style="width:' + pct + '%"></div></div>';
      const cBtn = RD.mount('btn-zh-bar-cancel-ch');
      if (cBtn) cBtn.addEventListener('click', () => cancelChapterZhTranslate(false));
      return;
    }

    if (zhBookStatus && zhBookStatus.running) {
      const doneCh = Number(zhBookStatus.done_chapters || 0);
      const totalCh = Number(zhBookStatus.total_chapters || 0);
      const curCh = zhBookStatus.current_chapter;
      const curDone = Number(zhBookStatus.current_done_blocks || 0);
      const curTotal = Number(zhBookStatus.current_total_blocks || 0);
      const pct = totalCh > 0 ? Math.min(100, Math.round((doneCh / totalCh) * 100)) : 8;
      const parts = ['整书翻译中'];
      if (totalCh > 0) parts.push(doneCh + '/' + totalCh + ' 章');
      if (curCh != null) parts.push('第 ' + String(curCh).padStart(2, '0') + ' 章');
      if (curTotal > 0) parts.push(curDone + '/' + curTotal + ' 段');
      bar.hidden = false;
      bar.className = 'zh-progress-bar';
      bar.innerHTML =
        '<div class="zh-progress-row">' +
          '<span class="zh-progress-info"><span class="spine-pulse-dot" aria-hidden="true"></span><span>' + RD.esc(parts.join(' · ')) + '</span></span>' +
          '<button type="button" class="zh-progress-cancel" id="btn-zh-bar-cancel-book">取消</button>' +
        '</div>' +
        '<div class="zh-progress-track"><div class="zh-progress-fill" style="width:' + pct + '%"></div></div>';
      const cBtn = RD.mount('btn-zh-bar-cancel-book');
      if (cBtn) cBtn.addEventListener('click', () => cancelBookZhTranslate());
      return;
    }

    if (zhStreamState.error) {
      bar.hidden = false;
      bar.className = 'zh-progress-bar is-error';
      bar.innerHTML =
        '<div class="zh-progress-row">' +
          '<span>' + RD.esc(zhStreamState.error) + '</span>' +
          '<button type="button" class="zh-progress-cancel" id="btn-zh-bar-dismiss">关闭</button>' +
        '</div>';
      const dBtn = RD.mount('btn-zh-bar-dismiss');
      if (dBtn) dBtn.addEventListener('click', () => { zhStreamState.error = ''; renderZhProgressBar(); });
      return;
    }

    bar.hidden = true;
    bar.innerHTML = '';
  }

  function switchZhView(nextMode) {
    if (nextMode !== 'zh' && nextMode !== 'bilingual' && nextMode !== 'orig') return;
    if (!hasZhBlocks() && nextMode !== 'orig') return;
    const anchor = captureScrollAnchor();
    zhViewPref = nextMode;
    setPref(ZH_VIEW_KEY, nextMode);
    renderZhTopCtrl();
    syncChapterHeading();
    renderTocDrawer();
    renderChapterPager();
    renderCompanionZhRefreshBanner();
    ensureArrivalHlConverted();
    renderBlocks();
    restoreScrollAnchor(anchor);
  }

  async function ensureArrivalHlConverted() {
    if (!arrival.hl || arrival.dismissed || zhLang !== 'zh-Hant' || effectiveZhView() === 'orig') return;
    if (zhArrivalHlFor === arrival.hl) return;
    zhArrivalHlFor = arrival.hl;
    try {
      const res = await RD.api('/api/zh-hans/text', { method: 'POST', body: { text: arrival.hl } });
      if (res && res.text && res.text !== arrival.hl) {
        zhArrivalHl = String(res.text);
        renderBlocks();
      }
    } catch (e) {}
  }

  async function reloadCurrentChapterZh(preserveScroll) {
    const anchor = preserveScroll ? captureScrollAnchor() : null;
    try {
      const fresh = await RD.api('/api/chapter/' + encodeURIComponent(UID) + '/' + encodeURIComponent(N));
      if (fresh) {
        zhLang = fresh.language || zhLang;
        zhDoc = normalizeZhDoc(fresh.zh_hans);
        if (fresh.chapter) data.chapter = fresh.chapter;
        if (fresh.book) data.book = fresh.book;
      }
    } catch (e) {
      return;
    }
    renderZhTopCtrl();
    renderZhProgressBar();
    syncChapterHeading();
    renderTocDrawer();
    renderChapterPager();
    renderCompanionZhRefreshBanner();
    await ensureArrivalHlConverted();
    renderBlocks();
    if (anchor) restoreScrollAnchor(anchor);
  }

  async function openBookOpenccConvert() {
    if (zhOpenccBusy) return;
    zhOpenccBusy = true;
    renderZhTopCtrl();
    try {
      await RD.api('/api/book/' + encodeURIComponent(UID) + '/zh-hans', {
        method: 'POST',
        body: { mode: 'opencc' },
      });
      zhViewPref = 'zh';
      setPref(ZH_VIEW_KEY, 'zh');
      await reloadCurrentChapterZh(true);
      await loadBookToc();
      RD.toast('已将全书转为简体');
    } catch (err) {
      RD.toast((err && err.message) || '繁转简失败', true);
    } finally {
      zhOpenccBusy = false;
      renderZhTopCtrl();
    }
  }

  async function runManualOpenccChapter() {
    try {
      const res = await RD.api('/api/chapter/' + encodeURIComponent(UID) + '/' + encodeURIComponent(N) + '/zh-hans', {
        method: 'POST',
        body: { mode: 'opencc', force: true, stream: false },
      });
      zhDoc = normalizeZhDoc(Object.assign({}, zhDoc, res));
      zhViewPref = 'zh';
      setPref(ZH_VIEW_KEY, 'zh');
      await reloadCurrentChapterZh(true);
      await loadBookToc();
      RD.toast('已将本章转为简体（OpenCC）');
    } catch (err) {
      RD.toast((err && err.message) || '繁转简失败', true);
    }
  }

  async function startChapterLlmTranslate(force) {
    if (zhStreamState.running) return;
    const settings = RD.modelSettings();
    const ctrl = new AbortController();
    zhStreamCtrl = ctrl;
    zhStreamState = { running: true, batchIndex: 0, totalBatches: 0, doneBlocks: (zhDoc && zhDoc.done_blocks) || 0, totalBlocks: (zhDoc && zhDoc.total_blocks) || 0, error: '' };
    if (!zhDoc) zhDoc = normalizeZhDoc(null);
    zhDoc.running = true;
    renderZhTopCtrl();
    renderZhProgressBar();

    try {
      const res = await fetch('/api/chapter/' + encodeURIComponent(UID) + '/' + encodeURIComponent(N) + '/zh-hans', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', Accept: 'text/event-stream' },
        signal: ctrl.signal,
        body: JSON.stringify({
          mode: 'llm',
          force: Boolean(force),
          stream: true,
          model: settings.model,
          effort: settings.effort,
        }),
      });
      if (!res.ok) {
        const errJson = await res.json().catch(() => ({}));
        throw new Error(errJson.error || ('请求失败：' + res.status));
      }
      const ctype = res.headers.get('Content-Type') || '';
      if (!ctype.includes('text/event-stream')) {
        const json = await res.json();
        zhDoc = normalizeZhDoc(Object.assign({}, zhDoc, json, { running: false }));
        zhStreamState.running = false;
        zhStreamCtrl = null;
        await reloadCurrentChapterZh(true);
        await loadBookToc();
        RD.toast('本章简体翻译完成');
        return;
      }

      const reader = res.body.getReader();
      const decoder = new TextDecoder('utf-8');
      let rest = '';
      let hadZhBefore = hasZhBlocks();
      let gotDone = false;

      const onEvent = (evName, payload) => {
        if (evName === 'start') {
          if (payload && payload.total_batches) zhStreamState.totalBatches = Number(payload.total_batches);
          if (payload && payload.total_chunks) zhStreamState.totalBatches = Number(payload.total_chunks);
          if (payload && payload.total_blocks) zhStreamState.totalBlocks = Number(payload.total_blocks);
          renderZhProgressBar();
        } else if (evName === 'chunk_done') {
          const bi = payload.chunk_index != null ? payload.chunk_index : payload.batch_index;
          const tb = payload.total_chunks != null ? payload.total_chunks : payload.total_batches;
          if (bi != null) zhStreamState.batchIndex = Number(bi);
          if (tb != null) zhStreamState.totalBatches = Number(tb);
          if (payload.done_blocks != null) zhStreamState.doneBlocks = Number(payload.done_blocks);
          if (payload.total_blocks != null) zhStreamState.totalBlocks = Number(payload.total_blocks);
          const deltaBlocks = (payload.blocks && typeof payload.blocks === 'object') ? payload.blocks : {};
          zhDoc.blocks = Object.assign({}, zhDoc.blocks || {}, deltaBlocks);
          if (payload.title) zhDoc.title = String(payload.title);
          if (payload.done_blocks != null) zhDoc.done_blocks = Number(payload.done_blocks);
          if (payload.total_blocks != null) zhDoc.total_blocks = Number(payload.total_blocks);
          if (Array.isArray(payload.refused_blocks)) zhDoc.refused_blocks = payload.refused_blocks.slice();
          if (Array.isArray(payload.failed_blocks)) zhDoc.failed_blocks = payload.failed_blocks.slice();
          zhDoc.status = 'partial';
          zhDoc.running = true;

          renderZhProgressBar();
          if (!hadZhBefore && hasZhBlocks()) {
            hadZhBefore = true;
            const anchor = captureScrollAnchor();
            renderZhTopCtrl();
            syncChapterHeading();
            renderBlocks();
            restoreScrollAnchor(anchor);
          } else {
            if (payload.title) syncChapterHeading();
            const changedIds = Object.keys(deltaBlocks);
            if (changedIds.length && effectiveZhView() !== 'orig') {
              patchBlocksInPlace(changedIds);
            }
          }
        } else if (evName === 'done') {
          gotDone = true;
          zhDoc = normalizeZhDoc(Object.assign({}, zhDoc, payload, { running: false }));
        } else if (evName === 'error') {
          throw new Error((payload && payload.error) || '翻译失败');
        }
      };

      while (true) {
        const { value, done } = await reader.read();
        if (done) break;
        rest += decoder.decode(value, { stream: true }).replace(/\r\n/g, '\n');
        let idx;
        while ((idx = rest.indexOf('\n\n')) >= 0) {
          const frame = rest.slice(0, idx);
          rest = rest.slice(idx + 2);
          dispatchSseFrame(frame, onEvent);
        }
      }
      rest += decoder.decode().replace(/\r\n/g, '\n');
      let idx;
      while ((idx = rest.indexOf('\n\n')) >= 0) {
        const frame = rest.slice(0, idx);
        rest = rest.slice(idx + 2);
        dispatchSseFrame(frame, onEvent);
      }
      if (rest.trim()) {
        dispatchSseFrame(rest, onEvent);
      }

      zhStreamState.running = false;
      zhStreamCtrl = null;
      await reloadCurrentChapterZh(true);
      await loadBookToc();
      if (gotDone) {
        const refCnt = (zhDoc.refused_blocks || []).length;
        const failCnt = (zhDoc.failed_blocks || []).length;
        if (zhDoc.status === 'ready') RD.toast('本章简体翻译完成');
        else if (refCnt || failCnt) RD.toast('翻译结束（拒译 ' + refCnt + ' 段 · 失败 ' + failCnt + ' 段，已保留原文）');
        else RD.toast('已暂停，进度已保存');
      }
    } catch (err) {
      zhStreamState.running = false;
      zhStreamCtrl = null;
      if (zhDoc) zhDoc.running = false;
      if (err && err.name === 'AbortError') {
        zhStreamState.error = '';
        RD.toast('已取消本章翻译，已完成段落已保留');
      } else {
        zhStreamState.error = (err && err.message) || '翻译失败';
        RD.toast(zhStreamState.error, true);
      }
      await reloadCurrentChapterZh(true);
      renderZhTopCtrl();
      renderZhProgressBar();
    }
  }

  async function cancelChapterZhTranslate(clear) {
    if (zhStreamCtrl) {
      try { zhStreamCtrl.abort(); } catch (e) {}
      zhStreamCtrl = null;
    }
    zhStreamState.running = false;
    try {
      const url = '/api/chapter/' + encodeURIComponent(UID) + '/' + encodeURIComponent(N) + '/zh-hans' + (clear ? '?clear=1' : '');
      await RD.api(url, { method: 'DELETE' });
      if (clear) {
        zhDoc = normalizeZhDoc(null);
        zhOrigExpanded.clear();
        zhStreamState.error = '';
        RD.toast('已清除本章简体译文');
        await reloadCurrentChapterZh(true);
        await loadBookToc();
      } else {
        if (zhDoc) zhDoc.running = false;
        renderZhTopCtrl();
        renderZhProgressBar();
      }
    } catch (err) {
      RD.toast((err && err.message) || '操作失败', true);
    }
  }

  async function openBookTranslateConfirm() {
    closeZhMenus();
    let est;
    try {
      est = await RD.api('/api/book/' + encodeURIComponent(UID) + '/zh-hans/estimate');
    } catch (err) {
      RD.toast((err && err.message) || '获取估算失败', true);
      return;
    }
    if (est && est.running) {
      zhBookStatus = Object.assign({}, zhBookStatus, est.book_status || { running: true });
      renderZhTopCtrl();
      renderZhProgressBar();
      startBookStatusPolling();
      RD.toast('全书翻译任务已在运行中');
      return;
    }
    const dlg = RD.mount('zh-book-dialog');
    const body = RD.mount('zh-book-dialog-body');
    const confirmBtn = RD.mount('btn-zh-dialog-confirm');
    if (!dlg || !body || !confirmBtn) return;

    const pending = Number(est.pending_chapters || 0);
    const total = Number(est.total_chapters || 0);
    const done = Number(est.done_chapters || 0);
    const chars = Number(est.pending_chars || 0);
    const chunks = Number(est.estimated_chunks || 0);
    const settings = RD.modelSettings();

    body.innerHTML =
      '<div class="zh-est-grid">' +
        '<div class="zh-est-cell"><b>' + RD.fmt(pending) + ' 章</b><span>待译（共 ' + RD.fmt(total) + ' · 已完 ' + RD.fmt(done) + '）</span></div>' +
        '<div class="zh-est-cell"><b>' + RD.fmt(chars) + '</b><span>预估待译字数</span></div>' +
        '<div class="zh-est-cell"><b>' + RD.fmt(chunks) + ' 批</b><span>预估模型请求</span></div>' +
      '</div>' +
      '<p class="zh-est-note">' +
        (pending > 0
          ? '将使用模型 <code>' + RD.esc(settings.model) + '</code> 在后台逐章翻译，已完成段落自动落盘，可随时取消并在下次继续。'
          : '全书章节均已完成翻译。若要覆盖重新翻译，点击下方「强制重译全书」。') +
      '</p>';
    confirmBtn.textContent = pending > 0 ? '开始后台翻译' : '强制重译全书';
    confirmBtn.dataset.force = pending > 0 ? '0' : '1';
    if (typeof dlg.showModal === 'function') dlg.showModal();
    else dlg.setAttribute('open', '');
  }

  function closeBookTranslateDialog() {
    const dlg = RD.mount('zh-book-dialog');
    if (!dlg) return;
    if (typeof dlg.close === 'function' && dlg.open) dlg.close();
    else dlg.removeAttribute('open');
  }

  async function startBookLlmTranslate(force) {
    closeBookTranslateDialog();
    const settings = RD.modelSettings();
    try {
      const res = await RD.api('/api/book/' + encodeURIComponent(UID) + '/zh-hans', {
        method: 'POST',
        body: { mode: 'llm', force: Boolean(force), model: settings.model, effort: settings.effort },
      });
      zhBookStatus = Object.assign({}, zhBookStatus, res, { running: Boolean(res.running !== false && res.async !== false) });
      zhBookLastDone = Number(zhBookStatus.done_chapters || 0);
      zhBookLastCur = zhBookStatus.current_chapter;
      renderZhTopCtrl();
      renderZhProgressBar();
      if (zhBookStatus.running) {
        startBookStatusPolling();
        RD.toast('已启动全书后台翻译');
      } else {
        await reloadCurrentChapterZh(true);
        await loadBookToc();
      }
    } catch (err) {
      RD.toast((err && err.message) || '启动全书翻译失败', true);
    }
  }

  async function cancelBookZhTranslate() {
    try {
      await RD.api('/api/book/' + encodeURIComponent(UID) + '/zh-hans', { method: 'DELETE' });
      RD.toast('已请求取消整书翻译');
      await pollBookStatusOnce();
    } catch (err) {
      RD.toast((err && err.message) || '取消失败', true);
    }
  }

  function stopBookStatusPolling() {
    if (zhBookPollTimer) {
      clearInterval(zhBookPollTimer);
      zhBookPollTimer = 0;
    }
  }

  async function pollBookStatusOnce() {
    let st;
    try {
      st = await RD.api('/api/book/' + encodeURIComponent(UID) + '/zh-hans/status');
    } catch (e) {
      return;
    }
    if (!st) return;
    const prevRunning = Boolean(zhBookStatus && zhBookStatus.running);
    const prevCur = zhBookLastCur;
    const prevDone = zhBookLastDone;
    zhBookStatus = st;
    const curNum = Number(data && data.chapter && data.chapter.n);
    const nextDone = Number(st.done_chapters || 0);
    const nextCur = st.current_chapter;

    renderZhTopCtrl();
    renderZhProgressBar();

    if (nextDone !== prevDone || nextCur !== prevCur) {
      zhBookLastDone = nextDone;
      zhBookLastCur = nextCur;
      if (prevDone >= 0) loadBookToc();
      if (prevCur != null && Number(prevCur) === curNum && Number(nextCur) !== curNum) {
        reloadCurrentChapterZh(true);
      }
    }

    if (!st.running) {
      stopBookStatusPolling();
      if (prevRunning) {
        await reloadCurrentChapterZh(true);
        await loadBookToc();
        if (st.status === 'ready' || st.status === 'completed' || st.status === 'done') {
          RD.toast('全书简体翻译已完成');
        } else if (st.status === 'cancelled') {
          RD.toast('已取消全书翻译');
        } else if (st.error) {
          RD.toast('全书翻译异常：' + st.error, true);
        }
      }
    }
  }

  function startBookStatusPolling() {
    if (zhBookPollTimer) return;
    zhBookPollTimer = setInterval(pollBookStatusOnce, 2000);
  }

  function bindZhGlobalEvents() {
    const fMenuEl = RD.mount('zh-foreign-menu');
    if (fMenuEl && Object.hasOwn(HTMLElement.prototype, 'popover')) {
      fMenuEl.addEventListener('toggle', (e) => {
        const fTrig = RD.mount('btn-zh-foreign-trigger');
        if (fTrig) fTrig.setAttribute('aria-expanded', String(e.newState === 'open'));
      });
    }
    document.addEventListener('click', (e) => {
      const segBtn = e.target.closest('#zh-top-ctrl [data-zh-view]');
      if (segBtn) {
        switchZhView(segBtn.getAttribute('data-zh-view'));
        return;
      }
      if (e.target.closest('#btn-zh-opencc-book')) {
        openBookOpenccConvert();
        return;
      }
      const foreignTrig = e.target.closest('#btn-zh-foreign-trigger');
      if (foreignTrig) {
        const menu = RD.mount('zh-foreign-menu');
        if (menu) {
          const isOpen = (typeof menu.matches === 'function' && menu.matches(':popover-open')) || menu.classList.contains(':popover-open');
          closeZhMenus();
          if (!isOpen) {
            openPopoverSafe(menu);
            positionMenuBelow(menu, foreignTrig);
            foreignTrig.setAttribute('aria-expanded', 'true');
          } else {
            foreignTrig.setAttribute('aria-expanded', 'false');
          }
        }
        return;
      }
      const moreTrig = e.target.closest('#btn-zh-more-trigger');
      if (moreTrig) {
        const menu = RD.mount('zh-more-menu');
        if (menu) {
          const isOpen = (typeof menu.matches === 'function' && menu.matches(':popover-open')) || menu.classList.contains(':popover-open');
          closeZhMenus();
          if (!isOpen) {
            renderZhMoreMenu();
            openPopoverSafe(menu);
            positionMenuBelow(menu, moreTrig);
          }
        }
        return;
      }
      if (e.target.closest('#btn-zh-top-continue')) {
        startChapterLlmTranslate(false);
        return;
      }
      if (e.target.closest('#btn-zh-top-cancel')) {
        cancelChapterZhTranslate(false);
        return;
      }
      if (e.target.closest('#btn-zh-translate-chapter')) {
        closeZhMenus();
        startChapterLlmTranslate(false);
        return;
      }
      if (e.target.closest('#btn-zh-translate-book')) {
        openBookTranslateConfirm();
        return;
      }
      const menuActBtn = e.target.closest('#zh-more-menu [data-zh-menu-act]');
      if (menuActBtn) {
        const act = menuActBtn.getAttribute('data-zh-menu-act');
        closeZhMenus();
        if (act === 'continue') startChapterLlmTranslate(false);
        else if (act === 'reconvert') {
          if ((zhDoc && zhDoc.method === 'opencc') || zhLang === 'zh-Hant') runManualOpenccChapter();
          else startChapterLlmTranslate(true);
        } else if (act === 'opencc-book') openBookOpenccConvert();
        else if (act === 'llm-book') openBookTranslateConfirm();
        else if (act === 'clear') cancelChapterZhTranslate(true);
        return;
      }
      if (e.target.closest('#btn-zh-dialog-close') || e.target.closest('#btn-zh-dialog-cancel')) {
        closeBookTranslateDialog();
        return;
      }
      const confBtn = e.target.closest('#btn-zh-dialog-confirm');
      if (confBtn) {
        startBookLlmTranslate(confBtn.dataset.force === '1');
        return;
      }
      if (!e.target.closest('#zh-foreign-menu') && !e.target.closest('#zh-more-menu')) {
        const fMenu = RD.mount('zh-foreign-menu');
        const mMenu = RD.mount('zh-more-menu');
        if (fMenu && (fMenu.classList.contains(':popover-open') || (fMenu.matches && fMenu.matches(':popover-open')))) {
          closePopoverSafe(fMenu);
          const fTrig = RD.mount('btn-zh-foreign-trigger');
          if (fTrig) fTrig.setAttribute('aria-expanded', 'false');
        }
        if (mMenu && (mMenu.classList.contains(':popover-open') || (mMenu.matches && mMenu.matches(':popover-open')))) {
          closePopoverSafe(mMenu);
        }
      }
    });
  }

  async function loadBookToc() {
    try {
      const res = await RD.api('/api/book/' + encodeURIComponent(UID));
      bookChapters = (res && res.chapters) || [];
      if (!bookProgress && res && res.book && res.book.reading_progress) {
        bookProgress = res.book.reading_progress;
        syncSpineStatusButton();
      }
      applyReadChaptersToToc();
      renderTocDrawer();
      renderChapterPager();
    } catch (e) {
      // Non-critical enhancement; ignore quietly if book TOC unavailable.
    }
  }

  RD.ready(async () => {
    RD.night();
    applyTypographyPrefs();
    zhViewPref = loadZhViewPref();
    try {
      data = await RD.api('/api/chapter/' + encodeURIComponent(UID) + '/' + encodeURIComponent(N));
    } catch (err) {
      RD.fail(RD.mount('wb-root'), err.message);
      return;
    }
    bookProgress = (data && data.reading_progress) || null;
    const resumeBlockId = (
      bookProgress &&
      Number(bookProgress.last_chapter) === Number(N) &&
      bookProgress.last_block_id
    ) ? String(bookProgress.last_block_id) : '';
    lastSyncedBlockId = resumeBlockId;
    zhLang = (data && data.language) || 'zh-Hans';
    zhDoc = normalizeZhDoc(data && data.zh_hans);
    cachedToolKeys = new Set(Array.isArray(data && data.cached_tools) ? data.cached_tools : []);
    const cmap = data && data.chapter_map;
    const hasMap = Boolean(cmap && cmap.supported !== false && (cmap.sections || []).length);
    spineTab = hasMap ? 'map' : 'toc';
    showMap = spineTab === 'map';
    showTerms = false;

    try {
      const cpRes = await RD.api('/api/chapter/' + encodeURIComponent(UID) + '/' + encodeURIComponent(N) + '/companion');
      companionDoc = (cpRes && cpRes.companion) || null;
    } catch (e) {
      companionDoc = null;
    }
    renderShell();
    renderZhTopCtrl();
    renderZhProgressBar();
    renderCompanionZhRefreshBanner();
    syncBlockLookup();
    mountCompanion();
    renderMapDrawer();
    renderBlocks();
    renderSelectionBarButtons();
    bindEvents();
    ignoreScrollUntil = Date.now() + 800;
    jumpToHash(true);
    if (!arrivalActive() && !location.hash && !quietResumeDone && resumeBlockId) {
      const resumeEl = document.getElementById('blk-' + resumeBlockId);
      if (resumeEl) {
        resumeEl.scrollIntoView({ behavior: 'auto', block: 'center' });
      }
      quietResumeDone = true;
    }
    updateScrollProgress();
    window.addEventListener('hashchange', () => jumpToHash(false));
    loadBookToc();
    if (data && (data.blocks || []).length) {
      recordChapterProgress(Number(N), resumeBlockId);
    }
    ensureArrivalHlConverted();
    if (zhLang === 'foreign' || (zhDoc && zhDoc.running)) {
      pollBookStatusOnce().then(() => {
        if (zhBookStatus && zhBookStatus.running) startBookStatusPolling();
      });
    }
  });
})();
