# book-corpus

本地私有电子书库与正文伴读工作台：提供 **Linux 原生 Qt 6 / QML 桌面应用（`book-corpus-desktop`）** 与离线 CLI/Web 工具链，把多种格式的电子书统一拆成可检索的章节 Markdown，跨书问答带逐字引文直跳原文，阅读时按需展开结构蓝图与随文伴读。

[为什么做](#为什么做) · [下载安装](#下载安装) · [功能展示](#功能展示) · [让 Agent 帮你安装](#让-agent-帮你安装) · [完整使用指南](docs/使用指南.md)

> 仓库只包含代码、原生桌面应用、本地页面与文档，不含任何书的正文。所有书籍、索引、对话与笔记都留在你自己的本地工作区，单进程网关与本地服务默认只监听 `127.0.0.1`。

---

## 为什么做

电子书越攒越多，真正想读书或查资料时往往卡在下面几件事：

1. **书囤了一硬盘，格式杂、合集混装，越理越乱**
   EPUB、MOBI、AZW3、纯文本或扫描版 PDF、Word/PPT 文档散在各处，一本多卷合集拆不开、目录对不上，靠手工改名和建文件夹很难长期维持。
2. **记得读过某个观点，就是翻不到出处**
   文件管理器搜不到书内段落，普通关键词检索一换说法就漏检；想跨几十本、上千本书对比不同作者怎么说同一个概念，成本极高。
3. **直接问大模型容易编造，没法核对原书**
   通用对话没有逐字引文和章节锚点，既看不出哪句是原意、哪句是发挥，也跳不回原书上下文继续读。
4. **大部头读不透，切换工具查资料打断心流**
   历史、哲学、文学、社科、科学书各自的脉络抓法不同；外部笔记脱离段落，过几天回头看早已忘了当初针对哪句话发的问。
5. **流水线脚本一断，书架、全文与向量索引就不同步**
   新书入库、改分类、拆章、OCR 或退库之后，若漏跑某一步建库命令，前台看到的书目和实际可搜内容就会脱节。

`book-corpus` 把「收书整理 → 跨书溯源问答 → 原文伴读拆解」串成同一条本地闭环。

---

## 下载安装

推荐直接前往 [GitHub Releases](https://github.com/sk123qaq/book-corpus/releases/latest) 下载最新的 Linux 原生桌面应用安装包与 `SHA256SUMS.txt`：

- **Arch / Omarchy Linux**：

  ```bash
  sudo pacman -U book-corpus-desktop-*-x86_64.pkg.tar.zst
  ```

- **Fedora**：

  ```bash
  sudo dnf install ./book-corpus-desktop-*.x86_64.rpm
  ```

安装完成后即可从应用启动器打开，或运行 `book-corpus-desktop --check` 做无界面自检。源码打包与本机开发构建说明见 [packaging/README.md](packaging/README.md)。

---

## 功能展示

### 1. 原生操作台 — 七大模块收管、台账与事件驱动同步

![book-corpus 原生桌面应用操作台演示](docs/assets/ops-demo.webp)

- **柔光原生 Qt 6 / QML 桌面体验**：单一 `book-corpus serve` 后端进程驱动，开箱集成总览、新书入库、书目与分类、正文生产、同步与维护、移动互联、任务与日志七个模块。
- **多格式入库与 PDF 分诊**：收管 `epub / mobi / azw3 / pdf / txt / md / docx / xlsx / pptx`；PDF 自动分诊文本层与扫描件，按需调用云端 OCR 转写。
- **事件驱动自动增量同步**：入库、改分类、拆章、文档转换或退库后，后台自动接力重建元数据、FTS5 全文索引、向量索引与体检缓存。
- **移动互联协同**：内置二维码配对与推书队列，可直连 Android 端 [伴读 BanRead](https://github.com/sk123qaq/banread-android) 互传离线伴读包（`.bcbook` / `.bcnote`）并汇总阅读进度分片。

---

### 2. 今日概览、找一段与往期日课 — 跨书逐字引文直跳原文

![book-corpus 原生桌面应用首页、检索与日课演示](docs/assets/search-demo.webp)

- **统一今日概览**：一屏掌握可读藏书、累计章节、正文字数、今日日课与书架速览，支持 `Ctrl+K` 命令面板快速跳转。
- **混合检索与逐字溯源**：BM25（CJK bigram）+ 块向量 RRF 融合（可选交叉编码器精排）；五阶段链路透明可查，回答引文保留章节与行号，点击直接回到原文段落。
- **流式问答与往期日课**：支持多轮会话、思考档位切换、可中断续答与 MD/DOCX 导出；按日生成精选日课（`book-corpus daily`），一键在伴读中打开原文。

---

### 3. 翻开书与伴读工作台 — 书架、全库书目与随文旁批

![book-corpus 原生桌面应用书架与书目演示](docs/assets/reading-demo.webp)

- **原生书架与多维书目**：自动记录续读进度，按书名、作者、分类与编号实时筛选，支持一键翻开章节阅读。
- **100% 原文直出与章节轨**：自动解析转档脚注，支持章内跳转一键回跳正文，以及跨文件注释直达目标章节。
- **7 类阅读视角 × 19 种结构蓝图**：按书目学科自动匹配历史、哲学、文学、科学、社科、实用、图册视角，宽屏图表支持缩放与节点回跳原文，配合划词伴读与段落旁批。

---

### 命令行工具 `book-corpus`

提供 `init` / `sample` / `ingest` / `library` / `index` / `embed` / `search` / `query` / `daily` / `doctor` / `verify` 全套离线与流水线命令，并内置 `book-corpus-qa`、`ebook-to-md` 等 Agent 技能。

---

## 让 Agent 帮你安装（源码 / CLI 方式）

如果你想从源码运行 CLI 或本地 Web 工作台，把下面这段提示词直接复制给你的编程 Agent（如 Claude Code、Codex、Cursor、OpenCode、Pi 或 Antigravity），它会先检查本机环境，再向你确认两个选项后自动完成安装与初始化：

```markdown
请帮我安装并初始化 book-corpus 本地电子书库工具：

1. 如果当前目录还不是 book-corpus 仓库，先询问我存放代码的路径并执行 `git clone https://github.com/sk123qaq/book-corpus.git`。
2. 先完整阅读仓库里的 `docs/使用指南.md`（特别是「装」「准备语料」「常用命令」「配置与密钥」几节），按文档里的准确命令操作，不要自己猜参数。
3. 检查系统依赖与工具是否就绪：`python3`（>=3.11）、`git`、`uv`、`rg`（ripgrep）、`calibre`（`ebook-convert`）、`poppler`（`pdfinfo`/`pdftoppm`）、`pi` CLI；如有缺失，给出对应操作系统的一行安装命令或帮我补齐。
4. 在写入本地文件之前，先向我确认两件事：
   - 我的本地电子书工作区准备放在哪个目录（例如 `~/书库`）？
   - 现在是否需要先配置大模型 API Key，还是先装好离线体验样书与检索？
5. 按我的确认执行安装（`uv tool install .` 或 `uv sync --frozen`）、创建工作区（`book-corpus init <工作区目录>`）、装入内置公有领域样书体验（`book-corpus sample --root <工作区目录>`），并运行 `book-corpus doctor --root <工作区目录>` 核对状态。
6. 如有配置密钥，帮我跑通 `book-corpus model check`；最后在工作区启动统一入口首页 `uv run --frozen python apps/home/server.py --root <工作区目录>`，告诉我浏览器打开地址和下一步怎么导入自己的电子书。
```

如果你想自己手动一步步部署、导入书库、配置 OCR / 向量检索或查看全部命令参数，请直接阅读 [完整使用指南](docs/使用指南.md)。

---

## 文档与许可证

- [原生桌面应用打包与安装指南](packaging/README.md)：Releases 下载、Arch/Omarchy `PKGBUILD`、Fedora `.rpm` 构建与自检
- [完整使用指南](docs/使用指南.md)：系统依赖、安装、目录布局、CLI、模型与 OCR 配置、改完自检清单
- [贡献指南](CONTRIBUTING.md)：本地测试、代码规范与提交流程
- [术语表](GLOSSARY.md)：五个本地应用、伴读与同步链路现行术语
- [文档索引](docs/INDEX.md) 与 [代码生成事实表](docs/reference/facts.md)：全仓设计文档、ADR 与自动生成的端口/脚本清单
- 许可证：MIT，见 [LICENSE](LICENSE)
