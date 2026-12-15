#!/usr/bin/env bash
# SOPR TUN installer for Ubuntu / Debian.
#
#   curl -fsSL https://raw.githubusercontent.com/mhsnzar309-netizen/SOPR-TUN/sopr-0.9.3/install.sh | sudo bash
#
# Options (after "bash -s --" when piping):
#   --no-panel        install without the web panel (destination servers)
#   --port N          panel port (default: a random free port)
#   --version TAG     install a specific release (default: sopr-0.9.3)
#   --binary PATH     offline install from a downloaded binary (the binary
#                     does this itself: ./sopr-tun-linux-amd64 setup)
#   --no-boost        skip the network boost (BBR, fq, buffers)
#   --no-menu         don't open the menu when done
#   --with-xui        also install the prebuilt Xray panel (v2.8.1)
#   --low-memory      one CPU, smaller buffers, no boost (auto up to 1280 MiB)
#   --standard        restore the standard settings for this instance
#   --instance NAME   install a second, isolated SOPR TUN beside the default
#                     one (also SOPR_TUN_INSTANCE=NAME): its own program
#                     (sopr-tun-NAME), service, state, interfaces, tables,
#                     rules and ports; nothing of the default one is touched
#   --ifprefix P      a named instance's interface prefix (neofast: nf-)
#   --panel-port N    same as --port
#
# Re-running it upgrades SOPR TUN and keeps the configuration and password.
set -euo pipefail

REPO="mhsnzar309-netizen/SOPR-TUN"
PANEL=1 PORT="" VERSION="sopr-0.9.3" BINARY="" BOOST=1 MENU=1 XUI=0 PROFILE=auto
INSTANCE="${SOPR_TUN_INSTANCE:-${NEOTUNNEL_INSTANCE:-}}" IFPREFIX=""

while [ $# -gt 0 ]; do
  case "$1" in
    --no-panel) PANEL=0 ;;
    --port|--panel-port) PORT="$2"; shift ;;
    --version) VERSION="$2"; shift ;;
    --binary) BINARY="$2"; shift ;;
    --no-boost) BOOST=0 ;;
    --no-menu) MENU=0 ;;
    --with-xui) XUI=1 ;;
    --low-memory) PROFILE=low ;;
    --standard) PROFILE=standard ;;
    --instance) INSTANCE="$2"; shift ;;
    --ifprefix) IFPREFIX="$2"; shift ;;
    -h|--help) sed -n '2,25p' "$0" 2>/dev/null || true; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
  shift
done

c_ok=$'\033[38;5;78m' c_dim=$'\033[2m' c_b=$'\033[1m' c_acc=$'\033[38;5;33m' c_err=$'\033[38;5;203m' c_warn=$'\033[38;5;221m' c_0=$'\033[0m'
step() { printf '%s›%s %s\n' "$c_acc" "$c_0" "$*"; }
ok()   { printf '%s✓%s %s\n' "$c_ok" "$c_0" "$*"; }
warn() { printf '%s!%s %s\n' "$c_warn" "$c_0" "$*"; }
die()  { printf '%s✗ %s%s\n' "$c_err" "$*" "$c_0" >&2; exit 1; }

# SOPR TUN terminal branding.
NEO_NAME='SOPR TUN' NEO_SLUG='sopr-tun' NEO_ACCENT=33
NEO_BANNER=$(cat <<'NEO_BANNER_EOF'
   _____ ___  ____  ____      ________  __  _   __
  / ___// _ \/ __ \/ __ \    /_  __/ / / / | / /
  \__ \ / ___/ /_/ / /_/ /     / / / /_/ /  |/ /
 ___/ // /  / _, _/ _, _/     / / / __  / /|  /
/____//_/  /_/ |_|_/ |_|     /_/ /_/ /_/_/ |_/
NEO_BANNER_EOF
)
# SOPR TUN terminal UI: banner, arrow menu and prompts. Needs bash 4+.
# Set before use: NEO_NAME, NEO_SLUG, NEO_ACCENT (256-colour number), NEO_BANNER.
# Questions and keys are read from /dev/tty, so it all works under
# "curl ... | sudo bash".

NEO_SITE="${NEO_SITE:-github.com/mhsnzar309-netizen/SOPR-TUN}"

