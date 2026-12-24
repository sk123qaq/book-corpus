#!/usr/bin/env bash
set -euo pipefail

# Reproducible Fedora RPM builder via Podman (or Docker).
# Usage:
#   packaging/fedora/build-rpm.sh
#   FEDORA_VERSION=44 FEDORA_MIRROR=tuna packaging/fedora/build-rpm.sh
#   DRY_RUN=1 packaging/fedora/build-rpm.sh

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
FEDORA_VERSION="${FEDORA_VERSION:-44}"
FEDORA_MIRROR="${FEDORA_MIRROR:-auto}"
IMAGE="${FEDORA_IMAGE:-registry.fedoraproject.org/fedora:${FEDORA_VERSION}}"
ENGINE="${CONTAINER_ENGINE:-$(command -v podman || command -v docker || true)}"
VERSION="$(sed -n 's/^Version:[[:space:]]*//p' "${SCRIPT_DIR}/book-corpus.spec" | head -n1)"
PKG="book-corpus-desktop"
OUT_DIR="${REPO_ROOT}/dist/fedora"
STAGE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/bc-rpm-XXXXXX")"
trap 'rm -rf "${STAGE_DIR}"' EXIT

mkdir -p "${OUT_DIR}" "${STAGE_DIR}/SOURCES" "${STAGE_DIR}/SPECS"
cp "${SCRIPT_DIR}/book-corpus.spec" "${STAGE_DIR}/SPECS/book-corpus.spec"

echo "==> Packaging source tarball ${PKG}-${VERSION}.tar.gz"
tar -C "${REPO_ROOT}" \
  --exclude='.git' \
  --exclude='.venv' \
  --exclude='desktop/build' \
  --exclude='dist' \
  --exclude='工作区' \
  --exclude='apps/demo/缓存' \
  --exclude='__pycache__' \
  --exclude='*.pyc' \
  --transform="s,^,${PKG}-${VERSION}/," \
  -czf "${STAGE_DIR}/SOURCES/${PKG}-${VERSION}.tar.gz" \
  LICENSE pyproject.toml src apps desktop .agents/skills/ebook-to-md

if [[ "${DRY_RUN:-0}" == "1" ]]; then
  echo "==> DRY_RUN=1: tarball created at ${STAGE_DIR}/SOURCES/${PKG}-${VERSION}.tar.gz"
  tar -tzf "${STAGE_DIR}/SOURCES/${PKG}-${VERSION}.tar.gz" | awk 'NR<=25'
  exit 0
fi

if [[ -z "${ENGINE}" ]]; then
  echo "ERROR: neither podman nor docker found in PATH" >&2
  exit 1
fi

echo "==> Building RPM inside ${ENGINE} (${IMAGE}, mirror=${FEDORA_MIRROR})"
"${ENGINE}" run --rm -i \
  -e "FEDORA_VERSION=${FEDORA_VERSION}" \
  -e "FEDORA_MIRROR=${FEDORA_MIRROR}" \
  -v "${STAGE_DIR}:/build:Z" \
  -v "${OUT_DIR}:/out:Z" \
  "${IMAGE}" \
  bash -euo pipefail -s <<'REMOTE'
dnf_opts=(--setopt=install_weak_deps=False --setopt=fastestmirror=True)
if [[ "${FEDORA_MIRROR}" == "tuna" || "${FEDORA_MIRROR}" == "ustc" ]]; then
  base="https://mirrors.tuna.tsinghua.edu.cn/fedora"
  if [[ "${FEDORA_MIRROR}" == "ustc" ]]; then
    base="https://mirrors.ustc.edu.cn/fedora"
  fi
  rm -f /etc/yum.repos.d/*.repo
  cat >/etc/yum.repos.d/fedora-mirror.repo <<EOF
[fedora]
name=Fedora ${FEDORA_VERSION} - x86_64
baseurl=${base}/releases/${FEDORA_VERSION}/Everything/\$basearch/os/
enabled=1
gpgcheck=1
gpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-fedora-${FEDORA_VERSION}-primary

[updates]
name=Fedora ${FEDORA_VERSION} - x86_64 - Updates
baseurl=${base}/updates/${FEDORA_VERSION}/Everything/\$basearch/
enabled=1
gpgcheck=1
gpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-fedora-${FEDORA_VERSION}-primary
EOF
else
  dnf_opts+=(--disablerepo=fedora-cisco-openh264)
fi
dnf install -y "${dnf_opts[@]}" \
  rpm-build cmake gcc-c++ make pkgconfig desktop-file-utils \
  libsecret-devel \
  qt6-qtbase-devel qt6-qtdeclarative-devel qt6-qtsvg-devel qt6-qtwebengine-devel \
  qt6-qtwayland python3-devel
rpmbuild --define "_topdir /build" -ba /build/SPECS/book-corpus.spec
cp -v /build/RPMS/*/*.rpm /build/SRPMS/*.rpm /out/
for rpmfile in /out/*.rpm; do
  echo "=== Verify: ${rpmfile} ==="
  rpm -qip "${rpmfile}" | awk 'NR<=16'
  rpm -qlp "${rpmfile}" | awk 'NR<=20'
done
REMOTE

echo "==> Done. Artifacts in ${OUT_DIR}:"
ls -lh "${OUT_DIR}"
