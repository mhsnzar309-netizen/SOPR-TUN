# Third-party notices

SOPR TUN's own license and required copyright notice are in [LICENSE](LICENSE).

## Xray panel v2.8.1

The optional panel is an independent build of [3X-UI](https://github.com/MHSanaei/3x-ui)
v2.8.1, commit `3764ece26c7496be421f42975fe32c2f4b3b0687`. The upstream
tag is deprecated. These are SOPR TUN builds, distributed as a separate
executable and systemd service. Each panel archive includes its GPL v3 license.
The corresponding [source archive](https://raw.githubusercontent.com/mhsnzar309-netizen/SOPR-TUN/ebc88139c120c3a6b6287a4ed0bd9b4969c6ed08/x-ui-v2.8.1-source.tar.gz)
is available alongside the binaries and contains the pinned go.mod and go.sum.

To rebuild on a build host, check out that commit and use
`bash scripts/package-panel.sh amd64 /path/to/3x-ui dist`. The release uses
Go 1.27.5 with CGO enabled, GCC on Linux amd64 and Zig 0.14.1
(`CC="zig cc -target aarch64-linux-musl"`) for the arm64 build.
The installer verifies both the panel archive and the separate Xray Core
download against SHA-256 values pinned in `internal/xui/install.sh`.

## Xray Core

The panel's Xray engine is downloaded from
[XTLS/Xray-core](https://github.com/XTLS/Xray-core) at `v25.9.11`. The upstream
project uses the Mozilla Public License 2.0; its license text is available in
the source repository.

