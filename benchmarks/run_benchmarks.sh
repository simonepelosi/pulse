#!/usr/bin/env bash
set -euo pipefail

# Raise open-file limit above macOS default (256) for high-concurrency c=256/512/1024 benchmarks
ulimit -n 8192 2>/dev/null || ulimit -n 4096 2>/dev/null || true

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BLOOD_BIN="${BLOOD_BIN:-$HOME/.blood/bin/blood}"
PULSE_SRV="/tmp/pulse_bench_srv"
ECHO_SRV="/tmp/echo5_bench_srv"
LOADGEN="/tmp/pulse_loadgen"
TEMP_ENTRY="$ROOT_DIR/benchmarks/_bench_entry_tmp.blood"
PIDS=()

cleanup() {
    for pid in "${PIDS[@]:-}"; do
        kill "$pid" 2>/dev/null || true
    done
    wait 2>/dev/null || true
    rm -f "$TEMP_ENTRY"
}
trap cleanup EXIT

stop_servers() {
    for pid in "${PIDS[@]:-}"; do
        kill "$pid" 2>/dev/null || true
    done
    wait 2>/dev/null || true
    PIDS=()
    sleep 0.15
}

wait_ready() {
    local port="$1"
    for _ in $(seq 1 50); do
        if curl -sf "http://127.0.0.1:${port}/api/v1/users/42" >/dev/null 2>&1; then
            return 0
        fi
        sleep 0.05
    done
    echo "ERROR: server on port ${port} did not become ready" >&2
    return 1
}

sum_rss_kb() {
    local total=0
    for pid in "${PIDS[@]:-}"; do
        local kb
        kb=$(ps -o rss= -p "$pid" 2>/dev/null | tr -d ' ' || echo 0)
        if [[ -n "$kb" ]]; then
            total=$((total + kb))
        fi
    done
    echo "$total"
}

echo "==> [1/2] Building native release binaries..."
cat > "$TEMP_ENTRY" <<'EOF'
namespace pulse.bench

pub fn main()
    needs { std.sys.Env, std.sys.Net, std.sys.Poll, std.sys.Clock, std.sys.Signals }
    fails { pulse.AddrError, std.sys.IoError, http.RouteConflict }
{
    provide { std.tasks.PoolTasks } {
        run_bench_server()?
    }
}
EOF

(cd "$ROOT_DIR" && "$BLOOD_BIN" build pulse.bench.main -o "$PULSE_SRV" --release --opt 3 --lto thin)
rm -f "$TEMP_ENTRY"

(cd "$ROOT_DIR/benchmarks/echo_compare" && \
    GOTOOLCHAIN=auto go build -o "$ECHO_SRV" ./cmd/server && \
    GOTOOLCHAIN=auto go build -o "$LOADGEN" ./cmd/loadgen)

echo "Binary sizes:"
ls -lh "$PULSE_SRV" "$ECHO_SRV"
echo "Versions:"
"$BLOOD_BIN" --version
(cd "$ROOT_DIR/benchmarks/echo_compare" && GOTOOLCHAIN=auto go version && grep 'echo/v5' go.mod)

run_case() {
    local label="$1"
    local port="$2"
    local method="$3"
    local path="$4"
    local body="$5"
    local conc="$6"
    local dur="${7:-3s}"

    local out
    if [[ -n "$body" ]]; then
        out=$("$LOADGEN" -addr "127.0.0.1:${port}" -method "$method" -path "$path" -body "$body" -c "$conc" -d "$dur" -w 500ms)
    else
        out=$("$LOADGEN" -addr "127.0.0.1:${port}" -method "$method" -path "$path" -c "$conc" -d "$dur" -w 500ms)
    fi
    local rss_kb
    rss_kb=$(sum_rss_kb)
    local rss_mb
    rss_mb=$(awk "BEGIN {printf \"%.2f\", $rss_kb / 1024.0}")
    printf "%-44s | c=%-3s | %s | rss=%sMiB\n" "$label" "$conc" "$out" "$rss_mb"
}

