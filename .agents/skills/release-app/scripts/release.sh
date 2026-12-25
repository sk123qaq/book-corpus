#!/usr/bin/env bash
set -euo pipefail

# Local Arch/Fedora desktop packager & GitHub Releases uploader for book-corpus.
# Strictly excludes debug/debuginfo/debugsource/src packages.

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"
cd "${REPO_ROOT}"

DRY_RUN=0
DO_BUILD=0
UPDATE=0
PRERELEASE=0
NOTES_FILE=""
REPO_SLUG="sk123qaq/book-corpus"

usage() {
  cat <<'EOF'
Usage: release.sh [options]

Options:
  --dry-run        Validate versions and artifacts without building, tagging, or uploading
  --build          Rebuild Arch .pkg.tar.zst and Fedora .rpm before uploading
  --update         Upload/replace assets on an existing GitHub Release (--clobber)
  --notes <file>   Use release notes from <file> (otherwise auto-generate notes)
  --prerelease     Mark the GitHub Release as a pre-release
  -h, --help       Show this help
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run) DRY_RUN=1; shift ;;
    --build) DO_BUILD=1; shift ;;
    --update) UPDATE=1; shift ;;
    --prerelease) PRERELEASE=1; shift ;;
    --notes)
      [[ $# -ge 2 ]] || { echo "ERROR: --notes requires a file path" >&2; exit 2; }
      NOTES_FILE="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "ERROR: unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

PY_VER="$(sed -nE 's/^version[[:space:]]*=[[:space:]]*"([^"]+)".*/\1/p' pyproject.toml | head -n1)"
CMAKE_VER="$(sed -nE 's/^project\(book-corpus-desktop[[:space:]]+VERSION[[:space:]]+([^[:space:]]+).*/\1/p' desktop/CMakeLists.txt | head -n1)"
ARCH_VER="$(sed -nE 's/^pkgver=([^[:space:]]+).*/\1/p' packaging/arch/PKGBUILD | head -n1)"
SPEC_VER="$(sed -nE 's/^Version:[[:space:]]*([^[:space:]]+).*/\1/p' packaging/fedora/book-corpus.spec | head -n1)"

echo "==> Version check:"
echo "    pyproject.toml:                    ${PY_VER}"
echo "    desktop/CMakeLists.txt:            ${CMAKE_VER}"
echo "    packaging/arch/PKGBUILD:           ${ARCH_VER}"
echo "    packaging/fedora/book-corpus.spec: ${SPEC_VER}"

if [[ -z "${PY_VER}" || "${PY_VER}" != "${CMAKE_VER}" || "${PY_VER}" != "${ARCH_VER}" || "${PY_VER}" != "${SPEC_VER}" ]]; then
  echo "ERROR: version mismatch across project files!" >&2
  exit 1
fi

VERSION="${PY_VER}"
TAG="v${VERSION}"

if [[ "${DO_BUILD}" -eq 1 && "${DRY_RUN}" -eq 0 ]]; then
  echo "==> Rebuilding Arch package..."
  TARBALL="packaging/arch/book-corpus-desktop-${VERSION}.tar.gz"
  git archive --format=tar.gz --prefix="book-corpus-desktop-${VERSION}/" -o "${TARBALL}" HEAD
  (cd packaging/arch && makepkg -f --noconfirm)

  echo "==> Rebuilding Fedora RPM..."
  ./packaging/fedora/build-rpm.sh
fi

shopt -s nullglob
ARCH_CANDIDATES=(packaging/arch/book-corpus-desktop-"${VERSION}"-*-x86_64.pkg.tar.zst)
RPM_CANDIDATES=(dist/fedora/book-corpus-desktop-"${VERSION}"-*.x86_64.rpm)
shopt -u nullglob

ASSETS=()
for f in "${ARCH_CANDIDATES[@]}"; do
  base="$(basename "$f")"
  if [[ "$base" == *"-debug-"* ]]; then
    continue
  fi
  ASSETS+=("$f")
done

for f in "${RPM_CANDIDATES[@]}"; do
  base="$(basename "$f")"
  if [[ "$base" == *"-debuginfo-"* || "$base" == *"-debugsource-"* || "$base" == *".src.rpm" ]]; then
    continue
  fi
  ASSETS+=("$f")
done

if [[ "${#ASSETS[@]}" -eq 0 ]]; then
  echo "ERROR: no release packages found for version ${VERSION}. Run with --build first." >&2
  exit 1
fi

echo "==> Target: ${REPO_SLUG} ${TAG}"
echo "==> Selected artifacts (debug/src excluded):"
for f in "${ASSETS[@]}"; do
  echo "    - $f"
done

if [[ "${DRY_RUN}" -eq 1 ]]; then
  echo "==> DRY_RUN=1: skipping staging, tag, and GitHub Release upload."
  exit 0
fi

# Require clean tracked files before tagging
if [[ -n "$(git status --porcelain --untracked-files=no)" ]]; then
  echo "ERROR: tracked files have uncommitted changes; commit them before releasing." >&2
  exit 1
fi

STAGE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/bc-release-XXXXXX")"
trap 'rm -rf "${STAGE_DIR}"' EXIT

STAGE_FILES=()
for f in "${ASSETS[@]}"; do
  base="$(basename "$f")"
  cp -f "$f" "${STAGE_DIR}/${base}"
  STAGE_FILES+=("${base}")
done

(cd "${STAGE_DIR}" && sha256sum "${STAGE_FILES[@]}" > SHA256SUMS.txt)
echo "==> Staged files:"
ls -lh "${STAGE_DIR}"
cat "${STAGE_DIR}/SHA256SUMS.txt"

UPLOAD_PATHS=()
for base in "${STAGE_FILES[@]}"; do
  UPLOAD_PATHS+=("${STAGE_DIR}/${base}")
done
UPLOAD_PATHS+=("${STAGE_DIR}/SHA256SUMS.txt")

# Ensure tag points at HEAD and is pushed
if git rev-parse -q --verify "refs/tags/${TAG}" >/dev/null; then
  TAG_COMMIT="$(git rev-list -n1 "${TAG}")"
  HEAD_COMMIT="$(git rev-parse HEAD)"
  if [[ "${TAG_COMMIT}" != "${HEAD_COMMIT}" && "${UPDATE}" -eq 0 ]]; then
    echo "ERROR: tag ${TAG} already exists at ${TAG_COMMIT} (HEAD is ${HEAD_COMMIT})." >&2
    exit 1
  fi
else
  git tag -a "${TAG}" -m "book-corpus ${TAG}"
fi
git push origin "${TAG}"

# Create or update GitHub Release
if gh release view "${TAG}" -R "${REPO_SLUG}" >/dev/null 2>&1; then
  if [[ "${UPDATE}" -eq 0 ]]; then
    echo "ERROR: GitHub Release ${TAG} already exists on ${REPO_SLUG}; re-run with --update to replace assets." >&2
    exit 1
  fi
  echo "==> Updating existing GitHub Release ${TAG}..."
  gh release upload "${TAG}" -R "${REPO_SLUG}" --clobber "${UPLOAD_PATHS[@]}"
  if [[ -n "${NOTES_FILE}" ]]; then
    gh release edit "${TAG}" -R "${REPO_SLUG}" --notes-file "${NOTES_FILE}"
  fi
else
  CREATE_ARGS=(
    "${TAG}"
    -R "${REPO_SLUG}"
    --title "book-corpus ${TAG}"
  )
  if [[ "${PRERELEASE}" -eq 1 ]]; then
    CREATE_ARGS+=(--prerelease)
  fi
  if [[ -n "${NOTES_FILE}" ]]; then
    CREATE_ARGS+=(--notes-file "${NOTES_FILE}")
  else
    CREATE_ARGS+=(--generate-notes)
  fi
  CREATE_ARGS+=("${UPLOAD_PATHS[@]}")
  echo "==> Creating GitHub Release ${TAG}..."
  gh release create "${CREATE_ARGS[@]}"
fi

gh release view "${TAG}" -R "${REPO_SLUG}" --json tagName,name,url,assets
