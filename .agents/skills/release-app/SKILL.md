---
name: release-app
description: 核对版本号、本机打包 Linux 原生桌面应用安装包（Arch/Omarchy .pkg.tar.zst 与 Fedora .rpm）并上传到 sk123qaq/book-corpus 的 GitHub Releases。每次升版、编译新版桌面 App 或用户要求发版/上传安装包到 GitHub 时使用。
---

# 发布 book-corpus 桌面应用到 GitHub Releases

本技能采用「**本机打包 + `gh release create` 上传**」流程，向 `sk123qaq/book-corpus` 的 GitHub Releases 分发 Arch/Omarchy 与 Fedora 安装包及 SHA-256 校验文件。

## 前置条件

1. 工作区已提交干净（不跟踪的草图/原型目录如 `desktop/prototype/` 不影响 `git archive`，但不要混入未提交源码变更）。
2. 以下 4 处版本号必须完全一致：
   - `pyproject.toml`（`[project].version`）
   - `desktop/CMakeLists.txt`（`project(book-corpus-desktop VERSION ...)`）
   - `packaging/arch/PKGBUILD`（`pkgver=`）
   - `packaging/fedora/book-corpus.spec`（`Version:`）
3. `gh auth status` 已登录并有 `sk123qaq/book-corpus` 写权限。

## 发版步骤

优先直接调用随附脚本：

```bash
# 预演（校验版本号与现有产物，不构建、不打 tag、不上传）
.agents/skills/release-app/scripts/release.sh --dry-run

# 使用本地已编译好的当前版本包直接上传
.agents/skills/release-app/scripts/release.sh

# 重新编译 Arch 包与 Fedora RPM 后上传
.agents/skills/release-app/scripts/release.sh --build

# 已有 tag / release 时覆盖上传附件
.agents/skills/release-app/scripts/release.sh --update

# 指定发行说明文件 / 标记为预发布
.agents/skills/release-app/scripts/release.sh --notes /path/to/notes.md --prerelease
```

## 上传产物清单（严格排除 debug / src 包）

- `book-corpus-desktop-<version>-*-x86_64.pkg.tar.zst`（Arch / Omarchy 主包；排除 `*-debug-*`）
- `book-corpus-desktop-<version>-*.x86_64.rpm`（Fedora 主包；排除 `*debuginfo*`、`*debugsource*`、`*.src.rpm`）
- `SHA256SUMS.txt`（SHA-256 校验文件，仅含文件名）

## 发版后核验

```bash
gh release view "v<version>" -R sk123qaq/book-corpus --json tagName,name,assets,url
```
