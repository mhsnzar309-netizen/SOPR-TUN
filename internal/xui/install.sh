#!/usr/bin/env bash
set -Eeuo pipefail

VERSION="${SOPR_XUI_VERSION:-v2.8.1}"
COMMIT="3764ece26c7496be421f42975fe32c2f4b3b0687"
GO_VERSION="1.25.1"
XRAY_VERSION="25.9.11"
ROOT=/usr/local/x-ui
DB=/etc/x-ui/x-ui.db

say() { printf '› %s\n' "$*" >&2; }
fail() { printf 'x-ui installer: %s\n' "$*" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || fail "run as root"
[ "$VERSION" = "v2.8.1" ] || fail "only the pinned v2.8.1 source is supported"
[ -r /etc/os-release ] || fail "cannot identify this operating system"
. /etc/os-release
case "${ID:-}" in ubuntu|debian) ;; *) fail "source build currently supports Ubuntu and Debian" ;; esac
case "$(uname -m)" in
  x86_64|amd64) ARCH=amd64; GOARCH=amd64; GO_SHA=7716a0d940a0f6ae8e1f3b3f4f36299dc53e31b16840dbd171254312c41ca12e; XRAY_ZIP=Xray-linux-64.zip; XRAY_SHA=e3e26d15b0306401a6ec80e46bf165669c0fc2ac32626f19ad35071bd721115c ;;
  aarch64|arm64) ARCH=arm64; GOARCH=arm64; GO_SHA=65a3e34fb2126f55b34e1edfc709121660e1be2dee6bdf405fc399a63a95a87d; XRAY_ZIP=Xray-linux-arm64-v8a.zip; XRAY_SHA=eddebc3025bb6d5d17c3c20e50edd2ecaecd01b5797b759f0a37e8e5ce2e9976 ;;
  *) fail "only amd64 and arm64 are supported" ;;
esac

command -v apt-get >/dev/null || fail "apt-get is required"
say "installing build tools"
DEBIAN_FRONTEND=noninteractive apt-get update -qq >&2
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq ca-certificates curl git gcc libc6-dev tar unzip python3 >&2

TMP=$(mktemp -d)
cleanup() { rm -rf "$TMP"; }
trap cleanup EXIT

say "downloading verified Go ${GO_VERSION} toolchain"
curl -fLsS --retry 3 "https://go.dev/dl/go${GO_VERSION}.linux-${GOARCH}.tar.gz" -o "$TMP/go.tar.gz"
printf '%s  %s\n' "$GO_SHA" "$TMP/go.tar.gz" | sha256sum -c - >&2 || fail "Go toolchain checksum mismatch"
mkdir "$TMP/toolchain"
tar -xzf "$TMP/go.tar.gz" -C "$TMP/toolchain"
export PATH="$TMP/toolchain/go/bin:$PATH"
export GOPATH="$TMP/gopath" GOCACHE="$TMP/gocache" GOTOOLCHAIN=local CGO_ENABLED=1

say "fetching pinned source ${VERSION}"
git clone --quiet --filter=blob:none --depth=1 --branch "$VERSION" https://github.com/MHSanaei/3x-ui.git "$TMP/source"
[ "$(git -C "$TMP/source" rev-parse HEAD)" = "$COMMIT" ] || fail "the v2.8.1 tag does not match its pinned source commit"

say "building the panel"
(cd "$TMP/source" && go build -trimpath -ldflags "-w -s -X x-ui/config.version=${VERSION}" -o "$TMP/x-ui" main.go)

say "downloading verified Xray Core ${XRAY_VERSION}"
curl -fLsS --retry 3 "https://github.com/XTLS/Xray-core/releases/download/v${XRAY_VERSION}/${XRAY_ZIP}" -o "$TMP/xray.zip"
printf '%s  %s\n' "$XRAY_SHA" "$TMP/xray.zip" | sha256sum -c - >&2 || fail "Xray Core checksum mismatch"
mkdir "$TMP/xray"
unzip -q "$TMP/xray.zip" -d "$TMP/xray"
[ -x "$TMP/xray/xray" ] || chmod +x "$TMP/xray/xray"