start_pulse_single() {
    local port="$1" mw="$2"
    PULSE_PORT="$port" PULSE_MODE="single" PULSE_MW="$mw" "$PULSE_SRV" &
    PIDS+=($!)
    wait_ready "$port"
}

start_pulse_sharded() {
    local port="$1" shards="$2" mw="$3"
    PULSE_PORT="$port" PULSE_MODE="sharded" PULSE_SHARDS="$shards" PULSE_MW="$mw" "$PULSE_SRV" &
    PIDS+=($!)
    wait_ready "$port"
}

start_pulse_multiproc() {
    local port="$1" procs="$2" mw="$3"
    for _ in $(seq 1 "$procs"); do
        PULSE_PORT="$port" PULSE_MODE="reuseport" PULSE_MW="$mw" "$PULSE_SRV" &
        PIDS+=($!)
    done
    wait_ready "$port"
}

start_echo_single() {
    local port="$1" procs="$2" mw="$3"
    local mw_flag="false"
    [[ "$mw" == "1" ]] && mw_flag="true"
    GOMAXPROCS="$procs" "$ECHO_SRV" -port "$port" -mw="$mw_flag" -reuseport=false &
    PIDS+=($!)
    wait_ready "$port"
}

start_echo_multiproc() {
    local port="$1" nprocs="$2" gomax="$3" mw="$4"
    local mw_flag="false"
    [[ "$mw" == "1" ]] && mw_flag="true"
    for _ in $(seq 1 "$nprocs"); do
        GOMAXPROCS="$gomax" "$ECHO_SRV" -port "$port" -mw="$mw_flag" -reuseport=true &
        PIDS+=($!)
    done
    wait_ready "$port"
}

echo ""
echo "==> [2/2] Running HTTP/1.1 Keep-Alive Load Benchmarks (Apple M4 Pro)..."

echo ""
echo "--- SUITE A: Single-Core (1 Reactor pulse vs GOMAXPROCS=1 Echo v5.5.0) ---"
start_pulse_single 18101 0
run_case "pulse  [1-core, bare, GET /users/:id]" 18101 GET "/api/v1/users/42" "" 64 3s
run_case "pulse  [1-core, bare, GET /users/:id]" 18101 GET "/api/v1/users/42" "" 256 3s
run_case "pulse  [1-core, bare, POST /echo]"     18101 POST "/api/v1/echo" '{"message":"hello","count":123}' 64 3s
run_case "pulse  [1-core, bare, GET /openapi]"   18101 GET "/openapi.json" "" 64 3s
stop_servers

start_echo_single 18102 1 0
run_case "echo5  [1-core, bare, GET /users/:id]" 18102 GET "/api/v1/users/42" "" 64 3s
run_case "echo5  [1-core, bare, GET /users/:id]" 18102 GET "/api/v1/users/42" "" 256 3s
run_case "echo5  [1-core, bare, POST /echo]"     18102 POST "/api/v1/echo" '{"message":"hello","count":123}' 64 3s
run_case "echo5  [1-core, bare, GET /openapi]"   18102 GET "/openapi.json" "" 64 3s
stop_servers

start_pulse_single 18103 1
run_case "pulse  [1-core, MW,   GET /users/:id]" 18103 GET "/api/v1/users/42" "" 64 3s
run_case "pulse  [1-core, MW,   GET /users/:id]" 18103 GET "/api/v1/users/42" "" 256 3s
stop_servers

start_echo_single 18104 1 1
run_case "echo5  [1-core, MW,   GET /users/:id]" 18104 GET "/api/v1/users/42" "" 64 3s
run_case "echo5  [1-core, MW,   GET /users/:id]" 18104 GET "/api/v1/users/42" "" 256 3s
stop_servers

echo ""
echo "--- SUITE B: Multi-Core Single-Process High Concurrency (8 Shards pulse vs GOMAXPROCS=8 Echo v5.5.0) ---"
start_pulse_sharded 18201 8 0
run_case "pulse  [8-shard, bare, GET /users/:id]" 18201 GET "/api/v1/users/42" "" 256 3s
run_case "pulse  [8-shard, bare, GET /users/:id]" 18201 GET "/api/v1/users/42" "" 512 3s
run_case "pulse  [8-shard, bare, GET /users/:id]" 18201 GET "/api/v1/users/42" "" 1024 3s
run_case "pulse  [8-shard, bare, POST /echo]"     18201 POST "/api/v1/echo" '{"message":"hello","count":123}' 256 3s
stop_servers

