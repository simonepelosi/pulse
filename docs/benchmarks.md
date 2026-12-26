# `pulse` Benchmarks & Performance Report (`v0.1.0-alpha.1`)

This report documents the full benchmark methodology, hardware environment, verified results against **raw `pkg/http`** and **Go `1.27.5` + Echo `v5.5.0`**, and instructions to reproduce every number.

---

## 1. Test Environment & Methodology

| Dimension | Details |
| :--- | :--- |
| **Hardware** | Apple M4 Pro — 14 logical cores (10 Performance + 4 Efficiency), ARM64 |
| **OS** | macOS (Darwin ARM64), `ulimit -n 8192` |
| **Blood Toolchain** | `blood 0.0.23 (#d1b78d0b, store vintage #ce5d0f30)` (`-O3` for `blood bench`, `--release --opt 3 --lto thin` for server binary) |
| **Go / Echo Toolchain** | `go1.27.5 darwin/arm64` + `github.com/labstack/echo/v5 v5.5.0` (concrete `*echo.Context` release line) |
| **Release Binary Size** | `pulse_bench_srv`: **1.1 MiB** vs `echo5_bench_srv`: **9.9 MiB** (**9.0× smaller**) |
| **Route Topology** | Identical **40-route GitHub-like REST API** (static, 1-param, 2-param, 3-param, backtracking conflicts, wildcard `/static/*`, plus `/api/v1/echo` and `/openapi.json`) |
| **Middleware Stack (MW)** | Identical 3-middleware API stack: `RequestID` + `Secure` + `CORS` (`Origin: https://bench.example.com`) |
| **Load Generator** | Zero-per-request-alloc HTTP/1.1 persistent keep-alive client ([`benchmarks/echo_compare/cmd/loadgen/main.go`](../benchmarks/echo_compare/cmd/loadgen/main.go)), 500ms warmup + 3s sustained measurement per case |

> **Fairness note:** In multi-core (Suite B) and multi-process (Suite C) loopback runs, the 8-core server and the high-concurrency load generator share the same 14-core host and loopback TCP stack. Both frameworks are tested sequentially in isolation against the exact same load generator binary, port scheme, payloads, and concurrency levels (`c=64`, `c=256`, `c=512`, `c=1024`).

---

## 2. Router Microbenchmarks (40 Routes, Single-Core)

Sources: [`benchmarks/router_bench.blood`](../benchmarks/router_bench.blood) vs [`benchmarks/echo_compare/router_bench_test.go`](../benchmarks/echo_compare/router_bench_test.go) (median of 3 runs for Go, statistical median from `blood bench -O3` for `pulse`):

| Route Case | Path | `pulse` (`blood bench -O3`) | Echo `v5.5.0` (Go `1.27.5`) | Speedup (`pulse`) |
| :--- | :--- | ---: | ---: | ---: |
| **Wildcard** | `GET /static/assets/v2/js/swagger-ui-bundle.js` | **7.12 ns** (0 alloc) | 14.34 ns (0 alloc) | **2.01×** |
| **Param1** | `GET /api/v1/users/42` | **13.71 ns** (0 alloc) | 24.24 ns (0 alloc) | **1.77×** |
| **Static** | `GET /api/v1/users/admin/dashboard` | **15.69 ns** (0 alloc) | 26.83 ns (0 alloc) | **1.71×** |
| **Backtrack** | `GET /api/v1/users/admin/posts/99` | **21.85 ns** (0 alloc) | 43.61 ns (0 alloc) | **2.00×** |
| **Param3** | `GET /api/v1/repos/anomalyco/blood/issues/1337/comments` | **27.09 ns** (0 alloc) | 49.76 ns (0 alloc) | **1.84×** |
| **405 + Allow** | `DELETE /api/v1/users/admin/dashboard` | **29.41 ns** (0 alloc) | 64.01 ns (16 B / 1 alloc) | **2.18×** |
| **404 Not Found** | `GET /api/v1/repos/anomalyco/blood/nonexistent/path` | **31.41 ns** (0 alloc) | 41.54 ns (0 alloc) | **1.32×** |

---

## 3. Pipeline & JSON Roundtrip Microbenchmarks (vs Raw `pkg/http` & Echo `v5.5.0`)

Sources: [`benchmarks/pipeline_bench.blood`](../benchmarks/pipeline_bench.blood) vs [`benchmarks/echo_compare/router_bench_test.go`](../benchmarks/echo_compare/router_bench_test.go). Note that `pulse` benchmarks include **full HTTP/1.1 wire parsing** (`http.next_request`) on every iteration, whereas Echo `httptest` receives pre-constructed `*http.Request` structs.