if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
  _n0=$'\033[0m' _nB=$'\033[1m' _nD=$'\033[2m' _nA=$'\033[38;5;'"${NEO_ACCENT:-44}"'m'
  _nG=$'\033[38;5;78m' _nY=$'\033[38;5;221m' _nR=$'\033[38;5;203m'
else
  _n0='' _nB='' _nD='' _nA='' _nG='' _nY='' _nR=''
fi

neo_step() { printf '%s›%s %s\n' "$_nA" "$_n0" "$*"; }
neo_ok()   { printf '%s✓%s %s\n' "$_nG" "$_n0" "$*"; }
neo_warn() { printf '%s!%s %s\n' "$_nY" "$_n0" "$*"; }
neo_err()  { printf '%s✗ %s%s\n' "$_nR" "$*" "$_n0" >&2; }
neo_die()  { neo_err "$*"; exit 1; }

# neo_tty: true when someone is at a keyboard we can read from.
neo_tty() { [ -t 1 ] && { : </dev/tty; } 2>/dev/null; }

neo_cols() {
  local c=""
  c=$({ stty size </dev/tty; } 2>/dev/null | awk '{print $2}') || true
  [ -n "$c" ] || c=$(tput cols 2>/dev/null) || true
  [[ "$c" =~ ^[0-9]+$ ]] && [ "$c" -gt 20 ] || c=80
  printf '%s' "$c"
}

neo_rule() {
  local w; w=$(neo_cols); [ "$w" -gt 66 ] && w=66
  local line; printf -v line '%*s' $((w - 2)) ''
  printf ' %s%s%s\n' "$_nD" "${line// /─}" "$_n0"
}

# neo_banner [version] [subtitle]: the product's ASCII name, then one line
# with version and site, then a rule.
neo_banner() {
  printf '\n%s%s%s\n' "$_nA" "$NEO_BANNER" "$_n0"
  printf ' %s◆ %s%s' "$_nA" "$NEO_NAME" "$_n0"
  [ -n "${1:-}" ] && printf ' %s%s%s' "$_nD" "$1" "$_n0"
  [ -n "${2:-}" ] && printf '  %s%s' "$2" "$_n0"
  printf '   %s%s%s\n' "$_nD" "$NEO_SITE" "$_n0"
  neo_rule
}

# _neo_w: display width of a string (UTF-8 aware, Persian included).
_neo_w() { local LC_ALL=C.UTF-8 s="$1"; printf '%s' "${#s}"; }
_neo_cut() { # text width → text cut to width, with … when cut
  local LC_ALL=C.UTF-8 s="$1" n="$2"
  if [ "${#s}" -gt "$n" ] && [ "$n" -gt 1 ]; then printf '%s…' "${s:0:$((n - 1))}"; else printf '%s' "$s"; fi
}

