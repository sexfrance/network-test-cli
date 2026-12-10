<p align="center"><img src="assets/banner.png" alt="network-test-cli: What is my IP, latency and speed, from your terminal" width="100%"></p>

# network-test-cli

**What is my IP, latency, DNS, MTU and speed test from your terminal.** One command, nothing to install, no root. Free and open source, by [VeloRDP](https://velordp.cloud).

[![CI](https://github.com/sexfrance/network-test-cli/actions/workflows/ci.yml/badge.svg)](https://github.com/sexfrance/network-test-cli/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![Bash 3.2+](https://img.shields.io/badge/bash-3.2%2B-4EAA25?logo=gnubash&logoColor=white)](velonet.sh)
[![Linux | macOS](https://img.shields.io/badge/runs%20on-Linux%20%7C%20macOS%20%7C%20WSL-555)](#requirements)

```sh
curl -sL https://velordp.cloud/net.sh | bash
```

<p align="center"><img src="assets/demo.png" alt="network-test-cli example" width="90%"></p>

Just want your IP address?

```sh
curl velordp.cloud/ip
```

network-test-cli is a small bash script, `velonet.sh`, that checks your internet connection from the command line. It shows **your public IP address** (IPv4 and IPv6) and its country, runs a **latency test** to Europe, the US and Asia (TCP connect time, like ping but without root), measures **DNS resolver latency**, finds your **path MTU**, checks **IPv6 connectivity**, and can run a quick **download speed test**. Use it on a new VPS, a home connection, a CI runner or a container, read the table, or pipe `--json` into your own scripts.

## Contents

- [Example](#example)
- [Options](#options)
- [What is my IP from the terminal](#what-is-my-ip-from-the-terminal)
- [JSON output](#json-output)
- [How it measures](#how-it-measures)
- [Privacy: what it contacts](#privacy-what-it-contacts)
- [Requirements](#requirements)
- [Read it before you run it](#read-it-before-you-run-it)
- [Contributing](#contributing) and [license](#license)

## Example

A real run from a Debian 12 container in Europe (the address is replaced with a documentation example):

```text
$ curl -sL https://velordp.cloud/net.sh | bash -s -- --speed
velonet 1.0.0 network check

  Public IP
    IPv4         203.0.113.7
    IPv6         none

  Latency  TCP connect time, best of 3 (average)
    VeloRDP             Amsterdam, NL            30.7 ms (36.1)
    Cloudflare 1.1.1.1  anycast, nearest site    10.1 ms (13.1)
    Google 8.8.8.8      anycast, nearest site    22.6 ms (31.0)
    Quad9 9.9.9.9       anycast, nearest site    26.0 ms (27.4)
    AWS eu-central-1    Frankfurt, DE            22.4 ms (24.9)
    AWS eu-west-2       London, GB               31.7 ms (33.9)
    AWS us-east-1       Virginia, US            114.2 ms (130.7)
    AWS us-west-2       Oregon, US              215.6 ms (221.0)
    AWS ap-southeast-1  Singapore, SG           177.6 ms (179.4)
    AWS ap-northeast-1  Tokyo, JP               264.4 ms (269.7)

  DNS lookup  example.com, best of 2
    Your resolver (192.168.65.7)        4 ms
    Cloudflare 1.1.1.1                  8 ms
    Google 8.8.8.8                     24 ms
    Quad9 9.9.9.9                      16 ms

  Connection
    MTU          1500 bytes on the path to Amsterdam
    IPv6         not available here (IPv4 only, which is common and works fine)

  Download  from Amsterdam
    Speed        72.4 Mbit/s (100mb.bin, 11.59 s)

velonet by VeloRDP - Linux VPS in Amsterdam - https://velordp.cloud
```

When the country of your address is known, a `Country` row follows the IPv6 line. The whole check takes about 5 seconds; `--speed` adds the download. Colours mark latency under 50 ms green, under 150 ms yellow, and above that red.

## Options

Pass options to the one-liner after `bash -s --`:

```sh
curl -sL https://velordp.cloud/net.sh | bash -s -- --speed
curl -sL https://velordp.cloud/net.sh | bash -s -- --json
```

| Option | What it does |
|---|---|
| `--json` | Print one JSON object instead of the table. |
| `--speed` | Also run a download speed test from Amsterdam: 10 MB, then 100 MB when the first took under 2 seconds. |
| `--no-color` | Plain text, no colours. Setting `NO_COLOR=1` does the same. |
| `-h`, `--help` | Show the help. |
| `-V`, `--version` | Show the version. |

## What is my IP from the terminal

`velordp.cloud/ip` answers command-line tools with your address as plain text, and browsers with a page.

```sh
curl velordp.cloud/ip            # your IP, as plain text
curl -4 velordp.cloud/ip         # your IPv4 address
curl -6 velordp.cloud/ip         # your IPv6 address (fails if you have none)
curl velordp.cloud/ip.json       # IP, version and country as JSON
curl velordp.cloud/ip/country    # two-letter country code (XX when unknown)
wget -qO- velordp.cloud/ip       # the same with wget
```

On Windows, in PowerShell:

```powershell
irm velordp.cloud/ip
```

`/ip.json` looks like this:

```json
{
  "ip": "203.0.113.7",
  "version": 4,
  "country": "NL",
  "country_name": "Netherlands",
  "by": "VeloRDP",
  "about": "https://velordp.cloud/ip"
}
```

The country comes from Cloudflare's IP location data. There is no ASN or provider field, because there is no trustworthy source for one behind this service and it does not guess. The answers are never cached, so you always see your own address. Scripts can ask up to 120 times a minute from one address.

## JSON output

`--json` prints everything the table shows, for scripts and monitoring:

```sh
# Regions slower than 100 ms
curl -sL https://velordp.cloud/net.sh | bash -s -- --json | jq -r '.latency[] | select(.min_ms > 100) | .where'

# Just the public IPv4
curl -sL https://velordp.cloud/net.sh | bash -s -- --json | jq -r .ip.v4
```

Fields: `ip` (`v4`, `v6`, `country`), `latency[]` (`name`, `where`, `min_ms`, `avg_ms`, `sent`, `received`), `dns[]` (`resolver`, `server`, `query`, `ms`), `mtu` (`target`, `bytes`, `note`), `ipv6` (`works`, `global_address_without_route`), `speed` (`null` without `--speed`). A value that could not be measured is `null`, never a guess.

## How it measures

| Check | How |
|---|---|
| Public IPv4 and IPv6 | `curl -4` and `curl -6` to `https://velordp.cloud/ip`. |
| Latency | Three TCP connections to each endpoint with curl. Only the TCP handshake is timed (curl's `time_connect` minus the DNS lookup), so the figure is one network round trip, close to what ping shows, and it needs no root. The anycast resolvers answer from their nearest site; each AWS endpoint stays in one region. |
| DNS lookup | `dig` (or `drill`) asks your own resolver and 1.1.1.1, 8.8.8.8 and 9.9.9.9 for `example.com`, twice each, and keeps the faster answer. Without dig or drill, it times your own resolver through curl. |
| Path MTU | `ping` with "don't fragment" to VeloRDP in Amsterdam, starting at 1500 bytes. Most systems name the limit straight away; otherwise it searches for it. Works with the ping of Linux (iputils), macOS, FreeBSD and Windows. BusyBox ping (Alpine) cannot set "don't fragment", and networks that block ICMP get no reply: both get a clear note instead of a number. |
| IPv6 | Works when the `curl -6` lookup succeeds. If it fails while the machine has a global IPv6 address, it says so: that usually means a routing or firewall problem. |
| Download speed | Test files on VeloRDP's Amsterdam test host (`ping.velordp.cloud:8443/lg/`). The host allows a few downloads per minute per address; if you hit that, the script says so and suggests waiting a minute. |

## Privacy: what it contacts

The script only sends requests; it uploads nothing about your machine, and its results stay in your terminal. It contacts:

- `velordp.cloud` for your IP address and country, and `ping.velordp.cloud:8443` for the Amsterdam latency check and the speed test files;
- `1.1.1.1`, `8.8.8.8` and `9.9.9.9` (latency and DNS), and `dynamodb.<region>.amazonaws.com` in six AWS regions (latency only);
- `example.com`, through your resolver, for the DNS check.

velordp.cloud reads your address from the request to answer you and does not save it. Requests to `/ip` count per address for one minute to stop abuse, and the count is then deleted. Like any website, the requests pass through Cloudflare and VeloRDP's web server on their way.

## Requirements

- bash 3.2 or newer (the version macOS ships works) and `curl`.
- Optional: `dig` or `drill` for the public resolver comparison (`dnsutils` or `bind-utils`, `ldns-utils` / `ldns`), and `ping` for the MTU check. Without them those rows say what is missing; everything else still runs.
- Linux, macOS, WSL and Git Bash on Windows. Tested on Debian, Ubuntu and Alpine (bash 3.2 and 5), WSL and Git Bash; CI runs it on Linux and on macOS's own bash 3.2.
- Nothing needs root, nothing is installed, and the only thing it writes is a temporary folder that it removes at the end.

## Read it before you run it

Piping a script into bash means trusting it. You can read it first; it is one file:

```sh
curl -sL https://velordp.cloud/net.sh -o velonet.sh
less velonet.sh
bash velonet.sh
```

Or clone this repository and run `./velonet.sh`. The whole script sits inside one function that is called on the last line, so a download that is cut short never runs half a script.

## Contributing

Bug reports, new checks and fixes are welcome. [CONTRIBUTING.md](CONTRIBUTING.md) explains how to test a change (ShellCheck, `bash -n` and the smoke test, which CI runs on Linux and on macOS's bash 3.2).

## License

[MIT](LICENSE), © VeloRDP.

---

Made by [VeloRDP](https://velordp.cloud): Linux VPS hosting in Amsterdam.
