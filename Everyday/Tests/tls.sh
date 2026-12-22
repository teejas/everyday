#!/bin/bash
set -euo pipefail
curl_bin=${CURL_BIN:-curl}
ssl=${OPENSSL_BIN:-openssl}
tmp=$(mktemp -d)
pid=""
cleanup() {
    if [[ -n "$pid" ]]; then kill "$pid" 2>/dev/null || true; fi
    rm -rf "$tmp"
}
trap cleanup EXIT
"$ssl" req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 1 \
    -subj "/CN=localhost" -addext "subjectAltName=IP:127.0.0.1" -keyout "$tmp/key" -out "$tmp/cert" 2>"$tmp/log"
for group in X25519MLKEM768 X25519; do
    port=$(python3 -c 'import socket;s=socket.socket();s.bind(("127.0.0.1",0));print(s.getsockname()[1])')
    "$ssl" s_server -accept "127.0.0.1:$port" -tls1_3 -groups "$group" -cert "$tmp/cert" -key "$tmp/key" -www >"$tmp/server" 2>&1 &
    pid=$!
    sleep 0.5
    kill -0 "$pid"
    rc=0
    "$curl_bin" -q --silent --noproxy '*' --tlsv1.3 --tls-max 1.3 --curves X25519MLKEM768 --max-time 4 \
        --cacert "$tmp/cert" "https://127.0.0.1:$port/" > "$tmp/output" || rc=$?
    kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
    pid=""
    if [[ "$group" == X25519 ]]; then
        [[ "$rc" == 35 ]] && grep -qi 'no suitable key share' "$tmp/server" || { cat "$tmp/server"; exit 1; }
    else
        [[ "$rc" == 0 ]] || { cat "$tmp/server"; exit 1; }
    fi
    echo "$group test passed (curl exit $rc)"
done
