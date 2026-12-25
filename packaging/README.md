# Linux 原生桌面应用打包与安装指南（Omarchy/Arch & Fedora）

`book-corpus-desktop` 是基于 **Qt 6 / QML** 的原生桌面应用（不再依赖 Electron 或 257 MB AppImage），运行时通过单一 `book-corpus serve` Python 进程驱动后端，按需懒加载 `QtWebEngineQuick`。

## 零、直接下载安装包（GitHub Releases）

普通用户无需自行构建，直接前往 [GitHub Releases](https://github.com/sk123qaq/book-corpus/releases/latest) 下载对应发行版的安装包与 `SHA256SUMS.txt`：

- **Arch / Omarchy Linux**：

  ```bash
  sudo pacman -U book-corpus-desktop-*-x86_64.pkg.tar.zst
  ```

- **Fedora**：

  ```bash
  sudo dnf install ./book-corpus-desktop-*.x86_64.rpm
  ```

## 一、本机开发构建与安装（Omarchy / Arch / Fedora 通用）

```bash
cd desktop
./bin/test                 # 编译并跑离屏 CTest
./bin/install-local        # 安装二进制、.desktop、图标与 Python 运行时到 ~/.local
```

> 如果此前装过旧版 Electron AppImage（`~/.local/opt/book-corpus`、`~/.local/share/applications/io.github.bookcorpus.desktop`、`~/.local/bin/book-corpus` 软链），请先删除旧入口避免启动器里出现重复项或旧版覆盖新版。

## 二、Omarchy / Arch Linux (`PKGBUILD`)

```bash
git archive --format=tar.gz --prefix=book-corpus-desktop-0.2.0/ \
  -o packaging/arch/book-corpus-desktop-0.2.0.tar.gz HEAD
cd packaging/arch
makepkg -si
```

通过 `pacman` 卸载：`sudo pacman -R book-corpus-desktop`。

## 三、Fedora (`.rpm` · Podman 容器可验证构建)

无需在宿主机安装 `rpmbuild`，直接调用 `podman`（或 `docker`）在干净 Fedora 容器中完成编译、`%check` 离屏测试、`.desktop` 校验与 `.rpm` 出包：

```bash
./packaging/fedora/build-rpm.sh                               # 默认 Fedora 44，产物落在 dist/fedora/
FEDORA_VERSION=44 FEDORA_MIRROR=tuna ./packaging/fedora/build-rpm.sh  # 国内镜像加速（可选 tuna / ustc）
FEDORA_VERSION=43 ./packaging/fedora/build-rpm.sh
DRY_RUN=1 ./packaging/fedora/build-rpm.sh                     # 仅检查源码 tarball 结构
```

在 Fedora 目标机器安装：

```bash
sudo dnf install ./dist/fedora/book-corpus-desktop-0.2.0-1.*.rpm
```

## 四、无界面自检

```bash
book-corpus-desktop --check
```

会输出 JSON（版本、解析到的 Python 运行时、主题来源与明暗状态），不要求图形显示环境。