# neo_menu TITLE "Label|hint" ... → NEO_CHOICE = 1..N, or 0 for back/exit.
# ↑/↓ (or k/j) move, Enter picks, digits pick directly, 0 / q / Esc / ← go back.
neo_menu() {
  local title="$1"; shift
  local -a L=() H=()
  local it
  for it in "$@"; do
    L+=("${it%%|*}")
    if [[ "$it" == *"|"* ]]; then H+=("${it#*|}"); else H+=(""); fi
  done
  local n=${#L[@]} sel=0 lw=0 i w
  NEO_CHOICE=0
  for i in "${!L[@]}"; do w=$(_neo_w "${L[$i]}"); [ "$w" -gt "$lw" ] && lw=$w; done

  if ! neo_tty; then # no arrow keys: a numbered list; never read stdin (it may be the script)
    printf '\n %s\n\n' "$title"
    for i in "${!L[@]}"; do printf '  %2d) %s\n' $((i + 1)) "${L[$i]}"; done
    printf '   0) Back\n\n  Choose: '
    local a=""; { IFS= read -r a </dev/tty; } 2>/dev/null || true; echo
    [[ "$a" =~ ^[0-9]+$ ]] && [ "$a" -le "$n" ] && NEO_CHOICE=$a
    return 0
  fi

  local cols; cols=$(neo_cols)
  local saved; saved=$(stty -g </dev/tty 2>/dev/null) || saved=""
  _neo_menu_restore() { [ -n "$saved" ] && stty "$saved" </dev/tty 2>/dev/null; printf '\033[?25h' >/dev/tty; }
  trap '_neo_menu_restore; printf "\n" >/dev/tty; exit 130' INT
  stty -echo -icanon min 1 time 0 </dev/tty 2>/dev/null || true
  printf '\033[?25l' >/dev/tty
  printf '\n %s%s%s\n\n' "$_nB" "$title" "$_n0" >/dev/tty

  local first=1 lines=$((n + 2))
  _neo_menu_draw() {
    [ "$first" = 1 ] || printf '\033[%dA' "$lines" >/dev/tty
    first=0
    local j num lab hint pad room
    for j in "${!L[@]}"; do
      if [ "$j" -lt 9 ] || [ "$n" -ge 10 ]; then num=$(printf '%2d ' $((j + 1))); else num='   '; fi
      lab="${L[$j]}"; w=$(_neo_w "$lab"); printf -v pad '%*s' $((lw - w)) ''
      hint=""; room=$((cols - lw - 12))
      [ -n "${H[$j]}" ] && [ "$room" -gt 8 ] && hint="  $(_neo_cut "${H[$j]}" "$room")"
      if [ "$j" -eq "$sel" ]; then
        printf '\033[2K %s❯ %s%s%s%s%s%s%s\n' "$_nA" "$num" "$_n0" "$_nB" "$lab" "$_n0" "$pad" "$_nD$hint$_n0" >/dev/tty
      else
        printf '\033[2K   %s%s%s%s%s%s\n' "$_nD" "$num" "$_n0" "$lab" "$pad" "$_nD$hint$_n0" >/dev/tty
      fi
    done
    printf '\033[2K\n\033[2K %s↑↓ move · Enter select · 1-%d pick · q back%s\n' "$_nD" "$n" "$_n0" >/dev/tty
  }

  local k rest d2
  _neo_menu_draw
  while :; do
    k=""; IFS= read -rsn1 k </dev/tty || { sel=-1; break; }
    case "$k" in
      $'\033')
        rest=""; IFS= read -rsn2 -t 0.25 rest </dev/tty || true
        case "$rest" in
          '[A'|'OA') sel=$(((sel - 1 + n) % n)) ;;
          '[B'|'OB') sel=$(((sel + 1) % n)) ;;
          '[C'|'OC') break ;;
          '[D'|'OD'|'') sel=-1; break ;;
        esac ;;
      k) sel=$(((sel - 1 + n) % n)) ;;
      j) sel=$(((sel + 1) % n)) ;;
      ''|' ') break ;;
      q|Q) sel=-1; break ;;
      [0-9])
        d2=""
        if [ "$n" -ge 10 ] && [ $((k * 10)) -le "$n" ] && [ "$k" != 0 ]; then
          IFS= read -rsn1 -t 0.7 d2 </dev/tty || true
          [[ "$d2" =~ ^[0-9]$ ]] || d2=""
        fi
        if [ "$k$d2" = 0 ]; then sel=-1; break; fi
        if [ "$((10#$k$d2))" -ge 1 ] && [ "$((10#$k$d2))" -le "$n" ]; then sel=$((10#$k$d2 - 1)); _neo_menu_draw; break; fi ;;
    esac
    _neo_menu_draw
  done
  _neo_menu_restore
  trap - INT
  printf '\n' >/dev/tty
  NEO_CHOICE=$((sel + 1))
}

# neo_ask PROMPT [DEFAULT] → answer on stdout. neo_secret PROMPT → hidden answer.
neo_ask() {
  local a=""
  printf '  %s?%s %s%s ' "$_nA" "$_n0" "$1" "${2:+ ${_nD}[$2]${_n0}}" >/dev/tty
  IFS= read -r a </dev/tty || true
  printf '%s' "${a:-${2:-}}"
}
neo_secret() {
  local a=""
  printf '  %s?%s %s ' "$_nA" "$_n0" "$1" >/dev/tty
  IFS= read -rs a </dev/tty || true
  printf '\n' >/dev/tty
  printf '%s' "$a"
}
# neo_confirm QUESTION [y|n] → 0 for yes.
neo_confirm() {
  local d="${2:-n}" hint a
  [ "$d" = y ] && hint="Y/n" || hint="y/N"
  a=$(neo_ask "$1" "$hint")
  [ "$a" = "$hint" ] && a="$d"
  case "$a" in y|Y|yes|YES|بله|آره) return 0 ;; *) return 1 ;; esac
}
neo_pause() { neo_tty && { printf '\n  %sPress Enter to go back%s' "$_nD" "$_n0" >/dev/tty; IFS= read -r _ </dev/tty || true; printf '\n'; }; return 0; }

