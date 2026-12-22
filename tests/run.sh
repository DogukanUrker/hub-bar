#!/bin/bash
# Tests the part of the app that needs no Mac, against the demo and against the real server file (Linux only).
set -euo pipefail
cd "$(dirname "$0")/.."
T="$(mktemp -d)"
trap 'rm -rf "$T"; kill $(jobs -p) 2>/dev/null || true' EXIT
swiftc -swift-version 5 app/Sources/Status.swift tests/main.swift -o "$T/test"
python3 tests/demo.py --print > "$T/demo.json"
"$T/test" "$T/demo.json"
if [ "$(uname)" = Linux ]; then
  python3 server/hub-bar.py --host 127.0.0.1 --port 11310 > /dev/null &
  sleep 5
  python3 -c "import urllib.request as u; print(u.urlopen('http://127.0.0.1:11310/status.json').read().decode())" > "$T/server.json"
  "$T/test" "$T/server.json"
fi
