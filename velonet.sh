#!/usr/bin/env bash
# velonet: a quick network check from your terminal, by VeloRDP.
# https://github.com/sexfrance/network-test-cli (MIT licence)
#
#   curl -sL https://velordp.cloud/net.sh | bash
#   curl -sL https://velordp.cloud/net.sh | bash -s -- --json
#   curl -sL https://velordp.cloud/net.sh | bash -s -- --speed
#
# What it checks:
#   - your public IPv4 and IPv6 address, and their country
#     (https://velordp.cloud/ip)
#   - TCP connect time to public endpoints in Europe, the US and Asia, and to
#     VeloRDP in Amsterdam
#   - DNS lookup time through your own resolver and three public ones
#   - the path MTU to Amsterdam (ping with "don't fragment"), and whether
#     IPv6 works
#   - with --speed: download speed from Amsterdam
#
# Nothing needs root, nothing is installed, and nothing is written outside a
# temporary folder that is removed at the end. Needs bash 3.2 or newer (the
# bash macOS ships) and curl. dig (or drill) and ping are used when they are
# there; without them, those checks say so and the rest still run.
#
# Everything runs inside main(), called on the last line: bash has to read
# the whole file before anything starts, so a download cut short never runs
# half a script.

set -u
export LC_ALL=C

VERSION="1.0.0"
REPO="https://github.com/sexfrance/network-test-cli"
SITE="${VELONET_SITE:-https://velordp.cloud}"
# VeloRDP's test host in Amsterdam: /ping answers 204 with no body (made for
# latency checks), /lg/ holds the download test files.
TEST_HOST="ping.velordp.cloud"
TEST_ORIGIN="https://${TEST_HOST}:8443"
DNS_NAME="example.com"
UA="velonet/${VERSION}"

# Latency targets, one per line: name|where|URL. Only the TCP connect is
# timed (the DNS lookup and TLS are left out), so the figure is one network
# round trip. The anycast addresses answer from whichever of their sites is
# nearest to you; each AWS endpoint sits in one fixed region. The AWS
# endpoints are asked over plain HTTP: the request carries nothing, and
# skipping TLS halves the time a far region takes.
TARGETS="VeloRDP|Amsterdam, NL|${TEST_ORIGIN}/ping
Cloudflare 1.1.1.1|anycast, nearest site|https://1.1.1.1/
Google 8.8.8.8|anycast, nearest site|https://8.8.8.8/
Quad9 9.9.9.9|anycast, nearest site|https://9.9.9.9/
AWS eu-central-1|Frankfurt, DE|http://dynamodb.eu-central-1.amazonaws.com/ping
AWS eu-west-2|London, GB|http://dynamodb.eu-west-2.amazonaws.com/ping
AWS us-east-1|Virginia, US|http://dynamodb.us-east-1.amazonaws.com/ping
AWS us-west-2|Oregon, US|http://dynamodb.us-west-2.amazonaws.com/ping
AWS ap-southeast-1|Singapore, SG|http://dynamodb.ap-southeast-1.amazonaws.com/ping
AWS ap-northeast-1|Tokyo, JP|http://dynamodb.ap-northeast-1.amazonaws.com/ping"

usage() {
  cat <<EOF
velonet ${VERSION}: a quick network check from your terminal, by VeloRDP.

Usage:
  velonet.sh [options]
  curl -sL https://velordp.cloud/net.sh | bash -s -- [options]

Options:
  --json         print one JSON object instead of the table
  --speed        also time a download from Amsterdam (10 MB, then 100 MB
                 when the line is fast)
  --no-color     plain text without colours (NO_COLOR=1 works too)
  -h, --help     show this help
  -V, --version  show the version

Checks your public IPv4 and IPv6, latency to Europe, the US and Asia, DNS
lookup time, the path MTU and IPv6. Takes about 5 seconds. Nothing needs
root, nothing is installed or saved.

Source and issues: ${REPO}
EOF
}

have() { command -v "$1" >/dev/null 2>&1; }

# ---------------------------------------------------------------------------
# Measurements. Each *_job writes its result to a file in $TMP, so they can
# run side by side in the background.
# ---------------------------------------------------------------------------

# First line of a URL's body into file $2, extra curl options after that.
fetch_line() {
  local url=$1 out=$2
  shift 2
  curl -q -s -f --connect-timeout 3 --max-time 6 -A "$UA" "$@" "$url" 2>/dev/null |
    head -n 1 | tr -d '\r' >"$out"
}