# <<< neo-ui <<<

# fetch URL FILE [progress]: downloads, and if a configured proxy is the
# problem (a common cause of "failed to connect to 127.0.0.1"), retries
# without any proxy.
fetch() {
  local opts=(-fL --retry 2 --connect-timeout 15)
  [ "${3:-}" = progress ] && opts+=(--progress-bar) || opts+=(-sS)
  curl "${opts[@]}" "$1" -o "$2" && return 0
  warn "download failed; retrying without proxy settings"
  curl "${opts[@]}" --noproxy '*' "$1" -o "$2"
}

[ "$(id -u)" -eq 0 ] || die "run as root: curl -fsSL ... | sudo bash"
[ "$(uname -s)" = "Linux" ] || die "SOPR TUN runs on Linux"
case "$(uname -m)" in
  x86_64|amd64) ARCH=amd64 ;;
  aarch64|arm64) ARCH=arm64 ;;
  *) die "unsupported CPU $(uname -m) (amd64 and arm64 only)" ;;
esac
NAME="sopr-tun-linux-$ARCH"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# Which instance: the default one keeps every name it always had; a named
# one gets names of its own (see "sopr-tun instance").
[ "$INSTANCE" = "default" ] && INSTANCE=""
if [ -n "$INSTANCE" ]; then
  printf '%s' "$INSTANCE" | grep -Eq '^[a-z][a-z0-9]{0,11}$' || die "invalid instance name '$INSTANCE' (1-12 of a-z, 0-9, starting with a letter)"
  BIN="/usr/local/bin/neotunnel-$INSTANCE" UNIT="neotunnel-$INSTANCE" STATE="/etc/neotunnel-$INSTANCE"
  MODFILE="/etc/modules-load.d/neotunnel-$INSTANCE.conf" CMD="sopr-tun-$INSTANCE"
  NT() { "$BIN" --instance "$INSTANCE" "$@"; }
  export SOPR_TUN_INSTANCE="$INSTANCE" NEOTUNNEL_INSTANCE="$INSTANCE"
else
  [ -z "$IFPREFIX" ] || die "--ifprefix is only for a named instance (--instance NAME)"
  BIN="/usr/local/bin/neotunnel" UNIT="neotunnel" STATE="/etc/neotunnel"
  MODFILE="/etc/modules-load.d/neotunnel.conf" CMD="sopr-tun"
  NT() { "$BIN" "$@"; }
  unset SOPR_TUN_INSTANCE NEOTUNNEL_INSTANCE
fi

ALIAS="/usr/local/bin/$CMD"
if [ -e "$ALIAS" ] || [ -L "$ALIAS" ]; then
  [ "$(readlink "$ALIAS" 2>/dev/null || true)" = "$BIN" ] || die "$ALIAS already exists; move it before installing SOPR TUN"
fi

neo_banner "installer"; echo
if [ "$PROFILE" = auto ]; then
  # A container may see the host's RAM in /proc/meminfo.
  if [ -f "$STATE/low-memory" ] || awk '/^MemTotal:/ {exit !($2 > 0 && $2 <= 1310720)}' /proc/meminfo; then
    PROFILE=low
  fi
  for limit in /sys/fs/cgroup/memory.max /sys/fs/cgroup/memory/memory.limit_in_bytes; do
    [ -r "$limit" ] || continue
    cap=$(<"$limit")
    if [[ "$cap" =~ ^[0-9]+$ ]] && ((cap > 0 && cap <= 1342177280)); then PROFILE=low; fi
  done
fi
if [ "$PROFILE" = low ]; then
  BOOST=0
  step "Low memory: 1 CPU, smaller buffers, no network boost"
fi
[ -n "$INSTANCE" ] && printf '  %sinstance %s: beside the default SOPR TUN, sharing nothing with it%s\n\n' "$c_dim" "$INSTANCE" "$c_0"