| Workload (40-route app) | `pulse` (`blood bench -O3`) | Echo `v5.5.0` (Go `1.27.5`) | Delta / Notes |
| :--- | ---: | ---: | :--- |
| **Raw `pkg/http` baseline** | **105.6 ns** (1.9 MiB RSS) | — | Direct wire parse + JSON baseline |
| **`pulse` bare JSON** (`GET /api/v1/users/42`) | **210.9 ns** (2.2 MiB RSS) | 287.5 ns (120 B / 4 allocs) | **1.36× faster** (+105 ns over raw `pkg/http`) |
| **`POST` JSON bind + `Validate` + JSON** | **201.3 ns** (2.2 MiB RSS) | 1,221 ns (5,668 B / 17 allocs) | **6.06× faster** (compile-time SIMD `std.Json` vs reflection) |
| **Pre-cached OpenAPI** (`GET /openapi.json`) | **255.8 ns** (2.2 MiB RSS) | 147.1 ns (32 B / 2 allocs) | O(1) cached spec blob |
| **MW Stack** (`RequestID + Secure + CORS`) | **996.1 ns** (2.3 MiB RSS) | 700.6 ns (264 B / 12 allocs) | Includes wire parse + full header formatting |
| **MW Stack + Lock-Free RateLimiter** | **1,206 ns** (2.3 MiB RSS) | 988.8 ns (361 B / 18 allocs) | SipHash-1-3 atomic CAS bucket |

---

## 4. Real HTTP/1.1 Keep-Alive Load Benchmarks

Executed via [`benchmarks/run_benchmarks.sh`](../benchmarks/run_benchmarks.sh).

### Suite A — Single-Core (`1` Reactor `pulse` vs `GOMAXPROCS=1` Echo `v5.5.0`)

| Scenario | Concurrency | `pulse` req/s | `pulse` p50 / p99 | `pulse` RSS | Echo `v5.5.0` req/s | Echo p50 / p99 | Echo RSS | `pulse` Advantage |
| :--- | :---: | ---: | :---: | ---: | ---: | :---: | ---: | :--- |
| `GET /users/:id` (bare) | `c=64` | **148,293** | 0.40 / **0.87 ms** | **2.73 MiB** | 98,815 | 0.64 / 1.28 ms | 16.38 MiB | **+50% rps · 6.0× less RAM** |
| `GET /users/:id` (bare) | `c=256` | **149,716** | 1.69 / **2.32 ms** | **2.89 MiB** | 93,614 | 2.66 / 4.29 ms | 20.16 MiB | **+60% rps · 7.0× less RAM** |
| `POST /echo` (bind+val) | `c=64` | **147,515** | 0.40 / **0.88 ms** | **2.89 MiB** | 90,177 | 0.71 / 1.37 ms | 20.22 MiB | **+64% rps · 7.0× less RAM** |
| `GET /openapi.json` | `c=64` | **141,232** | 0.41 / **0.93 ms** | **2.95 MiB** | 98,163 | 0.64 / 1.26 ms | 15.47 MiB | **+44% rps · 5.2× less RAM** |
| `GET /users/:id` (MW) | `c=64` | **124,561** | 0.48 / **1.04 ms** | **2.89 MiB** | 87,624 | 0.73 / 1.34 ms | 16.72 MiB | **+42% rps · 5.8× less RAM** |
| `GET /users/:id` (MW) | `c=256` | **127,779** | 1.98 / **2.67 ms** | **3.11 MiB** | 93,282 | 2.73 / 4.06 ms | 20.56 MiB | **+37% rps · 6.6× less RAM** |

*0 errors across every Suite A run for both frameworks.*

### Suite B — Multi-Core Single-Process High Concurrency (`8` Shards `pulse` vs `GOMAXPROCS=8` Echo `v5.5.0`)

| Scenario | Concurrency | `pulse` req/s | `pulse` p50 / p99 | `pulse` RSS | Echo `v5.5.0` req/s | Echo p50 / p99 | Echo RSS | `pulse` Advantage |
| :--- | :---: | ---: | :---: | ---: | ---: | :---: | ---: | :--- |
| `GET /users/:id` (bare) | `c=256` | **180,219** | 1.41 / **1.63 ms** | **4.56 MiB** | 152,203 | 1.51 / 5.84 ms | 26.81 MiB | **+18% rps · 3.6× lower p99** |
| `GET /users/:id` (bare) | `c=512` | **179,667** | 2.82 / **3.23 ms** | **2.92 MiB** | 154,278 | 3.07 / 10.20 ms | 37.61 MiB | **+16% rps · 12.9× less RAM** |
| `GET /users/:id` (bare) | `c=1024` | **177,099** (`0 err`) | 5.74 / **6.64 ms** | **3.20 MiB** | 154,797 (`152 err`) | 5.53 / 11.17 ms | 44.39 MiB | **+14% rps · 13.9× less RAM** |
| `POST /echo` (bind+val) | `c=256` | **203,723** | 1.22 / **1.83 ms** | **2.91 MiB** | 152,359 | 1.60 / 4.57 ms | 42.45 MiB | **+34% rps · 14.6× less RAM** |
| `GET /users/:id` (MW) | `c=256` | **166,660** | 1.50 / **1.95 ms** | **3.22 MiB** | 151,227 | 1.62 / 4.06 ms | 26.16 MiB | **+10% rps · 8.1× less RAM** |
| `GET /users/:id` (MW) | `c=512` | **157,009** | 3.12 / 7.39 ms | **3.88 MiB** | 150,177 | 3.32 / **6.81 ms** | 34.61 MiB | **+5% rps · 8.9× less RAM** |
| `GET /users/:id` (MW) | `c=1024` | **162,569** | 6.17 / **7.84 ms** | **4.28 MiB** | 119,373 | 6.83 / 46.59 ms | 58.88 MiB | **+36% rps · 5.9× lower p99 · 13.8× less RAM** |

