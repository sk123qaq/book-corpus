/* 伴读 · 三态一体化伴读面板（读前 / 读中 / 读后）
 * - 优先消费章节级精编稿（/api/chapter/<uid>/<n>/companion）
 * - 其他章节自动从 chapter_map + blocks 生成诚实、零 Bxx 的三态导读
 * - 对外不暴露任何内部块号（Bxx）；所有定位走 onJump(blockId, quoteText)
 */
(function () {
  const RD = (window.RD = window.RD || {});

  function esc(s) {
    return RD.esc ? RD.esc(s) : String(s == null ? '' : s).replace(/[&<>"']/g, (c) => (
      { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]
    ));
  }

  function cleanQuote(text, maxLen) {
    const raw = String(text || '').replace(/\s+/g, ' ').trim();
    if (!raw) return '';
    const limit = maxLen || 32;
    const parts = raw.split(/[。！？；]/).map((s) => s.trim()).filter(Boolean);
    for (const p of parts) {
      if (p.length >= 8 && p.length <= limit) return p;
    }
    const base = parts[0] || raw;
    return base.length > limit ? base.slice(0, limit) + '…' : base;
  }

  function buildBlockMetaMap(chapterData) {
    const blocks = (chapterData && chapterData.blocks) || [];
    const total = Math.max(1, blocks.length);
    const cmap = (chapterData && chapterData.chapter_map) || null;
    const bidToSec = {};
    if (cmap && Array.isArray(cmap.sections)) {
      cmap.sections.forEach((sec) => {
        (sec.block_ids || []).forEach((bid) => {
          bidToSec[bid] = sec.title || '';
        });
      });
    }
    const map = {};
    blocks.forEach((blk, idx) => {
      const bid = blk.id;
      if (!bid) return;
      map[bid] = {
        index: idx,
        pct: Math.max(1, Math.min(100, Math.round(((idx + 1) / total) * 100))),
        section: bidToSec[bid] || '',
        quote: cleanQuote(blk.text, 34),
      };
    });
    return map;
  }

  function synthesizeFallback(chapterData, metaMap) {
    const cmap = (chapterData && chapterData.chapter_map) || null;
    const sections = (cmap && cmap.supported !== false && Array.isArray(cmap.sections)) ? cmap.sections : [];
    const terms = (cmap && Array.isArray(cmap.terms)) ? cmap.terms : [];
    const blocks = (chapterData && chapterData.blocks) || [];

    if (!sections.length) {
      return {
        isFallback: true,
        genre_label: '自动骨架（尚未精编）',
        read_minutes: '按章节长度估算',
        pre: {
          opening: '本章尚未生成章节地图或精编伴读稿。你仍可直接阅读正文，或在「选段精读」中划词追问。',
          stops: [],
          questions: [],
          glossary: terms.slice(0, 3).map((t) => ({ term: t.term, def: t.definition, kind: 'context' })),
          scope_note: '未生成精编导读前，不做无依据的全局概括，以免脑补。',
        },
        during: {
          notes: [{
            block_ids: blocks.map((b) => b.id).filter(Boolean),
            title: '随文阅读',
            pct_label: '全章',
            action: '安静阅读',
            action_kind: 'context',
            move: '划选任意句子即可说透这句、查词义/译注、拆解前提或追问；右侧保留安静留白不打断心流。',
            terms: [],
            quotes: [],
            uncertain: '',
            next_tip: '左侧书脊可切换「本章小节」或「术语表」。',
          }],
        },
        post: {
          hooks: [],
          tensions: [],
          debunked: [],
          uncertainties: [],
        },
      };
    }

    const total = Math.max(1, blocks.length);
    const stopCount = Math.min(4, sections.length);
    const chunkSize = Math.ceil(sections.length / stopCount);
    const stops = [];
    for (let i = 0; i < sections.length; i += chunkSize) {
      const slice = sections.slice(i, i + chunkSize);
      const firstBid = (slice[0].block_ids || [])[0] || '';
      const lastBids = slice[slice.length - 1].block_ids || [];
      const lastBid = lastBids[lastBids.length - 1] || firstBid;
      const p1 = (metaMap[firstBid] && metaMap[firstBid].pct) || Math.round((i / sections.length) * 100);
      const p2 = (metaMap[lastBid] && metaMap[lastBid].pct) || Math.round(((i + slice.length) / sections.length) * 100);
      stops.push({
        title: slice.length === 1 ? slice[0].title : (slice[0].title + ' 等 ' + slice.length + ' 节'),
        pct_label: p1 + '–' + p2 + '%',
        pct_span: Math.max(10, p2 - p1),
        desc: slice[0].summary || (slice.map((s) => s.title).join(' → ')),
        block_id: firstBid,
      });
    }

    const notes = sections.map((sec) => {
      const bids = sec.block_ids || [];
      const first = bids[0] || '';
      const last = bids[bids.length - 1] || first;
      const p1 = (metaMap[first] && metaMap[first].pct) || 0;
      const p2 = (metaMap[last] && metaMap[last].pct) || p1;
      const secTerms = terms
        .filter((t) => t.source_block && bids.includes(t.source_block))
        .slice(0, 3)
        .map((t) => ({ key: t.term, kind: 'context', label: '章节术语', def: t.definition }));
      const coreNodes = (sec.nodes || []).filter((n) => n.importance === 'core' || n.hard_info);
      const quotes = (coreNodes.length ? coreNodes : (sec.nodes || [])).slice(0, 2).map((n) => {
        const target = (n.block_ids || bids)[0] || '';
        const q = metaMap[target] ? metaMap[target].quote : '';
        return q ? { block_id: target, text: q, note: n.summary || '' } : null;
      }).filter(Boolean);
      return {
        block_ids: bids,
        title: sec.title || '本节',
        pct_label: p1 === p2 ? (p1 + '%') : (p1 + '–' + p2 + '%'),
        action: coreNodes.length ? '核心推进' : '分节导览',
        action_kind: coreNodes.length ? 'primary' : 'context',
        move: sec.summary || ((sec.nodes && sec.nodes[0] && sec.nodes[0].summary) || '按原文推进，卡住时可划选追问。'),
        terms: secTerms,
        quotes,
        uncertain: '',
        next_tip: '',
      };
    });

    const ledger = sections.map((sec) => {
      const bids = sec.block_ids || [];
      const first = bids[0] || '';
      return {
        id: sec.id || '',
        title: sec.title || '',
        status: 'core',
        note: sec.summary || ('涵盖本节 ' + bids.length + ' 个正文段落。'),
        block_id: first,
      };
    });

    return {
      isFallback: true,
      genre_label: '章节地图自动合成',
      read_minutes: '约 ' + Math.max(5, Math.round((total * 320) / 500 / 1)) + ' 分钟',
      pre: {
        opening: '本章共 ' + sections.length + ' 节（由已有章节地图自动整理，尚未写入精编张力卡与辨伪）。先看清路标再开读。',
        stops,
        questions: [],
        glossary: terms.slice(0, 3).map((t) => ({ term: t.term, def: t.definition, kind: 'context' })),
        scope_note: '当前为自动骨架视图：只呈现章节地图已有信息，不做额外臆测。',
      },
      during: { notes },
      post: {
        hooks: [],
        tensions: [],
        debunked: [],
        uncertainties: [],
      },
    };
  }

  function kindCls(kind) {
    if (kind === 'quote') return 'cp-badge-quote';
    if (kind === 'uncertain') return 'cp-badge-uncertain';
    if (kind === 'rescued') return 'cp-badge-rescued';
    if (kind === 'err') return 'cp-badge-err';
    if (kind === 'context') return 'cp-badge-context';
    return 'cp-badge-primary';
  }

  const MARKS_PREF_KEY = 'reading-inline-marks';

  function loadMarksEnabled() {
    try { return localStorage.getItem(MARKS_PREF_KEY) !== '0'; } catch (e) { return true; }
  }

  function saveMarksEnabled(val) {
    try { localStorage.setItem(MARKS_PREF_KEY, val ? '1' : '0'); } catch (e) { /* ignore */ }
  }

  function normalizeTermKey(s) {
    return String(s || '').replace(/[\s·、，。；：“”"'`（）()]/g, '').toLowerCase();
  }

  function buildUnifiedGlossary(chapterData, companionDoc, termBadge) {
    const cmap = (chapterData && chapterData.chapter_map) || null;
    const curated = companionDoc && !companionDoc.stale ? companionDoc : null;
    const profMeta = (chapterData && chapterData.reading_profile) || {};
    const bgBadge = termBadge || profMeta.term_badge || '背景与术语';
    const conceptSet = new Set(
      ((curated && Array.isArray(curated.concept_terms)) ? curated.concept_terms : []).map(normalizeTermKey)
    );
    const byKey = new Map();

    function upsert(entry) {
      const name = String(entry.term || '').trim();
      const norm = normalizeTermKey(name);
      if (!norm) return;
      const incomingBlocks = Array.isArray(entry.blocks) ? entry.blocks.filter(Boolean) : [];
      if (!byKey.has(norm)) {
        byKey.set(norm, {
          term: name,
          def: String(entry.def || '').trim(),
          group: entry.group === 'concept' ? 'concept' : 'background',
          blocks: [...new Set(incomingBlocks)],
          noteIdx: typeof entry.noteIdx === 'number' ? entry.noteIdx : -1,
          badgeText: entry.badgeText || (entry.group === 'concept' ? '核心概念' : bgBadge),
          inlineAllowed: entry.inlineAllowed !== false,
          preferCurated: Boolean(entry.curated),
        });
        return;
      }
      const cur = byKey.get(norm);
      incomingBlocks.forEach((b) => {
        if (!cur.blocks.includes(b)) cur.blocks.push(b);
      });
      if (entry.curated && !cur.preferCurated) {
        if (entry.def) cur.def = String(entry.def).trim();
        cur.term = name;
        cur.preferCurated = true;
        if (entry.badgeText) cur.badgeText = entry.badgeText;
      } else if (!cur.def && entry.def) {
        cur.def = String(entry.def).trim();
      }
      if (typeof entry.noteIdx === 'number' && entry.noteIdx >= 0 && cur.noteIdx < 0) {
        cur.noteIdx = entry.noteIdx;
      }
      if (entry.group === 'concept' || conceptSet.has(norm)) {
        cur.group = 'concept';
      }
      if (entry.inlineAllowed === false) {
        cur.inlineAllowed = false;
      }
    }

    // 1. Curated companion terms (preferred definitions & station links)
    const notes = (curated && curated.during && Array.isArray(curated.during.notes))
      ? curated.during.notes
      : [];
    notes.forEach((note, nIdx) => {
      const bids = Array.isArray(note.block_ids) ? note.block_ids : [];
      (note.terms || []).forEach((t) => {
        if (!t || !t.key) return;
        const norm = normalizeTermKey(t.key);
        const isConcept = t.group === 'concept' || conceptSet.has(norm) || t.kind === 'quote' || t.inline === false;
        upsert({
          term: t.key,
          def: t.def || '',
          group: isConcept ? 'concept' : 'background',
          blocks: bids,
          noteIdx: nIdx,
          badgeText: t.label || (isConcept ? '核心概念' : bgBadge),
          inlineAllowed: !isConcept && t.inline !== false,
          curated: true,
        });
      });
    });

    // 2. Auto-extracted chapter_map terms (deduplicated & merged cleanly)
    const mapTerms = (cmap && cmap.supported !== false && Array.isArray(cmap.terms)) ? cmap.terms : [];
    mapTerms.forEach((t) => {
      if (!t || !t.term) return;
      const norm = normalizeTermKey(t.term);
      const isConcept = t.group === 'concept' || conceptSet.has(norm);
      upsert({
        term: t.term,
        def: t.definition || '',
        group: isConcept ? 'concept' : 'background',
        blocks: t.source_block ? [t.source_block] : [],
        noteIdx: -1,
        badgeText: isConcept ? '核心概念' : bgBadge,
        inlineAllowed: !isConcept,
        curated: false,
      });
    });

    return Array.from(byKey.values());
  }

  function createController(opts) {
    const container = opts.container;
    const onJump = opts.onJump || function () {};
    const onOpenDrawer = opts.onOpenDrawer || function () {};
    const onFocusGlossaryTerm = opts.onFocusGlossaryTerm || null;
    const onTimeline = opts.onTimeline || null;
    const onCompareContext = opts.onCompareContext || null;
    const onGenerate = opts.onGenerate || null;
    const onCancelGenerate = opts.onCancelGenerate || null;
    const genState = opts.genState || { loading: false, elapsedText: '', error: '' };
    const getReaderRoot = opts.getReaderRoot || function () { return typeof document !== 'undefined' ? document.getElementById('reader-body') : null; };
    const chapterData = opts.chapterData || {};
    const metaMap = buildBlockMetaMap(chapterData);
    const curated = opts.companion && !opts.companion.stale ? opts.companion : null;
    const isStale = Boolean(opts.companion && opts.companion.stale);
    const doc = curated || synthesizeFallback(chapterData, metaMap);
    const termBadge = (opts.profileLabels && opts.profileLabels.term_badge) || (chapterData.reading_profile && chapterData.reading_profile.term_badge) || '背景与术语';
    const unifiedGlossary = buildUnifiedGlossary(chapterData, opts.companion, termBadge);

    const state = {
      stage: opts.initialStage || 'pre', // 'pre' | 'during' | 'post'
      noteIdx: 0,
      quiet: false,
      marksEnabled: loadMarksEnabled(),
      focusedTerm: '',
      revealedHints: new Set(),
      followScroll: true,
    };

    let tipEl = null;

    function hideTip() {
      if (tipEl) tipEl.hidden = true;
    }

    function ensureTip() {
      if (typeof document === 'undefined') return null;
      if (tipEl && document.body.contains(tipEl)) return tipEl;
      tipEl = document.createElement('div');
      tipEl.className = 'cp-inline-tip';
      tipEl.setAttribute('role', 'tooltip');
      tipEl.hidden = true;
      document.body.appendChild(tipEl);
      document.addEventListener('keydown', (e) => {
        if (e.key === 'Escape') hideTip();
      });
      return tipEl;
    }

    function showTip(anchor, item) {
      const tip = ensureTip();
      if (!tip) return;
      tip.innerHTML =
        '<div class="cp-inline-tip-head">' +
          '<b>' + esc(item.labelText) + '</b>' +
          '<span class="cp-badge ' + kindCls(item.kind) + '">' + esc(item.badgeText) + '</span>' +
        '</div>' +
        '<p class="cp-inline-tip-def">' + esc(item.def) + '</p>' +
        '<div class="cp-inline-tip-foot">点击在伴读中展开</div>';
      tip.hidden = false;
      const r = anchor.getBoundingClientRect();
      const tr = tip.getBoundingClientRect();
      let top = r.top - tr.height - 8;
      if (top < 8) top = r.bottom + 8;
      const left = Math.max(8, Math.min(window.innerWidth - tr.width - 8, r.left + r.width / 2 - tr.width / 2));
      tip.style.top = top + 'px';
      tip.style.left = left + 'px';
    }

    function collectInlineSpecs() {
      // Single source of truth: inline dashed underlines come strictly from
      // deduplicated "背景词与典故" entries in buildUnifiedGlossary().
      const allBlocks = ((chapterData && chapterData.blocks) || []).map((b) => b.id).filter(Boolean);
      return unifiedGlossary
        .filter((item) => {
          if (item.group !== 'background' || item.inlineAllowed === false || !item.term) return false;
          const t = String(item.term).trim();
          return t.length >= 2 && t.length <= 10 && !/[，。；！？、：:,.!?]/.test(t);
        })
        .map((item) => ({
          needle: item.term,
          blockIds: item.blocks.length ? item.blocks : allBlocks,
          kind: 'context',
          badgeText: item.badgeText || termBadge,
          labelText: item.term,
          def: item.def || '',
          stage: item.noteIdx >= 0 ? 'during' : 'glossary',
          noteIdx: item.noteIdx,
          termKey: item.term,
        }));
    }

    function clearInlineMarks() {
      hideTip();
      if (typeof document === 'undefined') return;
      const root = getReaderRoot();
      if (!root) return;
      root.querySelectorAll('.cp-inline-mark').forEach((el) => {
        const parent = el.parentNode;
        if (!parent) return;
        parent.replaceChild(document.createTextNode(el.textContent || ''), el);
        parent.normalize();
      });
    }

    function wrapFirstTextMatch(blkEl, spec) {
      if (!blkEl || !spec.needle || spec.needle.length < 2) return false;
      const walker = document.createTreeWalker(blkEl, NodeFilter.SHOW_TEXT);
      let node;
      while ((node = walker.nextNode())) {
        const parentEl = node.parentElement;
        if (!parentEl || parentEl.closest('a, button, mark, code, .cp-inline-mark, .fn-ref')) continue;
        const val = node.nodeValue || '';
        const idx = val.indexOf(spec.needle);
        if (idx < 0) continue;
        const before = val.slice(0, idx);
        const after = val.slice(idx + spec.needle.length);
        const span = document.createElement('span');
        span.className = 'cp-inline-mark is-' + spec.kind;
        span.setAttribute('role', 'button');
        span.setAttribute('tabindex', '0');
        span.setAttribute('aria-label', spec.badgeText + '：' + spec.labelText);
        span.textContent = spec.needle;
        const activate = () => {
          hideTip();
          if (spec.stage === 'during' && spec.noteIdx >= 0) {
            onOpenDrawer();
            state.stage = 'during';
            state.noteIdx = spec.noteIdx;
            state.focusedTerm = spec.termKey || '';
            state.followScroll = false;
            render();
            if (state.focusedTerm) {
              const box = container.querySelector('.cp-term-box.is-focused');
              if (box && box.scrollIntoView) box.scrollIntoView({ behavior: 'smooth', block: 'center' });
            }
            setTimeout(() => { state.followScroll = true; }, 1200);
          } else if (onFocusGlossaryTerm) {
            onFocusGlossaryTerm(spec.termKey);
          } else {
            onOpenDrawer();
            state.stage = 'during';
            render();
          }
        };
        span.addEventListener('mouseenter', () => showTip(span, spec));
        span.addEventListener('mouseleave', hideTip);
        span.addEventListener('focus', () => showTip(span, spec));
        span.addEventListener('blur', hideTip);
        span.addEventListener('click', (e) => {
          e.stopPropagation();
          activate();
        });
        span.addEventListener('keydown', (e) => {
          if (e.key === 'Enter' || e.key === ' ') {
            e.preventDefault();
            activate();
          }
        });
        const frag = document.createDocumentFragment();
        if (before) frag.appendChild(document.createTextNode(before));
        frag.appendChild(span);
        if (after) frag.appendChild(document.createTextNode(after));
        node.parentNode.replaceChild(frag, node);
        return true;
      }
      return false;
    }

    function applyInlineMarks() {
      if (typeof document === 'undefined') return;
      clearInlineMarks();
      if (!state.marksEnabled) return;
      const root = getReaderRoot();
      if (!root) return;
      const specs = collectInlineSpecs();
      specs.forEach((spec) => {
        for (const bid of spec.blockIds) {
          const blk = document.getElementById('blk-' + bid);
          if (blk && wrapFirstTextMatch(blk, spec)) break;
        }
      });
    }

    function findNoteIndexForBlock(bid) {
      const notes = (doc.during && doc.during.notes) || [];
      if (!bid || !notes.length) return -1;
      for (let i = 0; i < notes.length; i++) {
        if (Array.isArray(notes[i].block_ids) && notes[i].block_ids.includes(bid)) return i;
      }
      return -1;
    }

    function setStage(stage, jumpTarget, quoteText) {
      state.stage = stage;
      if (jumpTarget) {
        const hit = findNoteIndexForBlock(jumpTarget);
        if (hit >= 0) state.noteIdx = hit;
      }
      render();
      if (jumpTarget) onJump(jumpTarget, quoteText || '');
    }

    function onActiveBlock(bid) {
      if (state.stage !== 'during' || !state.followScroll) return;
      const idx = findNoteIndexForBlock(bid);
      if (idx >= 0 && idx !== state.noteIdx) {
        state.noteIdx = idx;
        renderBodyOnly();
      }
    }

    function renderPre() {
      const pre = doc.pre || {};
      const stops = Array.isArray(pre.stops) ? pre.stops : [];
      const questions = Array.isArray(pre.questions) ? pre.questions : [];
      const glossary = Array.isArray(pre.glossary) ? pre.glossary : [];

      let html = '<div class="cp-stack">';

      if (isStale) {
        html += '<div class="cp-banner cp-badge-uncertain">检测到章节正文已更新，当前已回退为实时自动骨架。</div>';
      }

      if (pre.opening) {
        html +=
          '<div class="cp-card">' +
            '<div class="cp-kicker-row">' +
              '<span class="cp-kicker">开卷一句话</span>' +
              (doc.read_minutes ? '<span class="cp-muted">' + esc(doc.read_minutes) + '</span>' : '') +
            '</div>' +
            '<p class="cp-opening">' + esc(pre.opening) + '</p>' +
            (doc.genre_label ? '<div class="cp-meta-line"><span class="cp-badge cp-badge-context">' + esc(doc.genre_label) + '</span></div>' : '') +
          '</div>';
      }

      if (stops.length) {
        const bar = stops.map((s, i) =>
          '<i class="cp-seg-' + (i % 4) + '" style="flex:' + Math.max(8, Number(s.pct_span) || 25) + '" title="' + esc(s.title) + '"></i>'
        ).join('');
        html +=
          '<div class="cp-card">' +
            '<div class="cp-kicker-row"><span class="cp-kicker">阅读路标（顺着原书顺序）</span></div>' +
            '<div class="cp-prop-bar" aria-hidden="true">' + bar + '</div>' +
            '<div class="cp-stop-list">' +
              stops.map((s, i) =>
                '<button type="button" class="cp-stop" data-cp-jump="' + esc(s.block_id || '') + '" data-cp-stage="during">' +
                  '<div class="cp-stop-head">' +
                    '<span class="cp-stop-title">' + (i + 1) + '. ' + esc(s.title) + '</span>' +
                    '<span class="cp-muted cp-mono">' + esc(s.pct_label || '') + '</span>' +
                  '</div>' +
                  (s.desc ? '<p class="cp-stop-desc">' + esc(s.desc) + '</p>' : '') +
                '</button>'
              ).join('') +
            '</div>' +
          '</div>';
      }

      const people = Array.isArray(doc.people) ? doc.people.filter((p) => p && p.name) : [];
      const profMetaPre = (chapterData && chapterData.reading_profile) || {};
      const lblsPre = opts.profileLabels || profMetaPre;
      const peopleTitle = lblsPre.people_label || profMetaPre.people_label || '出场人物';
      if (people.length) {
        html +=
          '<div class="cp-card">' +
            '<div class="cp-kicker-row"><span class="cp-kicker">' + esc(peopleTitle) + '</span><span class="cp-muted">' + people.length + ' 位</span></div>' +
            '<div class="cp-people-list">' +
              people.map((p) =>
                '<button type="button" class="cp-person-row" data-cp-jump="' + esc(p.block_id || '') + '" data-cp-stage="during">' +
                  '<div class="cp-person-head">' +
                    '<b class="cp-person-name">' + esc(p.name) + '</b>' +
                    (p.stance ? '<span class="cp-badge cp-badge-context">' + esc(p.stance) + '</span>' : '') +
                  '</div>' +
                  (p.role ? '<p class="cp-person-role">' + esc(p.role) + '</p>' : '') +
                '</button>'
              ).join('') +
            '</div>' +
          '</div>';
      }

      if (questions.length) {
        const qBadge = lblsPre.questions_badge || profMetaPre.questions_badge || '先想再读';
        html +=
          '<div class="cp-card">' +
            '<div class="cp-kicker-row"><span class="cp-kicker">带着问题读</span><span class="cp-muted">' + esc(qBadge) + '</span></div>' +
            '<div class="cp-q-list">' +
              questions.map((item, i) => {
                const open = state.revealedHints.has(i);
                return (
                  '<div class="cp-q-item">' +
                    '<div class="cp-q-head">' +
                      '<span class="cp-q-txt">Q' + (i + 1) + ' · ' + esc(item.q) + '</span>' +
                      '<button type="button" class="cp-mini-btn" data-cp-hint="' + i + '">' + (open ? '收起' : '看线索') + '</button>' +
                    '</div>' +
                    (open
                      ? '<div class="cp-q-hint">' +
                          '<span>' + esc(item.hint || '') + '</span>' +
                          (item.block_id ? '<button type="button" class="cp-link-btn" data-cp-jump="' + esc(item.block_id) + '" data-cp-stage="during">定位 →</button>' : '') +
                        '</div>'
                      : '') +
                  '</div>'
                );
              }).join('') +
            '</div>' +
          '</div>';
      }

      if (glossary.length) {
        html +=
          '<div class="cp-card">' +
            '<div class="cp-kicker-row"><span class="cp-kicker">读前先认这几个词</span><span class="cp-badge cp-badge-context">伴读补充</span></div>' +
            '<ul class="cp-gloss-list">' +
              glossary.map((g) => '<li><b>' + esc(g.term) + '</b>：' + esc(g.def) + '</li>').join('') +
            '</ul>' +
          '</div>';
      }

      if (pre.scope_note) {
        html +=
          '<div class="cp-scope-note">' +
            '<b>诚实边界：</b>' + esc(pre.scope_note) +
          '</div>';
      }

      html +=
        '<button type="button" class="desk-primary-btn cp-cta" data-cp-go="during">' +
          '骨架看清了，进入「读中随查」 →' +
        '</button>';

      html += '</div>';
      return html;
    }

    function renderDuring() {
      const notes = (doc.during && doc.during.notes) || [];
      if (!notes.length) {
        return '<div class="cp-card"><p class="cp-muted">本章暂无随查卡片。划选正文可随时提问。</p></div>';
      }
      const idx = Math.max(0, Math.min(notes.length - 1, state.noteIdx));
      const n = notes[idx];

      let html = '<div class="cp-stack">';

      // Quiet toggles + epistemic legend
      html +=
        '<div class="cp-during-bar">' +
          '<div class="cp-legend-mini">' +
            '<span class="cp-badge cp-badge-quote">原话</span>' +
            '<span class="cp-badge cp-badge-uncertain">存疑</span>' +
            '<span class="cp-badge cp-badge-context">补充</span>' +
          '</div>' +
          '<div class="cp-bar-acts">' +
            '<button type="button" class="cp-mini-btn" data-cp-marks aria-pressed="' + state.marksEnabled + '" title="在正文中以细虚线标记需扫障的背景词">' +
              (state.marksEnabled ? '标线：开' : '标线：关') +
            '</button>' +
            '<button type="button" class="cp-mini-btn" data-cp-quiet aria-pressed="' + state.quiet + '">' +
              (state.quiet ? '极简' : '完整') +
            '</button>' +
          '</div>' +
        '</div>';

      // Note card
      const preGlossKeys = new Set(
        ((doc.pre && Array.isArray(doc.pre.glossary)) ? doc.pre.glossary : [])
          .map((g) => normalizeTermKey(g && g.term))
          .filter(Boolean)
      );
      const visibleTerms = Array.isArray(n.terms)
        ? n.terms.filter((t) => {
            const norm = normalizeTermKey(t && t.key);
            return norm && (!preGlossKeys.has(norm) || (state.focusedTerm && state.focusedTerm === t.key));
          })
        : [];
      html +=
        '<div class="cp-card cp-note-active">' +
          '<div class="cp-kicker-row">' +
            '<span class="cp-note-title">' + esc(n.title || '本节') + '</span>' +
            '<span class="cp-muted cp-mono">' + esc(n.pct_label || '') + '</span>' +
          '</div>' +
          '<div class="cp-meta-line">' +
            (n.action ? '<span class="cp-badge ' + kindCls(n.action_kind) + '">' + esc(n.action) + '</span>' : '') +
            '<span class="cp-muted">第 ' + (idx + 1) + ' / ' + notes.length + ' 站</span>' +
          '</div>' +
          (n.move ? '<div class="cp-sub-sec"><div class="cp-sub-lbl">本节脉络</div><p class="cp-body">' + esc(n.move) + '</p></div>' : '') +
          (!state.quiet && visibleTerms.length
            ? '<div class="cp-sub-sec"><div class="cp-sub-lbl">卡点扫障</div>' +
                '<div class="cp-term-list">' +
                  visibleTerms.map((t) =>
                    '<div class="cp-term-box' + (state.focusedTerm && state.focusedTerm === t.key ? ' is-focused' : '') + '">' +
                      '<div class="cp-kicker-row"><b>' + esc(t.key) + '</b><span class="cp-badge ' + kindCls(t.kind) + '">' + esc(t.label || '伴读补充') + '</span></div>' +
                      '<p class="cp-body-sm">' + esc(t.def) + '</p>' +
                    '</div>'
                  ).join('') +
                '</div></div>'
            : '') +
          (n.uncertain
            ? '<div class="cp-caution"><b>作者保留态度提醒：</b>' + esc(n.uncertain) + '</div>'
            : '') +
          (Array.isArray(n.quotes) && n.quotes.length
            ? '<div class="cp-sub-sec"><div class="cp-sub-lbl">原味原句（点击跳原文并高亮）</div>' +
                '<ul class="cp-quote-list">' +
                  n.quotes.map((q) =>
                    '<li>' +
                      '<button type="button" class="cp-quote-btn" data-cp-jump="' + esc(q.block_id || '') + '" data-cp-quote="' + esc(q.text || '') + '">“' + esc(q.text) + '”</button>' +
                      (q.note ? '<div class="cp-muted">' + esc(q.note) + '</div>' : '') +
                    '</li>'
                  ).join('') +
                '</ul></div>'
            : '') +
          (!state.quiet && n.next_tip
            ? '<div class="cp-next-tip"><b>往下读留意：</b>' + esc(n.next_tip) + '</div>'
            : '') +
          '<div class="cp-pager">' +
            '<button type="button" class="cp-mini-btn" data-cp-step="' + (idx - 1) + '"' + (idx === 0 ? ' disabled' : '') + '>← 上一站</button>' +
            (idx < notes.length - 1
              ? '<button type="button" class="cp-mini-btn" data-cp-step="' + (idx + 1) + '">下一站 →</button>'
              : '<button type="button" class="cp-mini-btn cp-mini-primary" data-cp-go="post">去读后复盘 →</button>') +
          '</div>' +
        '</div>';

      // Compact index jumper (no Bxx!)
      if (notes.length > 1) {
        html +=
          '<div class="cp-dots-nav" role="group" aria-label="快速切换随查站">' +
            notes.map((it, i) =>
              '<button type="button" class="cp-nav-chip' + (i === idx ? ' active' : '') + '" data-cp-step="' + i + '" title="' + esc(it.title) + '">' +
                (i + 1) + ' ' + esc(it.title || '') +
              '</button>'
            ).join('') +
          '</div>';
      }

      html += '</div>';
      return html;
    }

    function renderPost() {
      const post = doc.post || {};
      const hooks = Array.isArray(post.hooks) ? post.hooks : [];
      const tensions = Array.isArray(post.tensions) ? post.tensions : [];
      const debunked = Array.isArray(post.debunked) ? post.debunked : [];
      const uncertainties = Array.isArray(post.uncertainties) ? post.uncertainties : [];

      let html = '<div class="cp-stack">';

      const profMeta = (chapterData && chapterData.reading_profile) || {};
      const lbls = opts.profileLabels || profMeta;
      const hasTensionsLabel = Object.prototype.hasOwnProperty.call(lbls, 'tensions_label')
        || Object.prototype.hasOwnProperty.call(profMeta, 'tensions_label');
      const tensionsTitle = Object.prototype.hasOwnProperty.call(lbls, 'tensions_label')
        ? lbls.tensions_label
        : (Object.prototype.hasOwnProperty.call(profMeta, 'tensions_label')
            ? profMeta.tensions_label
            : (profMeta.read_type === 'history' ? '核心张力对决' : '核心张力'));
      const showTensions = tensions.length && (!hasTensionsLabel || Boolean(tensionsTitle));

      const showCoreThesis = Boolean(
        Object.prototype.hasOwnProperty.call(lbls, 'show_core_thesis')
          ? lbls.show_core_thesis
          : profMeta.show_core_thesis
      );
      const showEvidenceNote = Boolean(
        Object.prototype.hasOwnProperty.call(lbls, 'show_evidence_note')
          ? lbls.show_evidence_note
          : profMeta.show_evidence_note
      );
      const coreThesis = showCoreThesis ? String(post.core_thesis || '').trim() : '';
      const coreThesisLabel = lbls.core_thesis_label || profMeta.core_thesis_label || '核心论点';
      const evidenceNoteLabel = lbls.evidence_note_label || profMeta.evidence_note_label || '证据与方法';
      const evidenceMethodLabel = lbls.evidence_method_label || profMeta.evidence_method_label || '主要证据与方法';
      const evidenceLimitsLabel = lbls.evidence_limits_label || profMeta.evidence_limits_label || '识别与样本局限';
      const ev = (showEvidenceNote && post.evidence && typeof post.evidence === 'object') ? post.evidence : null;
      const evMethod = ev ? String(ev.method || '').trim() : '';
      const evLimits = ev && Array.isArray(ev.limits) ? ev.limits.filter(Boolean) : [];
      const hasEvidence = Boolean(evMethod || evLimits.length);

      const hasDebunkedLabel = Object.prototype.hasOwnProperty.call(lbls, 'debunked_label')
        || Object.prototype.hasOwnProperty.call(profMeta, 'debunked_label');
      const debunkedTitle = Object.prototype.hasOwnProperty.call(lbls, 'debunked_label')
        ? lbls.debunked_label
        : (Object.prototype.hasOwnProperty.call(profMeta, 'debunked_label')
            ? profMeta.debunked_label
            : (profMeta.read_type === 'history' ? '史料辨伪' : '误区澄清'));
      const debunkedBadge = lbls.debunked_badge || profMeta.debunked_badge || '作者实证';
      const hasUncertainLabel = Object.prototype.hasOwnProperty.call(lbls, 'uncertain_label')
        || Object.prototype.hasOwnProperty.call(profMeta, 'uncertain_label');
      const uncertainTitle = Object.prototype.hasOwnProperty.call(lbls, 'uncertain_label')
        ? lbls.uncertain_label
        : (Object.prototype.hasOwnProperty.call(profMeta, 'uncertain_label')
            ? profMeta.uncertain_label
            : '作者没下死话的地方');
      const showDebunked = debunked.length && (!hasDebunkedLabel || Boolean(debunkedTitle));
      const showUncertain = uncertainties.length && (!hasUncertainLabel || Boolean(uncertainTitle));

      if (!coreThesis && !hooks.length && !showTensions && !showDebunked && !hasEvidence && !showUncertain) {
        html += '<div class="cp-card"><p class="cp-body-sm cp-muted">本章暂无精编复盘卡片；可在「读中」回看各节脉络，或划选正文向伴读追问。</p></div>';
      }

      if (coreThesis) {
        html +=
          '<div class="cp-card">' +
            '<div class="cp-kicker-row"><span class="cp-kicker">' + esc(coreThesisLabel) + '</span><span class="cp-badge cp-badge-primary">全章主旨</span></div>' +
            '<p class="cp-opening">' + esc(coreThesis) + '</p>' +
          '</div>';
      }

      if (hooks.length) {
        html +=
          '<div class="cp-card">' +
            '<div class="cp-kicker-row"><span class="cp-kicker">三天后还能记住的锚点</span></div>' +
            '<div class="cp-hook-list">' +
              hooks.map((h) =>
                '<div class="cp-hook-item">' +
                  '<span class="cp-badge ' + kindCls(h.kind) + '">' + esc(h.kind_label || '') + '</span>' +
                  '<p class="cp-hook-head">' + esc(h.headline) + '</p>' +
                  (h.quote
                    ? '<button type="button" class="cp-quote-btn" data-cp-jump="' + esc(h.block_id || '') + '" data-cp-quote="' + esc(h.quote) + '">“' + esc(h.quote) + '”</button>'
                    : '') +
                  (h.section_label ? '<div class="cp-muted">' + esc(h.section_label) + '</div>' : '') +
                '</div>'
              ).join('') +
            '</div>' +
          '</div>';
      }

      if (showTensions) {
        html +=
          '<div class="cp-section-lbl">' + esc(tensionsTitle) + '</div>' +
          tensions.map((t) =>
            '<div class="cp-card cp-tension">' +
              '<div class="cp-kicker-row"><b class="cp-tension-title">' + esc(t.title) + '</b><span class="cp-badge ' + kindCls(t.tag_kind) + '">' + esc(t.tag || '') + '</span></div>' +
              '<div class="cp-tension-side"><b>' + esc(t.left_title) + '</b><p>' + esc(t.left_body) + '</p></div>' +
              '<div class="cp-tension-vs">VS</div>' +
              '<div class="cp-tension-side"><b>' + esc(t.right_title) + '</b><p>' + esc(t.right_body) + '</p></div>' +
              '<div class="cp-tension-foot">' +
                '<span>' + esc(t.deadlock || '') + '</span>' +
                (t.block_id ? '<button type="button" class="cp-link-btn" data-cp-jump="' + esc(t.block_id) + '">核对原文 →</button>' : '') +
              '</div>' +
            '</div>'
          ).join('');
      }

      const hasPostToolsProp = Object.prototype.hasOwnProperty.call(opts, 'postTools');
      const postTools = hasPostToolsProp
        ? (Array.isArray(opts.postTools) ? opts.postTools : [])
        : (Array.isArray(profMeta.post_tools) ? profMeta.post_tools : []);

      if (showDebunked) {
        html +=
          '<div class="cp-card">' +
            '<div class="cp-kicker-row"><span class="cp-kicker">' + esc(debunkedTitle) + '</span><span class="cp-badge cp-badge-quote">' + esc(debunkedBadge) + '</span></div>' +
            '<div class="cp-item-stack">' +
              debunked.map((d) =>
                '<div class="cp-sub-box">' +
                  '<b>' + esc(d.claim) + '</b>' +
                  '<p class="cp-body-sm">' + esc(d.finding) + '</p>' +
                  (d.quote ? '<button type="button" class="cp-quote-btn" data-cp-jump="' + esc(d.block_id || '') + '" data-cp-quote="' + esc(d.quote) + '">“' + esc(d.quote) + '”</button>' : '') +
                '</div>'
              ).join('') +
            '</div>' +
          '</div>';
      }

      if (hasEvidence) {
        html +=
          '<div class="cp-card">' +
            '<div class="cp-kicker-row"><span class="cp-kicker">' + esc(evidenceNoteLabel) + '</span><span class="cp-badge cp-badge-context">审视提示</span></div>' +
            '<div class="cp-item-stack">' +
              (evMethod
                ? '<div class="cp-sub-box"><div class="cp-kicker-row"><b>' + esc(evidenceMethodLabel) + '</b><span class="cp-badge cp-badge-quote">原文</span></div><p class="cp-body-sm">' + esc(evMethod) + '</p></div>'
                : '') +
              (evLimits.length
                ? '<div class="cp-sub-box"><div class="cp-kicker-row"><b>' + esc(evidenceLimitsLabel) + '</b><span class="cp-badge cp-badge-uncertain">补充</span></div>' +
                  '<ul class="cp-gloss-list">' + evLimits.map((x) => '<li>' + esc(x) + '</li>').join('') + '</ul></div>'
                : '') +
            '</div>' +
          '</div>';
      }

      if (showUncertain) {
        html +=
          '<div class="cp-card">' +
            '<div class="cp-kicker-row"><span class="cp-kicker">' + esc(uncertainTitle) + '</span><span class="cp-badge cp-badge-uncertain">作者保留</span></div>' +
            '<div class="cp-item-stack">' +
              uncertainties.map((u) =>
                '<div class="cp-sub-box">' +
                  '<b>' + esc(u.topic) + '</b>' +
                  '<p class="cp-body-sm">' + esc(u.note) + '</p>' +
                  (u.quote ? '<button type="button" class="cp-quote-btn" data-cp-jump="' + esc(u.block_id || '') + '" data-cp-quote="' + esc(u.quote) + '">“' + esc(u.quote) + '”</button>' : '') +
                '</div>'
              ).join('') +
            '</div>' +
          '</div>';
      }

      if (postTools.length && opts.onRunPostTool) {
        html +=
          '<div class="cp-tools-row" role="group" aria-label="全章按需工具">' +
            postTools.map((tool, i) =>
              '<button type="button" class="cp-tool-btn" data-cp-tool-idx="' + i + '">' + esc(tool.label || tool.key || '') + '</button>'
            ).join('') +
          '</div>';
      } else if (!hasPostToolsProp && (onTimeline || onCompareContext)) {
        html +=
          '<div class="cp-tools-row" role="group" aria-label="全章按需工具">' +
            (onTimeline
              ? '<button type="button" class="cp-tool-btn" data-cp-timeline>时间轴</button>'
              : '') +
            (onCompareContext
              ? '<button type="button" class="cp-tool-btn" data-cp-compare>他书对照</button>'
              : '') +
          '</div>';
      }

      if (post.scope_note) {
        html +=
          '<details class="cp-scope-fold">' +
            '<summary>内容范围说明</summary>' +
            '<p>' + esc(post.scope_note) + '</p>' +
          '</details>';
      }

      html += '</div>';
      return html;
    }

    function renderGenBanner() {
      if (!onGenerate) return '';
      if (genState.loading) {
        return (
          '<div class="cp-gen-card cp-gen-loading" aria-busy="true">' +
            '<div class="cp-gen-head">' +
              '<span class="spine-pulse-dot" aria-hidden="true"></span>' +
              '<strong>正在生成三态伴读…</strong>' +
            '</div>' +
            '<p class="cp-muted"><span id="cp-gen-elapsed">' + esc(genState.elapsedText || '正在请求模型…') + '</span> · 通常需 30–90 秒，可继续阅读</p>' +
            (onCancelGenerate ? '<button type="button" class="cp-mini-btn" data-cp-cancel-gen>取消生成</button>' : '') +
          '</div>'
        );
      }
      if (!curated) {
        return (
          '<div class="cp-gen-card">' +
            '<div class="cp-gen-head"><strong>' + (isStale ? '章节正文已更新，需重新生成' : '本章尚未生成精编三态伴读') + '</strong></div>' +
            '<p class="cp-body-sm">一次生成「读前骨架 · 读中随查 · 读后复盘」，并同步补全术语表与正文细虚线。</p>' +
            (genState.error ? '<p class="spine-error-note">' + esc(genState.error) + '</p>' : '') +
            '<button type="button" class="desk-primary-btn cp-gen-btn" data-cp-gen="' + (isStale ? '1' : '0') + '">' +
              (genState.error ? '重试生成三态伴读 →' : '生成三态伴读 →') +
            '</button>' +
          '</div>'
        );
      }
      return '';
    }

    function bindBody(bodyEl) {
      bodyEl.querySelectorAll('[data-cp-gen]').forEach((btn) => {
        btn.addEventListener('click', () => {
          const force = btn.getAttribute('data-cp-gen') === '1';
          if (onGenerate) onGenerate(force);
        });
      });
      bodyEl.querySelectorAll('[data-cp-cancel-gen]').forEach((btn) => {
        btn.addEventListener('click', () => {
          if (onCancelGenerate) onCancelGenerate();
        });
      });
      bodyEl.querySelectorAll('[data-cp-go]').forEach((btn) => {
        btn.addEventListener('click', () => setStage(btn.getAttribute('data-cp-go')));
      });
      bodyEl.querySelectorAll('[data-cp-tool-idx]').forEach((btn) => {
        btn.addEventListener('click', () => {
          const i = Number(btn.getAttribute('data-cp-tool-idx'));
          const profMeta = (chapterData && chapterData.reading_profile) || {};
          const list = Object.prototype.hasOwnProperty.call(opts, 'postTools')
            ? (Array.isArray(opts.postTools) ? opts.postTools : [])
            : (Array.isArray(profMeta.post_tools) ? profMeta.post_tools : []);
          const tool = list[i];
          if (tool && opts.onRunPostTool) opts.onRunPostTool(tool);
        });
      });
      bodyEl.querySelectorAll('[data-cp-timeline]').forEach((btn) => {
        btn.addEventListener('click', () => {
          if (onTimeline) onTimeline();
        });
      });
      bodyEl.querySelectorAll('[data-cp-compare]').forEach((btn) => {
        btn.addEventListener('click', () => {
          if (onCompareContext) onCompareContext();
        });
      });
      bodyEl.querySelectorAll('[data-cp-hint]').forEach((btn) => {
        btn.addEventListener('click', () => {
          const i = Number(btn.getAttribute('data-cp-hint'));
          if (state.revealedHints.has(i)) state.revealedHints.delete(i);
          else state.revealedHints.add(i);
          renderBodyOnly();
        });
      });
      bodyEl.querySelectorAll('[data-cp-quiet]').forEach((btn) => {
        btn.addEventListener('click', () => {
          state.quiet = !state.quiet;
          renderBodyOnly();
        });
      });
      bodyEl.querySelectorAll('[data-cp-marks]').forEach((btn) => {
        btn.addEventListener('click', () => {
          state.marksEnabled = !state.marksEnabled;
          saveMarksEnabled(state.marksEnabled);
          applyInlineMarks();
          renderBodyOnly();
        });
      });
      bodyEl.querySelectorAll('[data-cp-step]').forEach((btn) => {
        btn.addEventListener('click', () => {
          const next = Number(btn.getAttribute('data-cp-step'));
          const notes = (doc.during && doc.during.notes) || [];
          if (next < 0 || next >= notes.length) return;
          state.noteIdx = next;
          state.followScroll = false;
          renderBodyOnly();
          const target = (notes[next].block_ids || [])[0];
          if (target) onJump(target, '');
          setTimeout(() => { state.followScroll = true; }, 1200);
        });
      });
      bodyEl.querySelectorAll('[data-cp-jump]').forEach((btn) => {
        btn.addEventListener('click', () => {
          const bid = btn.getAttribute('data-cp-jump');
          const quote = btn.getAttribute('data-cp-quote') || '';
          const nextStage = btn.getAttribute('data-cp-stage') || '';
          if (nextStage && nextStage !== state.stage) {
            setStage(nextStage, bid, quote);
          } else if (bid) {
            const hit = findNoteIndexForBlock(bid);
            if (hit >= 0 && state.stage === 'during') {
              state.noteIdx = hit;
              renderBodyOnly();
            }
            onJump(bid, quote);
          }
        });
      });
    }

    function renderBodyOnly() {
      const bodyEl = container.querySelector('.cp-body-wrap');
      if (!bodyEl) return;
      const banner = renderGenBanner();
      const stageHtml = state.stage === 'pre' ? renderPre() : (state.stage === 'during' ? renderDuring() : renderPost());
      const regenFoot = (onGenerate && curated && !genState.loading && state.stage !== 'during')
        ? '<div class="cp-regen-foot"><button type="button" class="cp-link-btn" data-cp-gen="1">↻ 重新生成三态伴读</button></div>'
        : '';
      bodyEl.innerHTML = banner + stageHtml + regenFoot;
      bindBody(bodyEl);
    }

    function render() {
      container.innerHTML =
        '<div class="cp-tabs" role="tablist" aria-label="三态伴读">' +
          '<button type="button" role="tab" class="cp-tab" data-cp-tab="pre" aria-selected="' + (state.stage === 'pre') + '">① 读前</button>' +
          '<button type="button" role="tab" class="cp-tab" data-cp-tab="during" aria-selected="' + (state.stage === 'during') + '">② 读中</button>' +
          '<button type="button" role="tab" class="cp-tab" data-cp-tab="post" aria-selected="' + (state.stage === 'post') + '">③ 读后</button>' +
        '</div>' +
        '<div class="cp-body-wrap"></div>';

      const tabs = Array.from(container.querySelectorAll('.cp-tab'));
      tabs.forEach((tab, idx) => {
        tab.addEventListener('click', () => {
          state.stage = tab.getAttribute('data-cp-tab');
          render();
        });
        tab.addEventListener('keydown', (e) => {
          if (e.key === 'ArrowRight' || e.key === 'ArrowLeft') {
            e.preventDefault();
            const next = tabs[(idx + (e.key === 'ArrowRight' ? 1 : tabs.length - 1)) % tabs.length];
            next.focus();
            next.click();
          }
        });
      });

      renderBodyOnly();
    }

    render();

    return {
      setStage,
      onActiveBlock,
      applyInlineMarks,
      clearInlineMarks,
      glossary: unifiedGlossary,
      metaMap,
      isCurated: Boolean(curated),
      destroy() {
        clearInlineMarks();
        container.innerHTML = '';
      },
    };
  }

  RD.companion = {
    createController,
    buildBlockMetaMap,
    buildUnifiedGlossary,
  };
})();