# 1. Binary ---------------------------------------------------------------
if [ -n "$BINARY" ]; then
  step "using local binary $BINARY"
  cp "$BINARY" "$TMP/$NAME"
  # The checksums may have been saved on Windows (CRLF) or written by
  # "sha256sum -b" ("*name"): read them either way.
  [ -f "$(dirname "$BINARY")/SHA256SUMS" ] && tr -d '\r' < "$(dirname "$BINARY")/SHA256SUMS" | sed 's/ \*/  /' | grep " $NAME\$" > "$TMP/SHA256SUMS" || true
else
  if [ "$VERSION" = "sopr-0.9.3" ] || [ "$VERSION" = "latest" ]; then
    BASE="https://raw.githubusercontent.com/$REPO/packages-0.9.3"
  else
    BASE="https://github.com/$REPO/releases/download/$VERSION"
  fi
  command -v curl >/dev/null || { apt-get update -qq && apt-get install -y -qq curl >/dev/null; }
  step "downloading $NAME ($VERSION)"
  fetch "$BASE/$NAME" "$TMP/$NAME" progress || die "download failed: $BASE/$NAME
  No access to GitHub from this server? Download the file elsewhere, copy it here and run:
  chmod +x ./$NAME && sudo ./$NAME setup"
  fetch "$BASE/SHA256SUMS" "$TMP/SHA256SUMS.all" || die "could not download the checksums"
  grep " $NAME\$" "$TMP/SHA256SUMS.all" > "$TMP/SHA256SUMS" || die "no checksum for $NAME in the release"
fi
if [ -s "$TMP/SHA256SUMS" ]; then
  (cd "$TMP" && sha256sum -c --quiet SHA256SUMS) || die "checksum mismatch: the download is corrupted or was tampered with"
  ok "checksum verified"
else
  warn "no SHA256SUMS next to the binary; skipping verification"
fi
chmod +x "$TMP/$NAME"
"$TMP/$NAME" version >/dev/null || die "the binary does not run on this system"

# Rule zero for a named instance: before anything changes, check that none
# of its names (interfaces, nft tables, ip rule priorities, ports) is
# taken, and remember what runs now, to check it still does afterwards.
PRE_ACTIVE="" PRE_PORTS="" FRESH=0
if [ -n "$INSTANCE" ]; then
  "$TMP/$NAME" --instance "$INSTANCE" instance >/dev/null 2>&1 || die "this release has no instance mode; use a newer one"
  PRE=()
  [ -n "$IFPREFIX" ] && PRE+=(--ifprefix "$IFPREFIX")
  [ -n "$PORT" ] && PRE+=(--panel-port "$PORT")
  if [ -f "$STATE/instance.json" ]; then
    step "instance $INSTANCE is installed: upgrading it"
  else
    FRESH=1
    step "preflight: is everything instance $INSTANCE needs free?"
  fi
  "$TMP/$NAME" --instance "$INSTANCE" instance preflight "${PRE[@]}" || die "preflight failed: nothing was changed"
  PRE_ACTIVE=$(systemctl list-units --type=service --state=active --no-legend --plain 2>/dev/null | awk '{print $1}' | sort -u || true)
  command -v ss >/dev/null && PRE_PORTS=$(ss -Hltn 2>/dev/null | awk '{print $4}' | sort -u || true)
fi

# 2. System ---------------------------------------------------------------
step "loading kernel modules"
MODULES="sit ipip ip6_tunnel ip_gre ip6_gre vxlan geneve fou wireguard tun l2tp_eth l2tp_ip l2tp_ip6 xfrm_user esp4 esp6"
for m in $MODULES; do modprobe "$m" 2>/dev/null || true; done
printf '%s\n' $MODULES > "$MODFILE"
if ! command -v nft >/dev/null; then
  step "installing nftables"
  (apt-get update -qq && apt-get install -y -qq nftables) >/dev/null 2>&1 || warn "could not install nftables (no package mirror?); port forwarding needs it: apt install nftables"
fi

UPGRADE=0
[ -x "$BIN" ] && UPGRADE=1
install -m 755 "$TMP/$NAME" "$BIN"
if [ -n "$INSTANCE" ]; then
  INIT=()
  [ -n "$IFPREFIX" ] && INIT+=(--ifprefix "$IFPREFIX")
  NT instance init "${INIT[@]}" >/dev/null || die "could not record instance $INSTANCE"
