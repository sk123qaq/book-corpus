# 改代码

<!-- 失效源：pyproject.toml ruff-strict.toml .pre-commit-config.yaml tools/ruff_strict_new.py -->

给要改这个仓的人。克隆、安装与日常用法看 `docs/使用指南.md`（项目简介见 `README.md`）；本机实例的账与约束看 `AGENTS.md`，那些数字不对克隆成立。

## 先跑起来

```bash
uv sync --frozen
uv run --frozen pytest                      # 全量（含浏览器 E2E 与需要 ~/书库 的只读核对）
uv run --frozen pytest -n auto --dist worksteal -m "not real_corpus and not e2e"  # 并行纯离线快测（与 CI 的 test job 一致）
uv run --frozen pytest -m "not real_corpus and not e2e" # 单核纯离线完整回归
uv run --frozen pytest -m e2e               # 浏览器端到端（需 headless Chrome，与 CI 的 test-e2e job 一致）
uv run --frozen pytest -m real_corpus       # 仅跑本机 ~/书库 只读核对
```

Python 3.11+，SQLite 要带 FTS5。测试默认只跑 `tests/`，不碰真库；`tests/acceptance/` 用临时根和 `pi` stub，离线可跑。

需要 Chrome、真实模型或真实会话的验收在 `tests/manual/`，不进 CI，跑法与前置条件见 `tests/manual/README.md`。ops 的健康接口是 `/api/status`（没有 `/api/health`），验收按等价执行。

## 目录约定

- `apps/ops/`：操作台服务与 web。`apps/demo/`：检索演示与回答。应用都从实例根读数据（支持 `--root` 与 `BOOKS_ROOT`），代码路径按自身位置推导。
- `src/bookcorpus/scripts/`：全部可复跑脚本。批次的一次性脚本不进本仓，放数据仓的批次目录。
- `tests/acceptance/`：pytest 收集的离线验收。`tests/manual/`：手工验收。测试产物写临时目录，不写仓库。
- `docs/design/`：方案与决策记录。`docs/briefs/`：已完成的任务书。`docs/检索/`：检索层口径与踩坑账。`reports/`：一次性审计与证据。
- 仓库里没有 `工作区/`。它是实例根下的运行时布局（本机 `~/书库/工作区/`：批次账、缓存、虚拟环境），由 `book-corpus init` 生成，不进任何仓。

## 改动规则

- 一个账本一个写者。人账 `tables/ledger.db` 的已有行只由人改，脚本只追加新行；新书走 `book-corpus ingest`，不手填。
- 写文件用临时文件加 `os.replace`；不要截断式原地写，避免中断留下半截文件或破坏共享源硬链接。
- 搬文件用 `git mv`，保留历史。改路径时同一波改完所有调用方，不留兼容别名。
- 不顺手改行为。搬目录、改引用、删可再生成的产物可以一个提交；逻辑变化单独提交，并带能判红绿的测试。
- 可再生成的 HTML/PNG/缓存不提交；留生成脚本，并在脚本头写一行怎么重跑。
- 文档里的路径必须能落到磁盘。历史或被替代的文档保留原文时，首屏标 `状态：historical · YYYY-MM-DD` 或 `状态：superseded · YYYY-MM-DD`（配 `替代：`），不再靠「布局说明」豁免检查。

## 提交

本地提交信息用 `type(scope): 中文摘要`，例如 `refactor(apps): 运维与演示从工作区搬到 apps/`。push、PR、合并要单独授权；没有授权只做本地提交。

提交前至少跑：

```bash
uv run --frozen pytest
uv run --frozen ruff check .
uv run --frozen ruff format --check .
uv run --frozen python tools/ruff_strict_new.py
uv run --frozen mypy
uv run --frozen book-corpus docs check --since HEAD
uv run --frozen python tools/check_docs_sync.py --strict
git status --short
```