start_echo_single 18202 8 0
run_case "echo5  [8-core,  bare, GET /users/:id]" 18202 GET "/api/v1/users/42" "" 256 3s
run_case "echo5  [8-core,  bare, GET /users/:id]" 18202 GET "/api/v1/users/42" "" 512 3s
run_case "echo5  [8-core,  bare, GET /users/:id]" 18202 GET "/api/v1/users/42" "" 1024 3s
run_case "echo5  [8-core,  bare, POST /echo]"     18202 POST "/api/v1/echo" '{"message":"hello","count":123}' 256 3s
stop_servers

start_pulse_sharded 18203 8 1
run_case "pulse  [8-shard, MW,   GET /users/:id]" 18203 GET "/api/v1/users/42" "" 256 3s
run_case "pulse  [8-shard, MW,   GET /users/:id]" 18203 GET "/api/v1/users/42" "" 512 3s
run_case "pulse  [8-shard, MW,   GET /users/:id]" 18203 GET "/api/v1/users/42" "" 1024 3s
stop_servers

start_echo_single 18204 8 1
run_case "echo5  [8-core,  MW,   GET /users/:id]" 18204 GET "/api/v1/users/42" "" 256 3s
run_case "echo5  [8-core,  MW,   GET /users/:id]" 18204 GET "/api/v1/users/42" "" 512 3s
run_case "echo5  [8-core,  MW,   GET /users/:id]" 18204 GET "/api/v1/users/42" "" 1024 3s
stop_servers

echo ""
echo "--- SUITE C: Multi-Process SO_REUSEPORT High Concurrency (8 Processes each) ---"
start_pulse_multiproc 18301 8 0
run_case "pulse  [8-proc, bare, GET /users/:id]" 18301 GET "/api/v1/users/42" "" 256 3s
run_case "pulse  [8-proc, bare, GET /users/:id]" 18301 GET "/api/v1/users/42" "" 512 3s
run_case "pulse  [8-proc, bare, GET /users/:id]" 18301 GET "/api/v1/users/42" "" 1024 3s
run_case "pulse  [8-proc, bare, POST /echo]"     18301 POST "/api/v1/echo" '{"message":"hello","count":123}' 256 3s
stop_servers

start_echo_multiproc 18302 8 1 0
run_case "echo5  [8-proc, bare, GET /users/:id]" 18302 GET "/api/v1/users/42" "" 256 3s
run_case "echo5  [8-proc, bare, GET /users/:id]" 18302 GET "/api/v1/users/42" "" 512 3s
run_case "echo5  [8-proc, bare, GET /users/:id]" 18302 GET "/api/v1/users/42" "" 1024 3s
run_case "echo5  [8-proc, bare, POST /echo]"     18302 POST "/api/v1/echo" '{"message":"hello","count":123}' 256 3s
stop_servers

start_pulse_multiproc 18303 8 1
run_case "pulse  [8-proc, MW,   GET /users/:id]" 18303 GET "/api/v1/users/42" "" 256 3s
run_case "pulse  [8-proc, MW,   GET /users/:id]" 18303 GET "/api/v1/users/42" "" 512 3s
run_case "pulse  [8-proc, MW,   GET /users/:id]" 18303 GET "/api/v1/users/42" "" 1024 3s
stop_servers

start_echo_multiproc 18304 8 1 1
run_case "echo5  [8-proc, MW,   GET /users/:id]" 18304 GET "/api/v1/users/42" "" 256 3s
run_case "echo5  [8-proc, MW,   GET /users/:id]" 18304 GET "/api/v1/users/42" "" 512 3s
run_case "echo5  [8-proc, MW,   GET /users/:id]" 18304 GET "/api/v1/users/42" "" 1024 3s
stop_servers

echo ""
echo "==> Done."
