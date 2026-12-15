#!/usr/bin/env bash
set -Eeuo pipefail

VERSION="${SOPR_XUI_VERSION:-v2.8.1}"
PANEL_BASE="https://raw.githubusercontent.com/mhsnzar309-netizen/SOPR-TUN/ebc88139c120c3a6b6287a4ed0bd9b4969c6ed08"
XRAY_VERSION="25.9.11"
ROOT=/usr/local/x-ui
DB=/etc/x-ui/x-ui.db

say() { printf '› %s\n' "$*" >&2; }
fail() { printf 'x-ui installer: %s\n' "$*" >&2; exit 1; }

download() {
  local opts=(-fL --retry 2 --retry-max-time 90 --connect-timeout 15
    --speed-limit 1024 --speed-time 30 --max-time 300)
  if [ "${SOPR_XUI_PROGRESS:-false}" = true ]; then
    opts+=(--progress-bar)
  else
    opts+=(-sS)
  fi
  curl "${opts[@]}" "$1" -o "$2" || fail "download failed: $1"
}

[ "$(id -u)" -eq 0 ] || fail "run as root"
[ "$VERSION" = "v2.8.1" ] || fail "only the pinned v2.8.1 panel is supported"
[ -r /etc/os-release ] || fail "cannot identify this operating system"
. /etc/os-release
case "${ID:-}" in ubuntu|debian) ;; *) fail "Ubuntu and Debian are supported" ;; esac
case "$(uname -m)" in
  x86_64|amd64)
    ARCH=amd64
    PANEL_SHA=697fd97586b15d0b1f4ae1a18ccc6d9148d31d3babc7c547d2d20d019c9010cf
    XRAY_ZIP=Xray-linux-64.zip
    XRAY_SHA=e3e26d15b0306401a6ec80e46bf165669c0fc2ac32626f19ad35071bd721115c ;;
  aarch64|arm64)
    ARCH=arm64
    PANEL_SHA=29b4bd51aaf4046a4041ea786e2053f90f61a7e5b72376e33476e332279f63ff
    XRAY_ZIP=Xray-linux-arm64-v8a.zip
    XRAY_SHA=eddebc3025bb6d5d17c3c20e50edd2ecaecd01b5797b759f0a37e8e5ce2e9976 ;;
  *) fail "only amd64 and arm64 are supported" ;;
esac

for dep in curl tar gzip unzip python3; do
  if ! command -v "$dep" >/dev/null; then
    say "installing runtime tools"
    apt_opts=(-o DPkg::Lock::Timeout=60 -o Acquire::http::Timeout=30
      -o Acquire::https::Timeout=30 -o Acquire::Retries=1)
    DEBIAN_FRONTEND=noninteractive apt-get "${apt_opts[@]}" update -q >&2
    DEBIAN_FRONTEND=noninteractive apt-get "${apt_opts[@]}" install --no-install-recommends -y -q ca-certificates curl tar gzip unzip python3 >&2
    break
  fi
done

TMP=$(mktemp -d /var/tmp/sopr-xui.XXXXXXXX)
cleanup() { rm -rf "$TMP"; }
trap cleanup EXIT

say "downloading prebuilt panel ${VERSION} for $ARCH"
download "$PANEL_BASE/x-ui-$VERSION-linux-$ARCH.tar.gz" "$TMP/panel.tar.gz"
printf '%s  %s\n' "$PANEL_SHA" "$TMP/panel.tar.gz" | sha256sum -c - >&2 || fail "panel checksum mismatch"
tar -xzf "$TMP/panel.tar.gz" --no-same-owner -C "$TMP" x-ui x-ui.service x-ui.sh LICENSE
if [ "${SOPR_XUI_LOW_MEMORY:-false}" = true ]; then
  # Xray inherits these variables. The soft target applies to each process.
  sed -i '/^\[Service\]$/a Environment=GOMAXPROCS=1 GOMEMLIMIT=160MiB' "$TMP/x-ui.service"
fi

say "downloading verified Xray Core ${XRAY_VERSION}"
download "https://github.com/XTLS/Xray-core/releases/download/v${XRAY_VERSION}/${XRAY_ZIP}" "$TMP/xray.zip"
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
install -m 644 "$TMP/x-ui.service" /etc/systemd/system/x-ui.service
install -m 644 "$TMP/LICENSE" "$ROOT/LICENSE"
install -m 755 "$TMP/x-ui.sh" "$ROOT/x-ui.sh"
install -m 755 "$TMP/x-ui.sh" /usr/bin/x-ui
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