# One TCP connect to a URL. Prints the connect time in ms (one decimal), or
# nothing and a non-zero status when it failed. curl reports the connect time
# even when TLS or HTTP fails afterwards; only the TCP part is used.
tcp_ms() {
  local t
  t=$(curl -q -s -o /dev/null --connect-timeout 3 --max-time 5 \
    -w '%{time_namelookup} %{time_connect}' "$1" 2>/dev/null)
  printf '%s\n' "$t" | awk '{ if (NF < 2 || $2 + 0 <= 0) exit 1; printf "%.1f\n", ($2 - $1) * 1000 }'
}

# Three connects in a row. Writes "best average answered" to file $2
# ("- - 0" when none answered).
latency_job() {
  local ms list=""
  for _ in 1 2 3; do
    if ms=$(tcp_ms "$1"); then list="$list $ms"; fi
  done
  printf '%s\n' "$list" | awk '{
    if (NF == 0) { print "- - 0"; exit }
    min = $1 + 0; sum = 0
    for (i = 1; i <= NF; i++) { sum += $i; if ($i + 0 < min) min = $i + 0 }
    printf "%.1f %.1f %d\n", min, sum / NF, NF
  }' >"$2"
}

# Two lookups of $DNS_NAME through one resolver ($1; empty = this machine's
# own). Writes "best_ms server" to file $2, "-" for what is unknown.
dns_job() {
  local server=$1 out=$2 res ms best="" used=$1
  for _ in 1 2; do
    if have dig; then
      res=$(dig +tries=1 +time=2 +noall +stats ${server:+"@$server"} "$DNS_NAME" A 2>/dev/null)
    else
      res=$(drill "$DNS_NAME" ${server:+"@$server"} A 2>/dev/null)
    fi
    ms=$(printf '%s\n' "$res" | awk '/Query time:/ { print $4; exit }')
    if [ -z "$used" ]; then
      used=$(printf '%s\n' "$res" | awk '/SERVER:/ { sub(/#.*/, "", $3); print $3; exit }')
    fi
    case "$ms" in '' | *[!0-9]*) continue ;; esac
    if [ -z "$best" ] || [ "$ms" -lt "$best" ]; then best=$ms; fi
  done
  printf '%s %s\n' "${best:--}" "${used:--}" >"$out"
}

# Without dig or drill: this machine's resolver only, timed by curl.
dns_curl_job() {
  local t best=""
  for _ in 1 2; do
    t=$(curl -q -s -o /dev/null -I --connect-timeout 3 --max-time 5 \
      -w '%{time_namelookup}' "https://${DNS_NAME}/" 2>/dev/null)
    t=$(printf '%s\n' "$t" | awk '{ if ($1 + 0 > 0) printf "%.1f\n", $1 * 1000 }')
    [ -n "$t" ] || continue
    if [ -z "$best" ] || awk -v a="$t" -v b="$best" 'BEGIN { exit !(a < b) }'; then best=$t; fi
  done
  printf '%s %s\n' "${best:--}" "-" >"$1"
}

# One ping to $PING_DEST, numeric output (no reverse DNS lookups). With $1,
# "don't fragment" and $1 bytes of payload: IP and ICMP headers add 28, so
# 1472 bytes of payload is a 1500-byte packet. Prints ping's output; the
# exit status is ping's.
ping_once() {
  local size=${1:-}
  case "$OS" in
    Linux)
      if [ -n "$size" ]; then
        ping -n ${PING4:+"$PING4"} -c 1 -W 1 -M "do" -s "$size" "$PING_DEST"
      else
        ping -n ${PING4:+"$PING4"} -c 1 -W 2 "$PING_DEST"
      fi
      ;;
    Darwin | FreeBSD | DragonFly)
      if [ -n "$size" ]; then
        ping -n -c 1 -W 1000 -D -s "$size" "$PING_DEST"
      else
        ping -n -c 1 -W 2000 "$PING_DEST"
      fi
      ;;
    MINGW* | MSYS* | CYGWIN*)
      # Windows ping can exit 0 on an ICMP error from a router; only a real
      # echo reply carries "TTL=", in every language Windows prints.
      local w
      if [ -n "$size" ]; then
        w=$(ping -n 1 -w 1000 -f -l "$size" "$PING_DEST" 2>&1)
      else
        w=$(ping -n 1 -w 2000 "$PING_DEST" 2>&1)
      fi
      printf '%s\n' "$w"
      case "$w" in *TTL=*) return 0 ;; *) return 1 ;; esac
      ;;
    *) return 2 ;;
  esac 2>&1
}

