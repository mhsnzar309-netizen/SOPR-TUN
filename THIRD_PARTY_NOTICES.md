# Third-party notices

SOPR TUN's own license and required copyright notice are in [LICENSE](LICENSE).

## Xray panel v2.8.1

The optional Xray panel is built at install time from the `v2.8.1` source tag of
[3X-UI](https://github.com/MHSanaei/3x-ui). The upstream source is licensed
under GNU GPL v3.0; its full license is included in the source checkout that
the installer fetches. SOPR TUN keeps the panel as a separate executable and
systemd service and does not bundle or modify its web assets.

The requested tag is marked deprecated upstream and has no official Linux
release archives. The installer therefore builds the pinned source commit
`3764ece26c7496be421f42975fe32c2f4b3b0687` and separately downloads Xray Core
`v25.9.11`, checking both tool archives against published SHA-256 digests.

## Xray Core

The panel's Xray engine is downloaded from
[XTLS/Xray-core](https://github.com/XTLS/Xray-core) at `v25.9.11`. The upstream
project uses the Mozilla Public License 2.0; its license text is available in
the source repository.