fi
ok "$CMD $(NT version) installed"

if [ "$PROFILE" = low ]; then
  mkdir -p -m 700 "$STATE"
  touch "$STATE/low-memory"
elif [ "$PROFILE" = standard ]; then
  rm -f "$STATE/low-memory"
fi

# A named instance leaves the tuning to the default one when it has it.
if [ "$BOOST" = 1 ] && { [ -z "$INSTANCE" ] || [ ! -f /etc/sysctl.d/90-neotunnel.conf ]; }; then
  NT boost >/dev/null 2>&1 && ok "network boost applied (BBR, fq, buffers)" || true
fi

# 3. Panel ----------------------------------------------------------------
CREDS=""
if [ "$PANEL" = 1 ]; then
  if NT panel info >/dev/null 2>&1 && [ -z "$PORT" ]; then
    ok "panel already set up; keeping its port and password"
  else
    ARGS=()
    [ -n "$PORT" ] && ARGS+=(--port "$PORT")
    CREDS=$(NO_COLOR=1 NT panel setup "${ARGS[@]}") || die "panel setup failed"
  fi
fi

# 4. Service --------------------------------------------------------------
NT install >/dev/null
ok "service running (systemd unit: $UNIT)"
[ "$UPGRADE" = 1 ] && ok "upgrade complete; configuration kept"
ln -sfn "$BIN" "$ALIAS"

# Postflight for a new named instance: every service that ran before still
# runs and every TCP listener still listens; otherwise it is taken away.
if [ "$FRESH" = 1 ]; then
  sleep 2
  POST_ACTIVE=$(systemctl list-units --type=service --state=active --no-legend --plain 2>/dev/null | awk '{print $1}' | sort -u || true)
  GONE=$(comm -23 <(printf '%s\n' "$PRE_ACTIVE") <(printf '%s\n' "$POST_ACTIVE") | grep -v '^$' || true)
  if command -v ss >/dev/null; then
    POST_PORTS=$(ss -Hltn 2>/dev/null | awk '{print $4}' | sort -u || true)
    LOST=$(comm -23 <(printf '%s\n' "$PRE_PORTS") <(printf '%s\n' "$POST_PORTS") | grep -v '^$' || true)
    [ -n "$LOST" ] && GONE="$GONE $(printf 'listener:%s ' $LOST)"
  fi
  if [ -n "${GONE// /}" ]; then
    warn "after installing instance $INSTANCE these stopped: $GONE"
    NT uninstall -y >/dev/null 2>&1 || true
    rm -f "$MODFILE"
    die "instance $INSTANCE was rolled back; nothing else was changed"
  fi
  ok "postflight: everything that ran before still runs"
fi

echo
if [ "$PANEL" = 1 ]; then
  printf '  %sWeb panel%s\n' "$c_b" "$c_0"
  if [ -n "$CREDS" ]; then
    printf '%s\n' "$CREDS" | sed -n '/address\|username\|password/p'
    echo
    printf '  %sSave the password now: it is shown only once (reset: %s panel password).%s\n' "$c_warn" "$CMD" "$c_0"
  else
    NO_COLOR=1 NT panel info | sed -n '/address\|username/p'
  fi
  printf '  %sThe certificate is self-signed: accept the browser warning once.%s\n\n' "$c_dim" "$c_0"
fi
printf '  Manage everything from the terminal with: %s%s%s\n' "$c_b" "$CMD" "$c_0"
printf '  Releases: %shttps://github.com/mhsnzar309-netizen/SOPR-TUN/releases%s\n\n' "$c_b" "$c_0"

# Show the main login before the optional install, even if its download fails.
if [ "$XUI" = 1 ]; then
  step "installing the prebuilt Xray panel v2.8.1"
  NT xui install || die "SOPR TUN is installed, but the Xray panel did not finish installing; retry with: sudo $CMD xui install"
fi

# 5. Menu -----------------------------------------------------------------
# Open the menu on the user's terminal (stdin is this script when piped).
if [ "$MENU" = 1 ] && [ -t 1 ] && { : </dev/tty; } 2>/dev/null; then
  printf '  %sPress Enter to open the menu (Ctrl+C to skip)…%s ' "$c_acc" "$c_0"
  if read -r _ </dev/tty; then
    exec "$BIN" </dev/tty
  fi
fi