ping_df() { ping_once "$1" >/dev/null; }

# Largest packet that reaches Amsterdam unfragmented. Sets MTU (bytes) or
# MTU_NOTE (why it could not be measured).
mtu_check() {
  local out ip hint lo hi mid
  MTU="" MTU_NOTE=""
  if ! have ping; then MTU_NOTE="ping is not installed"; return; fi
  PING4="" PING_DEST=$TEST_HOST
  if [ "$OS" = Linux ] && ping -n -4 -c 1 -W 1 127.0.0.1 >/dev/null 2>&1; then PING4="-4"; fi
  if ! out=$(ping_once); then MTU_NOTE="no ping reply; ICMP may be filtered on this network"; return; fi
  # Later probes go to the address ping printed, "(203.0.113.7)" or
  # "[203.0.113.7]": one DNS lookup instead of one per probe.
  ip=$(printf '%s\n' "$out" | sed -n 's/^[^([]*[([]\([0-9][0-9.]*\)[])].*/\1/p' | head -n 1)
  if [ -n "$ip" ]; then PING_DEST=$ip; fi
  if out=$(ping_once 1472); then MTU=1500; return; fi
  # Linux and macOS usually name the limit straight away ("mtu=1492",
  # "frag needed and DF set (MTU 1492)"). One probe confirms it.
  hint=$(printf '%s\n' "$out" | sed -n 's/.*[Mm][Tt][Uu][ =]*\([0-9][0-9]*\).*/\1/p' | head -n 1)
  if [ -n "$hint" ] && [ "$hint" -ge 576 ] && [ "$hint" -lt 1500 ] &&
    ping_df $((hint - 28)); then
    MTU=$hint
    return
  fi
  if ping_df 1172; then
    lo=1172 hi=1472
  elif ping_df 548; then
    lo=548 hi=1172
  else
    MTU_NOTE="this ping cannot set \"don't fragment\""
    return
  fi
  # lo gets through, hi does not.
  while [ $((hi - lo)) -gt 1 ]; do
    mid=$(((lo + hi) / 2))
    if ping_df "$mid"; then lo=$mid; else hi=$mid; fi
  done
  MTU=$((lo + 28))
}

# Does this machine have a global IPv6 address at all?
has_global_v6() {
  if have ip; then
    ip -6 addr show scope global 2>/dev/null | grep -q inet6
  elif have ifconfig; then
    ifconfig 2>/dev/null | grep inet6 | grep -v -e ' fe80' -e ' ::1 ' -e '%' | grep -q inet6
  else
    return 1
  fi
}

# Download one test file. Prints "http_code bytes seconds bytes_per_second".
speed_one() {
  curl -q -s -o /dev/null --connect-timeout 5 --max-time "$2" -A "$UA" \
    -w '%{http_code} %{size_download} %{time_total} %{speed_download}' \
    "${TEST_ORIGIN}/lg/$1" 2>/dev/null
}

# Keeps one download's figures when it got a 200 and some bytes; a download
# stopped by --max-time still counts (curl's average speed is still right).
speed_keep() {
  local file=$1 code=$2 bytes=$3 secs=$4 bps=$5
  case "$bytes" in '' | *[!0-9]*) return 1 ;; esac
  if [ "$code" != 200 ] || [ "$bytes" -le 0 ]; then return 1; fi
  SPEED_FILE=$file SPEED_BYTES=$bytes
  SPEED_SECS=$(awk -v s="$secs" 'BEGIN { printf "%.2f", s }')
  SPEED_MBPS=$(awk -v b="$bps" 'BEGIN { printf "%.1f", b * 8 / 1000000 }')
}