FRESH=0
[ -e "$DB" ] || FRESH=1
if [ "$FRESH" = 1 ]; then
  USERNAME=$(python3 -c 'import secrets; print("sopr_" + secrets.token_hex(5))')
  PASSWORD=$(python3 -c 'import secrets; print(secrets.token_urlsafe(24))')
  BASE_PATH=$(python3 -c 'import secrets; print(secrets.token_urlsafe(18).replace("-", "a").replace("_", "b"))')
  PORT=$(python3 - <<'PY'
import socket
with socket.socket() as s:
    s.bind(("", 0))
    print(s.getsockname()[1])
PY
)
fi

say "installing the separate systemd service"
OLD_BIN=0 OLD_XRAY=0 OLD_UNIT=0 OLD_CLI=0
mkdir -p "$TMP/backup" "$ROOT/bin" /etc/systemd/system
if [ -f "$ROOT/x-ui" ]; then cp -p "$ROOT/x-ui" "$TMP/backup/x-ui"; OLD_BIN=1; fi
if [ -f "$ROOT/bin/xray-linux-$ARCH" ]; then cp -p "$ROOT/bin/xray-linux-$ARCH" "$TMP/backup/xray"; OLD_XRAY=1; fi
if [ -f /etc/systemd/system/x-ui.service ]; then cp -p /etc/systemd/system/x-ui.service "$TMP/backup/x-ui.service"; OLD_UNIT=1; fi
if [ -f /usr/bin/x-ui ]; then cp -p /usr/bin/x-ui "$TMP/backup/x-ui-cli"; OLD_CLI=1; fi
systemctl stop x-ui >/dev/null 2>&1 || true
install -m 755 "$TMP/x-ui" "$ROOT/x-ui"
install -m 755 "$TMP/xray/xray" "$ROOT/bin/xray-linux-$ARCH"
for data in geoip.dat geosite.dat; do
  [ ! -f "$TMP/xray/$data" ] || install -m 644 "$TMP/xray/$data" "$ROOT/bin/$data"
done
install -m 644 "$TMP/source/x-ui.service" /etc/systemd/system/x-ui.service
install -m 755 "$TMP/source/x-ui.sh" "$ROOT/x-ui.sh"
install -m 755 "$TMP/source/x-ui.sh" /usr/bin/x-ui
if [ "$FRESH" = 1 ]; then
  "$ROOT/x-ui" migrate >&2
  "$ROOT/x-ui" setting -username "$USERNAME" -password "$PASSWORD" -port "$PORT" -webBasePath "$BASE_PATH" >&2
else
  "$ROOT/x-ui" migrate >&2
fi
systemctl daemon-reload
systemctl enable x-ui >/dev/null
if ! systemctl start x-ui || ! systemctl is-active --quiet x-ui; then
  systemctl stop x-ui >/dev/null 2>&1 || true
  if [ "$OLD_BIN" = 1 ]; then install -m 755 "$TMP/backup/x-ui" "$ROOT/x-ui"; else rm -f "$ROOT/x-ui"; fi
  if [ "$OLD_XRAY" = 1 ]; then install -m 755 "$TMP/backup/xray" "$ROOT/bin/xray-linux-$ARCH"; else rm -f "$ROOT/bin/xray-linux-$ARCH"; fi
  if [ "$OLD_UNIT" = 1 ]; then install -m 644 "$TMP/backup/x-ui.service" /etc/systemd/system/x-ui.service; else rm -f /etc/systemd/system/x-ui.service; fi
  if [ "$OLD_CLI" = 1 ]; then install -m 755 "$TMP/backup/x-ui-cli" /usr/bin/x-ui; else rm -f /usr/bin/x-ui; fi
  systemctl daemon-reload
  [ "$OLD_BIN" = 0 ] || systemctl start x-ui >/dev/null 2>&1 || true
  fail "service did not start; previous program files were restored"
fi

if [ "$FRESH" = 1 ]; then
  python3 - "$USERNAME" "$PASSWORD" "$PORT" "/$BASE_PATH/" <<'PY'
import json, sys
print("SOPR_XUI_RESULT=" + json.dumps({"fresh": True, "username": sys.argv[1], "password": sys.argv[2], "port": int(sys.argv[3]), "path": sys.argv[4]}))
PY
else
  printf 'SOPR_XUI_RESULT={"fresh":false}\n'
fi

