Name:           book-corpus-desktop
Version:        0.4.1
Release:        1%{?dist}
Summary:        Local personal book corpus, reader, and citation Q&A desktop app

License:        MIT
URL:            https://github.com/sk123qaq/book-corpus
Source0:        %{name}-%{version}.tar.gz

BuildRequires:  cmake >= 3.21
BuildRequires:  gcc-c++
BuildRequires:  make
BuildRequires:  pkgconfig(libsecret-1)
BuildRequires:  qt6-qtbase-devel
BuildRequires:  qt6-qtdeclarative-devel
BuildRequires:  qt6-qtsvg-devel
BuildRequires:  qt6-qtwebengine-devel
BuildRequires:  desktop-file-utils

Requires:       qt6-qtbase
Requires:       qt6-qtdeclarative
Requires:       qt6-qtsvg
Requires:       qt6-qtwayland
Requires:       qt6-qtwebengine
Requires:       libsecret
Requires:       xdg-desktop-portal
Requires:       ripgrep
Requires:       python3 >= 3.11
Requires:       python3-beautifulsoup4
Requires:       python3-numpy
Requires:       python3-pypdf
Requires:       python3-requests
Requires:       python3-pillow
Recommends:     python3-pymupdf
Recommends:     opencc

%description
Book Corpus is a native Qt 6 / QML Linux desktop workbench backed by a single
local Python gateway for ingesting, splitting, indexing, reading, and querying
a personal ebook library with verifiable verbatim citations.

%prep
%autosetup -n %{name}-%{version}

%build
cmake -S desktop -B build \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_INSTALL_PREFIX=%{_prefix}
cmake --build build %{?_smp_mflags}

%check
QT_QPA_PLATFORM=offscreen QT_FORCE_STDERR_LOGGING=1 \
  ctest --test-dir build --output-on-failure --no-tests=error

%install
DESTDIR=%{buildroot} cmake --install build
desktop-file-validate %{buildroot}%{_datadir}/applications/book-corpus.desktop

mkdir -p %{buildroot}%{_prefix}/lib/book-corpus/src
mkdir -p %{buildroot}%{_prefix}/lib/book-corpus/apps
mkdir -p %{buildroot}%{_prefix}/lib/book-corpus/skills/ebook-to-md
cp -a src/bookcorpus %{buildroot}%{_prefix}/lib/book-corpus/src/
cp -a apps/. %{buildroot}%{_prefix}/lib/book-corpus/apps/
if [ -d .agents/skills/ebook-to-md ]; then
  cp -a .agents/skills/ebook-to-md/. %{buildroot}%{_prefix}/lib/book-corpus/skills/ebook-to-md/
fi
find %{buildroot}%{_prefix}/lib/book-corpus -type d \( -name '__pycache__' -o -name '缓存' -o -name '运行记录' \) -prune -exec rm -rf {} +
find %{buildroot}%{_prefix}/lib/book-corpus -type f \( -name '*.pyc' -o -name '*.pyo' \) -delete

%files
%license LICENSE
%{_bindir}/book-corpus-desktop
%{_datadir}/applications/book-corpus.desktop
%{_datadir}/icons/hicolor/scalable/apps/book-corpus.svg
%{_prefix}/lib/book-corpus/

%changelog
* Thu Dec 31 2026 book-corpus contributors - 0.4.1-1
- Fix WheelSpeedFilter hit-testing through ApplicationWindow's QQuickOverlay so Chromium-style smooth scrolling applies across all pages
- Fix same-book reading progress updates resetting chapter scroll position back to top
- Detect cross-chapter continuous bare sequential footnotes and match cumulative reference-list endnotes with auto-healing OpenCC cache

* Thu Dec 31 2026 book-corpus contributors - 0.4.0-1
- Bring desktop Reading page to full parity with web workbench plus multi-block drag selection
- Add bare sequential footnote detection, reference-list endnotes, and hover/popup previews
- Add Traditional-to-Simplified (OpenCC tw2sp) and LLM streaming translation with bilingual view and Simplified Chinese LLM defaults
- Optimize desktop shelf scrolling with C++ ShelfListModel and pooled flat delegates
- Add reading progress persistence, shelf status filters, multi-book recent strip, mark-as-finished, and reading history timeline across desktop and web

* Thu Dec 31 2026 book-corpus contributors - 0.3.0-1
- Redesign desktop ops console into Drop-and-Read pipeline and unified exception inbox
- Promote mobile sync to top-level sidebar tab (Ctrl+6)
- Add free local PDF pre-probe and pipeline/staged backend APIs

* Thu Dec 24 2026 book-corpus contributors - 0.2.0-1
- Initial native Qt 6 / QML Linux desktop package for Fedora