# 10 MB first; 100 MB too when that took under 2 seconds, so a fast line
# gets a meaningful figure and a slow one is not kept waiting. Sets SPEED_*.
speed_check() {
  local r code bytes secs bps
  SPEED_FILE="" SPEED_BYTES="" SPEED_SECS="" SPEED_MBPS="" SPEED_NOTE=""
  r=$(speed_one 10mb.bin 30)
  read -r code bytes secs bps <<<"${r:-000 0 0 0}"
  if speed_keep 10mb.bin "$code" "$bytes" "$secs" "$bps" &&
    awk -v s="$secs" 'BEGIN { exit !(s + 0 < 2) }'; then
    r=$(speed_one 100mb.bin 60)
    read -r code bytes secs bps <<<"${r:-000 0 0 0}"
    speed_keep 100mb.bin "$code" "$bytes" "$secs" "$bps"
  fi
  if [ -z "$SPEED_MBPS" ]; then
    case "$code" in
      429) SPEED_NOTE="the test server is busy, or it was asked several times this minute; try again in a minute" ;;
      000) SPEED_NOTE="could not reach the test server in Amsterdam" ;;
      *) SPEED_NOTE="the test files are not available right now (HTTP $code)" ;;
    esac
  fi
}

# ---------------------------------------------------------------------------
# Output helpers
# ---------------------------------------------------------------------------

# A JSON string, or null when empty. Values are checked before they get
# here; this only keeps quotes and backslashes from breaking the output.
json_str() {
  local s=${1:-}
  if [ -z "$s" ] || [ "$s" = - ]; then printf 'null'; return; fi
  s=${s//\\/\\\\}
  s=${s//\"/\\\"}
  printf '"%s"' "$s"
}

json_num() {
  case "${1:-}" in '' | -) printf 'null' ;; *) printf '%s' "$1" ;; esac
}

# true when the value is 1 or a non-empty string other than 0.
json_bool() {
  case "${1:-}" in '' | 0) printf 'false' ;; *) printf 'true' ;; esac
}

# Right-aligned; green under 50 ms, yellow under 150, red above.
paint_ms() {
  local whole=${1%%.*} text
  text=$(printf '%6s ms' "$1")
  if [ "$whole" -lt 50 ]; then printf '%s' "${G}${text}${N}"
  elif [ "$whole" -lt 150 ]; then printf '%s' "${Y}${text}${N}"
  else printf '%s' "${R}${text}${N}"; fi
}

row() { printf '    %-12s %s\n' "$1" "$2"; }

main() {
  local JSON=0 SPEED=0 COLOR=1 n i name where url
  while [ $# -gt 0 ]; do
    case "$1" in
      --json) JSON=1 ;;
      --speed) SPEED=1 ;;
      --no-color | --no-colour) COLOR=0 ;;
      -h | --help) usage; return 0 ;;
      -V | --version) printf 'velonet %s\n' "$VERSION"; return 0 ;;
      *) printf 'velonet: unknown option "%s". Run with --help to see the options.\n' "$1" >&2; return 2 ;;
    esac
    shift
  done

  if ! have curl; then
    printf '%s\n' "velonet needs curl. Install it with your package manager (for example apt install curl, dnf install curl or apk add curl) and run it again." >&2
    return 1
  fi

  B="" D="" G="" Y="" R="" N=""
  if [ "$JSON" = 0 ] && [ "$COLOR" = 1 ] && [ -z "${NO_COLOR:-}" ] && [ -t 1 ]; then
    B=$'\033[1m' D=$'\033[2m' G=$'\033[32m' Y=$'\033[33m' R=$'\033[31m' N=$'\033[0m'
  fi

  OS=$(uname -s 2>/dev/null || echo unknown)
  TMP=$(mktemp -d 2>/dev/null || mktemp -d -t velonet) || {
    printf '%s\n' "velonet: could not create a temporary folder." >&2
    return 1
  }
  trap 'rm -rf "$TMP"' EXIT
  trap 'exit 130' INT TERM

  local status_line=0
  if [ "$JSON" = 0 ] && [ -t 2 ]; then
    status_line=1
    printf '%s' "Checking your connection, this takes about 5 seconds..." >&2
  fi

  # 1. Everything that only waits on the network runs at the same time.
  fetch_line "${SITE}/ip" "$TMP/ip4" -4 &
  fetch_line "${SITE}/ip" "$TMP/ip6" -6 &
  fetch_line "${SITE}/ip/country" "$TMP/country" &

  n=0
  while IFS='|' read -r name where url; do
    T_NAME[n]=$name T_WHERE[n]=$where
    latency_job "$url" "$TMP/lat.$n" &
    n=$((n + 1))
  done <<EOF
