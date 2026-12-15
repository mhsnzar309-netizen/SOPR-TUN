#!/usr/bin/env bash
# Build and install the current SOPR TUN source branch on Ubuntu or Debian.
set -Eeuo pipefail

REPO="mhsnzar309-netizen/SOPR-TUN"
BRANCH="feature/quic-stream-tunnel"
GO_VERSION="1.25.1"
BUILD_VERSION="v0.9.4-sopr"

fail() { printf 'SOPR TUN source installer: %s\n' "$*" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || fail "run with sudo"
[ -r /etc/os-release ] || fail "cannot identify this operating system"
. /etc/os-release
case "${ID:-}" in ubuntu|debian) ;; *) fail "Ubuntu and Debian are supported" ;; esac

case "$(uname -m)" in
  x86_64|amd64)
    ARCH=amd64 GOARCH=amd64
    GO_SHA=7716a0d940a0f6ae8e1f3b3f4f36299dc53e31b16840dbd171254312c41ca12e
    ;;
  aarch64|arm64)
    ARCH=arm64 GOARCH=arm64
    GO_SHA=65a3e34fb2126f55b34e1edfc709121660e1be2dee6bdf405fc399a63a95a87d
    ;;
  *) fail "amd64 and arm64 are supported" ;;
esac

WORK=$(mktemp -d)
cleanup() { rm -rf "$WORK"; }
trap cleanup EXIT

# Keep the existing one-liner usable on small machines. Decide before apt,
# cloning or fetching Go. The release installer handles all other flags.
profile=auto
for arg in "$@"; do
  case "$arg" in
    --low-memory) profile=low ;;
    --standard) profile=standard ;;
  esac
done
if [ "$profile" = auto ]; then
  if awk '/^MemTotal:/ {exit !($2 > 0 && $2 <= 1310720)}' /proc/meminfo; then profile=low; fi
  for limit in /sys/fs/cgroup/memory.max /sys/fs/cgroup/memory/memory.limit_in_bytes; do
    [ -r "$limit" ] || continue
    cap=$(<"$limit")
    if [[ "$cap" =~ ^[0-9]+$ ]] && ((cap > 0 && cap <= 1342177280)); then profile=low; fi
  done
fi
if [ "$profile" = low ]; then
  printf 'Small server: installing verified binaries without compiling Go.\n'
  curl -fLsS --retry 2 --connect-timeout 15 --max-time 60 "https://raw.githubusercontent.com/$REPO/sopr-0.9.4/install.sh" -o "$WORK/install.sh"
  bash "$WORK/install.sh" --version sopr-0.9.4 --low-memory "$@"
  exit 0
fi

command -v apt-get >/dev/null || fail "apt-get is required"
DEBIAN_FRONTEND=noninteractive apt-get update -qq
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq ca-certificates curl git tar

GO_URL="https://dl.google.com/go/go${GO_VERSION}.linux-${GOARCH}.tar.gz"
printf 'Downloading Go %s for %s from %s…\n' "$GO_VERSION" "$ARCH" "$GO_URL"
if curl -fLsS --retry 3 "$GO_URL" -o "$WORK/go.tar.gz"; then
  printf '%s  %s\n' "$GO_SHA" "$WORK/go.tar.gz" | sha256sum -c - || fail "Go checksum mismatch"
  mkdir "$WORK/toolchain"
  tar -xzf "$WORK/go.tar.gz" -C "$WORK/toolchain"
  export PATH="$WORK/toolchain/go/bin:$PATH"
else
  printf 'Go archive download failed; trying the Ubuntu/Debian Go package…\n' >&2
  DEBIAN_FRONTEND=noninteractive apt-get install -y -qq golang-go || fail "could not download Go or install golang-go"
  SYSTEM_GO_VERSION="$(go env GOVERSION 2>/dev/null || true)"
  SYSTEM_GO_VERSION="${SYSTEM_GO_VERSION#go}"
  IFS=. read -r SYSTEM_GO_MAJOR SYSTEM_GO_MINOR _ <<< "$SYSTEM_GO_VERSION"
  [[ "${SYSTEM_GO_MAJOR:-}" =~ ^[0-9]+$ && "${SYSTEM_GO_MINOR:-}" =~ ^[0-9]+$ ]] || fail "could not determine the installed Go version"
  (( SYSTEM_GO_MAJOR > 1 || (SYSTEM_GO_MAJOR == 1 && SYSTEM_GO_MINOR >= 23) )) || fail "Go 1.23 or newer is required; found ${SYSTEM_GO_VERSION}"
fi
export GOPATH="$WORK/gopath" GOCACHE="$WORK/gocache" GOTOOLCHAIN=local CGO_ENABLED=0
# Some hosts return 403 from proxy.golang.org. Go's pipe separator retries the
# next source on any HTTP error, including 403; checksums remain verified by Go.
export GOPROXY="https://proxy.golang.org|https://proxy.golang.com.cn|https://goproxy.cn|direct"

printf 'Fetching SOPR TUN source (%s)…\n' "$BRANCH"
git clone --quiet --depth=1 --branch "$BRANCH" "https://github.com/${REPO}.git" "$WORK/source"

BINARY="$WORK/sopr-tun-linux-$ARCH"
printf 'Building SOPR TUN %s with one worker to limit memory…\n' "$BUILD_VERSION"
(cd "$WORK/source" && GOMAXPROCS=1 GOGC=50 go build -p 1 -trimpath -ldflags "-s -w -X neotunnel/internal/version.Version=${BUILD_VERSION}" -o "$BINARY" ./cmd/neotunnel)
(cd "$WORK" && sha256sum "$(basename "$BINARY")" > SHA256SUMS)

printf 'Installing SOPR TUN…\n'
bash "$WORK/source/install.sh" --binary "$BINARY" "$@"