### Suite C — Multi-Process `SO_REUSEPORT` High Concurrency (`8` Independent OS Processes Each)

| Scenario | Concurrency | `pulse` (8 proc) req/s | `pulse` p50 / p99 | `pulse` Total RSS | Echo `v5.5.0` (8 proc) req/s | Echo p50 / p99 | Echo Total RSS | `pulse` Advantage |
| :--- | :---: | ---: | :---: | ---: | ---: | :---: | ---: | :--- |
| `GET /users/:id` (bare) | `c=256` | **153,736** | 1.41 / 6.04 ms | **20.47 MiB** | 117,596 | 2.14 / **3.29 ms** | 89.25 MiB | **+31% rps · 4.4× less RAM** |
| `GET /users/:id` (bare) | `c=512` | **178,200** | 2.87 / **3.11 ms** | **20.66 MiB** | 118,647 | 4.26 / 6.10 ms | 96.58 MiB | **+50% rps · 4.7× less RAM** |
| `GET /users/:id` (bare) | `c=1024` | **176,487** (`2 err`) | 5.79 / **6.29 ms** | **20.88 MiB** | 107,998 (`0 err`) | 9.44 / 13.15 ms | 112.39 MiB | **+63% rps · 5.4× less RAM** |
| `POST /echo` (bind+val) | `c=256` | **172,559** | 1.47 / **1.68 ms** | **20.88 MiB** | 114,045 | 2.13 / 3.53 ms | 112.45 MiB | **+51% rps · 5.4× less RAM** |
| `GET /users/:id` (MW) | `c=256` | **164,134** | 1.55 / **1.77 ms** | **20.88 MiB** | 108,485 | 2.25 / 3.61 ms | 89.36 MiB | **+51% rps · 4.3× less RAM** |
| `GET /users/:id` (MW) | `c=512` | **165,116** (`7 err`) | 3.06 / **3.43 ms** | **21.50 MiB** | 105,417 (`0 err`) | 4.68 / 6.87 ms | 97.22 MiB | **+57% rps · 4.5× less RAM** |
| `GET /users/:id` (MW) | `c=1024` | **165,749** (`0 err`) | 6.20 / **6.81 ms** | **21.88 MiB** | 103,626 (`55 err`) | 9.13 / 12.62 ms | 110.95 MiB | **+60% rps · 5.1× less RAM** |

---

## 5. Engineering Case Study: Catching a Real Keep-Alive Bug via Benchmarking

During initial load testing, Suite A (`App.start`) and Suite C (`App.start_reuseport`) exhibited `err ≈ ok` (~28k req/s) while Suite B (`PulseHandler`) achieved >190k req/s. Inspecting `pkg/http`'s `received_dispatch_mode` revealed that `pkg/http` checks `c.rx.len() != rx_len_before` after `http.App.handle(mut req)` and closes the TCP socket whenever the receive buffer length changed. Because `App.handle_request_with_log` initially used `std.mem.replace(mut req, empty_http_request())`, pure handlers consumed the moved `rx` and left `req.rx.len() == 0`, silently forcing `Connection: close` on every request.

Preserving `req.rx` untouched inside `App.handle_request_with_log` and `App.handle_request_with_tasks` (verified by a permanent regression test in [`core_tests.blood`](../core_tests.blood)) immediately boosted single-core throughput **5.3×** (from 28k to **149.7k req/s**) with **0 errors**, and multi-process throughput **6.3×** (from 28k to **178.2k req/s**).

---

## 6. How to Reproduce

```bash
# 1. Blood router + pipeline microbenchmarks (-O3)
blood bench pulse.bench.bench_router_static pulse.bench.bench_router_param1 \
  pulse.bench.bench_router_param3 pulse.bench.bench_router_backtrack \
  pulse.bench.bench_router_wildcard pulse.bench.bench_router_404 \
  pulse.bench.bench_router_405 pulse.bench.bench_pipe_raw_pkg_http_json \
  pulse.bench.bench_pipe_pulse_bare_json pulse.bench.bench_pipe_pulse_mw_stack_json \
  pulse.bench.bench_pipe_pulse_mw_ratelimit_json pulse.bench.bench_pipe_pulse_post_bind_validate \
  pulse.bench.bench_pipe_pulse_openapi_cached

# 2. Go 1.27.5 + Echo v5.5.0 microbenchmarks
(cd benchmarks/echo_compare && GOTOOLCHAIN=auto go test -bench=. -benchmem -benchtime=1s -count=3 .)

# 3. Full HTTP/1.1 Suite A (Single-Core), Suite B (8-Shard Multi-Core), Suite C (8-Process SO_REUSEPORT)
./benchmarks/run_benchmarks.sh
```