$TARGETS
EOF

  if have dig || have drill; then
    DNS_TOOL=drill
    if have dig; then DNS_TOOL=dig; fi
    R_NAME=("Your resolver" "Cloudflare" "Google" "Quad9")
    R_ADDR=("" "1.1.1.1" "8.8.8.8" "9.9.9.9")
    for i in 0 1 2 3; do dns_job "${R_ADDR[i]}" "$TMP/dns.$i" & done
  else
    DNS_TOOL=curl
    R_NAME=("Your resolver")
    R_ADDR=("")
    dns_curl_job "$TMP/dns.0" &
  fi
  wait

  # 2. Then the checks that should not share the line with anything else.
  if [ "$status_line" = 1 ]; then
    printf '\r\033[K%s' "Checking the path MTU..." >&2
  fi
  mtu_check
  if [ "$SPEED" = 1 ]; then
    if [ "$status_line" = 1 ]; then
      printf '\r\033[K%s' "Downloading a test file from Amsterdam (up to a minute)..." >&2
    fi
    speed_check
  fi
  if [ "$status_line" = 1 ]; then printf '\r\033[K' >&2; fi

  # 3. Read the results back, keeping only what looks right.
  local re4='^([0-9]{1,3}\.){3}[0-9]{1,3}$' re6='^[0-9A-Fa-f]*:[0-9A-Fa-f:.]*$' rec='^[A-Z0-9]{2}$'
  IP4=$(cat "$TMP/ip4" 2>/dev/null) || IP4=""
  IP6=$(cat "$TMP/ip6" 2>/dev/null) || IP6=""
  COUNTRY=$(cat "$TMP/country" 2>/dev/null) || COUNTRY=""
  [[ $IP4 =~ $re4 ]] || IP4=""
  [[ $IP6 =~ $re6 ]] || IP6=""
  [[ $COUNTRY =~ $rec ]] || COUNTRY=""
  [ "$COUNTRY" != XX ] || COUNTRY=""

  local a b c
  for ((i = 0; i < n; i++)); do
    a=- b=- c=0
    if [ -s "$TMP/lat.$i" ]; then read -r a b c <"$TMP/lat.$i"; fi
    case "$c" in '' | *[!0-9]*) c=0 ;; esac
    T_MIN[i]=$a T_AVG[i]=$b T_OK[i]=$c
  done
  for ((i = 0; i < ${#R_NAME[@]}; i++)); do
    a=- b=-
    if [ -s "$TMP/dns.$i" ]; then read -r a b <"$TMP/dns.$i"; fi
    R_MS[i]=${a:--} R_SERVER[i]=${b:--}
  done

  local v6_global=0
  if [ -z "$IP6" ] && has_global_v6; then v6_global=1; fi

  if [ "$JSON" = 1 ]; then
    print_json
  else
    print_table
  fi
}

print_table() {
  local i label
  printf '%s\n' "${B}velonet ${VERSION}${N} ${D}network check${N}"

  printf '\n  %s\n' "${B}Public IP${N}"
  row IPv4 "${IP4:-${D}none (this network has no public IPv4 route, or the lookup failed)${N}}"
  row IPv6 "${IP6:-${D}none${N}}"
  if [ -n "$COUNTRY" ]; then row Country "$COUNTRY"; fi

  printf '\n  %s  %s\n' "${B}Latency${N}" "${D}TCP connect time, best of 3 (average)${N}"
  for ((i = 0; i < ${#T_NAME[@]}; i++)); do
    if [ "${T_OK[i]}" -gt 0 ]; then
      printf '    %-19s %-22s %s %s\n' "${T_NAME[i]}" "${T_WHERE[i]}" "$(paint_ms "${T_MIN[i]}")" "${D}(${T_AVG[i]})${N}"
    else
      printf '    %-19s %-22s %s\n' "${T_NAME[i]}" "${T_WHERE[i]}" "${D}no answer${N}"
    fi
  done

  printf '\n  %s  %s\n' "${B}DNS lookup${N}" "${D}${DNS_NAME}, best of 2${N}"
  for ((i = 0; i < ${#R_NAME[@]}; i++)); do
    label=${R_NAME[i]}
    if [ -n "${R_ADDR[i]}" ]; then
      label="$label ${R_ADDR[i]}"
    elif [ "${R_SERVER[i]}" != - ]; then
      label="$label (${R_SERVER[i]})"
    fi
    if [ "${R_MS[i]}" != - ]; then
      printf '    %-30s %6s ms\n' "$label" "${R_MS[i]}"
    else
      printf '    %-30s %s\n' "$label" "${D}no answer${N}"
    fi
  done
  if [ "$DNS_TOOL" = curl ]; then
    printf '    %s\n' "${D}Install dig (dnsutils or bind-utils) to compare public resolvers too.${N}"
  fi

  printf '\n  %s\n' "${B}Connection${N}"
  if [ -n "$MTU" ]; then
    row MTU "$MTU bytes on the path to Amsterdam"
  else
    row MTU "${D}not measured: ${MTU_NOTE}${N}"
  fi
  if [ -n "$IP6" ]; then
    row IPv6 "${G}works${N}"
  elif [ "$v6_global" = 1 ]; then
    row IPv6 "${Y}this machine has an IPv6 address, but it did not reach the internet over IPv6${N}"
  else
    row IPv6 "${D}not available here (IPv4 only, which is common and works fine)${N}"
  fi

  if [ "$SPEED" = 1 ]; then
    printf '\n  %s  %s\n' "${B}Download${N}" "${D}from Amsterdam${N}"
    if [ -n "$SPEED_MBPS" ]; then
      row Speed "${SPEED_MBPS} Mbit/s ${D}(${SPEED_FILE}, ${SPEED_SECS} s)${N}"
    else
      row Speed "${D}not measured: ${SPEED_NOTE}${N}"
    fi
  else
    printf '\n  %s\n' "${D}Add --speed to also test your download speed.${N}"
  fi

  printf '\n%s\n' "${D}velonet by VeloRDP - Linux VPS in Amsterdam - https://velordp.cloud${N}"
}

print_json() {
  local i sep
  printf '{\n'
  printf '  "tool": "velonet",\n'
  printf '  "version": %s,\n' "$(json_str "$VERSION")"
  printf '  "by": "VeloRDP",\n'
  printf '  "source": %s,\n' "$(json_str "$REPO")"
  printf '  "time": %s,\n' "$(json_str "$(date -u +%Y-%m-%dT%H:%M:%SZ)")"
  printf '  "ip": { "v4": %s, "v6": %s, "country": %s },\n' \
    "$(json_str "$IP4")" "$(json_str "$IP6")" "$(json_str "$COUNTRY")"

  printf '  "latency": [\n'
  sep=","
  for ((i = 0; i < ${#T_NAME[@]}; i++)); do
    [ $((i + 1)) -lt ${#T_NAME[@]} ] || sep=""
    printf '    { "name": %s, "where": %s, "min_ms": %s, "avg_ms": %s, "sent": 3, "received": %s }%s\n' \
      "$(json_str "${T_NAME[i]}")" "$(json_str "${T_WHERE[i]}")" \
      "$(json_num "${T_MIN[i]}")" "$(json_num "${T_AVG[i]}")" "$(json_num "${T_OK[i]}")" "$sep"
  done
  printf '  ],\n'

  printf '  "dns": [\n'
  sep=","
  for ((i = 0; i < ${#R_NAME[@]}; i++)); do
    [ $((i + 1)) -lt ${#R_NAME[@]} ] || sep=""
    local server=${R_ADDR[i]}
    [ -n "$server" ] || server=${R_SERVER[i]}
    printf '    { "resolver": %s, "server": %s, "query": %s, "ms": %s }%s\n' \
      "$(json_str "${R_NAME[i]}")" "$(json_str "$server")" "$(json_str "$DNS_NAME")" \
      "$(json_num "${R_MS[i]}")" "$sep"
  done
  printf '  ],\n'

  printf '  "mtu": { "target": %s, "bytes": %s, "note": %s },\n' \
    "$(json_str "$TEST_HOST")" "$(json_num "$MTU")" "$(json_str "$MTU_NOTE")"
  printf '  "ipv6": { "works": %s, "global_address_without_route": %s },\n' \
    "$(json_bool "$IP6")" "$(json_bool "$v6_global")"

  if [ "$SPEED" = 1 ]; then
    printf '  "speed": { "file": %s, "bytes": %s, "seconds": %s, "mbps": %s, "note": %s }\n' \
      "$(json_str "$SPEED_FILE")" "$(json_num "$SPEED_BYTES")" "$(json_num "$SPEED_SECS")" \
      "$(json_num "$SPEED_MBPS")" "$(json_str "$SPEED_NOTE")"
  else
    printf '  "speed": null\n'
  fi
  printf '}\n'
}

main "$@" </dev/null