这些检查也可以交给 git hook。钩子本体是仓库里的 `.githooks/`，每台机器、每个克隆配一次即可，
之后换分支、换 worktree、重装 `.venv` 都不用再动：

```bash
uv sync --frozen                                                          # 装依赖
tools/install_git_hooks.sh                                               # git config core.hooksPath .githooks
```

钩子内部用 `uv run --frozen pre-commit hook-impl` 现场解析解释器，不写任何绝对路径。
**不要再跑 `pre-commit install`**：它把当前 venv 的 python 绝对路径写死进 `.git/hooks/`，
换一台机器就报 `pre-commit not found`（本仓踩过：钩子指向另一台机器的
`/home/colaqaq/Work/book-corpus-ci/.venv/bin/python`）；配置了 `core.hooksPath` 后它也会拒绝安装。

`pre-commit` 跑八道闸：`ruff check`（规则见 `pyproject.toml` 的 `[tool.ruff]`）、`ruff format`、`ruff-strict`、`mypy`、`docs check`、`living-docs-sync`（技能清单、路径、ops 路由、CLI 子命令与退役词）、`docs-coupling`（改代码漏改对应 `失效源：` 文档时给出警告）、`js-syntax`（`node --check`）；`pre-push` 跑离线并行全量快测（`pytest -n auto --dist worksteal -m "not real_corpus" --maxfail=5`）。
CI（`.github/workflows/ci.yml`）的 `checks` job 跑前六道加 JS 语法检查（不短路一次列出全部失败），`test` job 在 PR 上跑 Python 3.12 快速反馈、合入 `main` 前及 `main` 上跑 3.11/3.12/3.13 全矩阵与命令行冒烟；真起 headless Chromium 的浏览器用例标 `e2e`，由并行的 `test-e2e` job 跑（`pytest -m e2e`，快测用 `not e2e` 排除），两个 job 都是 PR 必过检查：本地闸门过不了的，push 上去必红。

### ruff 严格档：新代码不许 os.path 拼接和 % 格式化

存量代码里 `os.path.join` 和 `"%s" % x` 有几千处，一次性改风险太大，所以按文件做增量治理：

- `pyproject.toml` 里 `extend-ignore = ["PTH", "UP031"]`，老代码照常能跑。
- `.ruff-legacy-files.txt` 是存量文件清单，里面的文件不受严格档约束。
- 不在清单里的文件（新加的文件、或已经迁干净的文件）必须通过 `ruff-strict.toml`：用 `pathlib` 而不是 `os.path`，用 f-string 而不是 `%`。
- 迁移一个老文件时，改干净后把它从 `.ruff-legacy-files.txt` 删掉，它就永久进严格档。
- 确有必要时写 `# noqa: PTH118 理由是……`，noqa 必须带中文理由。
- 紧急绕过：在命令前加 `SKIP=ruff-strict` 环境变量即可只跳过严格档。

单独跑严格档：`uv run python tools/ruff_strict_new.py <文件...>`（不带参数则检查全仓里所有不在清单中的文件）。

### mypy：只查核心包

类型检查的边界在 `pyproject.toml` 的 `[tool.mypy]`：`files = ["src/bookcorpus"]`，默认档，不追 `--strict`（严格档在这个仓库会报四千多条，绝大多数是 `Any` 传播）。

- 跑法：`uv run mypy`（不带参数，按配置查 112 个源文件）。
- `apps/`、`tools/`、`tests/` 不纳入：大量 `sys.path` 拼接与动态导入，噪音远大于收益。
- 确有必要时写 `# type: ignore[错码]  # 中文理由`，但先想有没有真的改对类型。

改了结构或脚本再跑 `book-corpus doctor` 与 `book-corpus verify`；改了检索层 `book-corpus verify --box 4`；有自己的检索题集时再跑 `book-corpus run check_p1 --gold <题集>/gold.tsv`。判据见 `docs/使用指南.md` 的「改完跑什么」。
