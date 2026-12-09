# Changelog

All notable changes to this project are listed here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow [Semantic Versioning](https://semver.org/).

## [1.0.0] - 2026-12-10

First release.

### Added

- `velonet.sh`: one-command network check, run with `curl -sL https://velordp.cloud/net.sh | bash`.
- Public IPv4 and IPv6 address and country, from `https://velordp.cloud/ip`.
- Latency (TCP connect time, best of 3, no root) to Cloudflare, Google and Quad9 anycast, six AWS regions in Europe, the US and Asia, and VeloRDP in Amsterdam.
- DNS lookup time through your own resolver and 1.1.1.1, 8.8.8.8 and 9.9.9.9 with `dig` or `drill`; your own resolver only, through curl, without them.
- Path MTU to Amsterdam with "don't fragment" pings (Linux, macOS, FreeBSD and Windows ping).
- IPv6 check, including "this machine has IPv6 but it does not reach the internet".
- `--speed`: download test from Amsterdam (10 MB, then 100 MB on a fast line).
- `--json` output, `--no-color` and `NO_COLOR`, `--help`, `--version`.
- Runs on bash 3.2 and newer; CI with ShellCheck, `bash -n` and a smoke test on Linux and macOS.

[1.0.0]: https://github.com/sexfrance/network-test-cli/releases/tag/v1.0.0
