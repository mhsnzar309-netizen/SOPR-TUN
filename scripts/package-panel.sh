#!/usr/bin/env bash
# Release host only. Usage: bash scripts/package-panel.sh amd64 /path/to/3x-ui dist
set -euo pipefail
arch=${1:?specify amd64 or arm64}
src=${2:?specify the upstream checkout}
out=${3:-dist}
commit=3764ece26c7496be421f42975fe32c2f4b3b0687
case "$arch" in amd64|arm64) ;; *) exit 2 ;; esac
if [[ $(git -C "$src" rev-parse HEAD) != "$commit" ]]; then
  echo "Expected the v2.8.1 source commit $commit" >&2
  exit 1
fi
mkdir -p "$out"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
git -C "$src" archive --format=tar.gz --prefix=3x-ui-2.8.1/ "$commit" > "$out/x-ui-v2.8.1-source.tar.gz"
tar -xzf "$out/x-ui-v2.8.1-source.tar.gz" -C "$work"
panel="$work/3x-ui-2.8.1"
(
  cd "$panel"
  CGO_ENABLED=1 GOOS=linux GOARCH="$arch" go build -mod=readonly -buildvcs=false \
    -trimpath -tags netgo,osusergo,sqlite_omit_load_extension \
    -ldflags '-s -w -linkmode external -extldflags -static -X x-ui/config.version=v2.8.1' \
    -o x-ui main.go
)
chmod 755 "$panel/x-ui" "$panel/x-ui.sh"
chmod 644 "$panel/x-ui.service" "$panel/LICENSE"
tar -C "$panel" --mtime=@0 --owner=0 --group=0 --numeric-owner \
  -czf "$out/x-ui-v2.8.1-linux-$arch.tar.gz" x-ui x-ui.service x-ui.sh LICENSE
sha256sum "$out/x-ui-v2.8.1-linux-$arch.tar.gz"
