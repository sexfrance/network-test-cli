#!/usr/bin/env bash
# Smoke test for velonet.sh. CI runs it on Linux and on macOS with the bash
# 3.2 that macOS ships (.github/workflows/ci.yml). Needs python3 for the JSON
# check.
#
# It checks that the script runs and that its output has the right shape,
# not what the network measures: CI runners usually block ICMP and may have
# no IPv6, and the script has to cope with that, not fail.
#
#   bash tests/smoke.sh                  # with the bash in PATH
#   BASH_BIN=/bin/bash bash tests/smoke.sh

set -eu
cd "$(dirname "$0")/.."

BASH_BIN=${BASH_BIN:-bash}
SCRIPT=./velonet.sh

fail() {
  printf 'FAIL: %s\n' "$*" >&2
  exit 1
}
pass() { printf 'ok    %s\n' "$*"; }

# The single quotes are on purpose: the bash under test expands its own version.
# shellcheck disable=SC2016
printf 'Testing %s with %s\n' "$SCRIPT" "$("$BASH_BIN" -c 'echo "bash $BASH_VERSION"')"

"$BASH_BIN" -n "$SCRIPT" || fail "bash -n found a syntax error"
pass "bash -n"

out=$("$BASH_BIN" "$SCRIPT" --help) || fail "--help exited non-zero"
case "$out" in *"Usage:"*) ;; *) fail "--help printed no usage" ;; esac
pass "--help"

out=$("$BASH_BIN" "$SCRIPT" --version) || fail "--version exited non-zero"
printf '%s\n' "$out" | grep -Eq '^velonet [0-9]+\.[0-9]+\.[0-9]+$' || fail "--version printed '$out'"
pass "--version ($out)"

rc=0
"$BASH_BIN" "$SCRIPT" --no-such-option >/dev/null 2>&1 || rc=$?
[ "$rc" = 2 ] || fail "an unknown option exited $rc, expected 2"
pass "an unknown option exits 2"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

"$BASH_BIN" "$SCRIPT" --json >"$tmp/out.json" || fail "--json exited non-zero"
python3 - "$tmp/out.json" <<'PY' || fail "--json output is not what it should be"
import json
import sys

with open(sys.argv[1]) as f:
    d = json.load(f)
assert d["tool"] == "velonet", d["tool"]
for key in ("version", "by", "time", "ip", "latency", "dns", "mtu", "ipv6", "speed"):
    assert key in d, "missing key: " + key
assert set(d["ip"]) == {"v4", "v6", "country"}, d["ip"]
assert len(d["latency"]) == 10, len(d["latency"])
answered = [t for t in d["latency"] if t["received"] > 0]
assert answered, "no latency target answered"
for t in answered:
    assert isinstance(t["min_ms"], (int, float)) and t["min_ms"] >= 0, t
    assert t["avg_ms"] >= t["min_ms"], t
assert d["dns"], "no DNS rows"
assert d["speed"] is None, "speed ran without --speed"
print("      %d of %d latency targets answered, IPv4 %s, MTU %s"
      % (len(answered), len(d["latency"]), d["ip"]["v4"] and "found" or "not found", d["mtu"]["bytes"]))
PY
pass "--json is valid and complete"

out=$("$BASH_BIN" "$SCRIPT" --no-color) || fail "the table run exited non-zero"
printf '%s\n' "$out" | grep -q 'velonet by VeloRDP' || fail "the table has no closing line"
printf '%s\n' "$out" | grep -q 'Latency' || fail "the table has no latency section"
if printf '%s\n' "$out" | grep -q "$(printf '\033')"; then fail "--no-color still printed colour codes"; fi
pass "table output"

printf 'All smoke tests passed.\n'
