(() => {
  "use strict";

  const CODE_SNIPPETS = {
    quickstart: {
      filename: "examples/tasks_api.blood",
      code: `namespace myapi

/// Validated AND documented at compile time with zero runtime reflection
@derive(std.Json, pulse.Validate, pulse.ToSchema)
pub struct CreateTask {
    @pulse.Validate(non_empty, min_len: 3, max_len: 120)
    @pulse.ToSchema(min_len: 3, max_len: 120, example: "Ship pulse v0.2")
    pub title: str
    @pulse.Validate(min: 1, max: 5)
    @pulse.ToSchema(min: 1, max: 5)
    pub priority: u8 = 3u8
}

priv fn create_task(move c: pulse.Context) -> Result<pulse.Response, pulse.HttpError> {
    let input = match try c.bind_json_and_validate<CreateTask>() {
        .Ok(v) => v,
        .Err(e) => return .Err(move e),
    }
    .Ok(c.json(201u16, input))
}

pub fn build_app(pq_jwt_pk: [u8]) -> pulse.App fails { pulse.RouteError } {
    let app = pulse.new()
    let _ = app.use_request_id()
    let _ = app.use_trace()
    let _ = app.use_secure()
    let _ = app.use_cors()
    let _ = app.mount_health("/healthz", "/readyz")?

    let ids = app.group("/api/v1") { mut api =>
        api.use_jwt(pulse.JwtConfig.mldsa65(pq_jwt_pk)) // FIPS 204 default
        api.group("/tasks") { mut tasks =>
            tasks.tag("Tasks")
            let _ = tasks.post("", create_task)
            tasks.name_last("tasks.create")
        }
    }?

    app.mount_openapi(pulse.OpenApiConfig {
        title: "Tasks API",
        version: "0.2.0",
        spec_path: "/openapi.json",
        docs_path: "/docs",
        ui: pulse.DocsUi.Swagger,
    })?
    app
}`
    },
    pq: {
      filename: "src/crypto/mldsa.blood + src/core/cookies.blood",
      code: `// 1. NIST FIPS 204 ML-DSA-65 JWT (Post-Quantum default — 56.3 us full HTTP verify)
let (pk, sk) = pulse.mldsa65_keygen_random()
let token = pulse.jwt_sign_pq(sk.view_of(), "{\"sub\":\"alice\",\"role\":\"admin\"}")?
let _ = app.use_jwt(pulse.JwtConfig.mldsa65(pk.view_of()))

// 2. Hybrid X25519-MLKEM768 (FIPS 203) asymmetric PQ sealed cookies
let (kem_ek, kem_dk) = pulse.hybrid_x25519_mlkem768_keygen_random()
let resp = c.text(200u16, "sealed")
    .with_pq_sealed_cookie_random(
        "session",
        "uid=42",
        kem_ek.view_of(),
        http.CookieOptions { path: "/", http_only: true, secure: true },
    )?

// Open on subsequent requests (verified AEAD + constant-time implicit rejection)
let secret_val = c.pq_sealed_cookie("session", kem_dk.view_of())

// 3. Inspect active Post-Quantum security posture at boot
let report = pulse.pulse_pq_status()
assert report.jwt_default == "ML-DSA-65"
assert report.cookie_cipher == "AES-256-GCM"`
    },
    di: {
      filename: "examples/rest_api.blood",
      code: `// Domain errors map cleanly to HTTP responses (never leaks \`internal\` unless debug=true)
pub enum UserError {
    NotFound { id: u64 }
    Http(pulse.HttpError)
}

impl pulse.IntoHttpError for UserError {
    fn into_http_error(move err: UserError) -> pulse.HttpError {
        match move err {
            .NotFound { id } => pulse.HttpError {
                status: 404u16,
                code: "USER_NOT_FOUND",
                message: "user not found",
                internal: "missing row users.id=$id",
            },
            .Http(h) => move h,
        }
    }
}

// Effect-polymorphic handler declaring narrow \`needs { UserRepo }\`
priv fn show_user(c: pulse.Context) -> pulse.Response needs { UserRepo } fails { UserError } {
    let id = c.param_as<u64>("id") ?? 0u64
    let user = UserRepo.find(id)?
    c.json(200u16, user)
}

pub layer ApiDispatch: pulse.Dispatch needs { UserRepo } {
    fn handle(handler_id: u32, mut c: pulse.Context) -> pulse.Response fails { pulse.HttpError } {
        if handler_id == H_SHOW_USER {
            pulse.map_err(try show_user(c))?
        } else {
            fail pulse.HttpError.not_found("unknown handler")
        }
    }
}`
    },
    testing: {
      filename: "tests/dx_openapi_html_tests.blood",
      code: `// First-class in-memory testing over http.Call.Loopback (zero sockets!)
test "stateful login + CSRF + PQ JWT flow via TestSession" {
    let (pk, sk) = pulse.mldsa65_keygen_deterministic([0x42u8; 32])
    let token = pulse.jwt_sign_pq(sk.view_of(), "{\"sub\":\"alice\"}")?

    // Automatic cookie-jar session persists Set-Cookie headers across requests
    let session = pulse.test_session(build_app(pk.view_of())?)

    let bad = session.send(
        pulse.TestRequest.post("/api/v1/tasks")
            .bearer(token)
            .json(CreateTask { title: "x", priority: 9u8 }),
    )?
    assert bad.status() == 422u16

    let created = session.send(
        pulse.TestRequest.post("/api/v1/tasks")
            .bearer(token)
            .json(CreateTask { title: "Ship pulse v0.2", priority: 5u8 }),
    )?
    assert created.status() == 201u16
    assert created.json<CreateTask>()?.title == "Ship pulse v0.2"
}`
    },
    echo: {
      filename: "Go Echo v5  ->  Blood pulse v0.2",
      code: `// Go Echo v5:
//   e := echo.New()
//   e.Use(middleware.RequestID(), middleware.Secure(), middleware.CORS())
//   v1 := e.Group("/api/v1", echojwt.WithConfig(jwtCfg))
//   v1.POST("/tasks", createTask)
//   e.Start(":8080")

// Blood pulse v0.2 (value-returning, Post-Quantum default, 8.06x faster JSON bind):
let app = pulse.new()
let _ = app.use_request_id()
let _ = app.use_secure()
let _ = app.use_cors()

let _ = app.group("/api/v1") { mut v1 =>
    v1.use_jwt(pulse.JwtConfig.mldsa65(pq_pk))
    let _ = v1.post("/tasks", create_task)
}?

// Single-reactor IPv4/IPv6, TLS 1.3, Unix sockets, or lock-free multi-core shards:
app.start(":8080")?`
    }
  };

  const BENCH_SUITES = {
    router: {
      title: "40-Route Radix Router Lookup (Single-Core, lower is better)",
      legend: [
        { label: "pulse v0.2.0 (0 allocs)", cls: "swatch-pulse" },
        { label: "Go 1.27.5 + Echo v5.5.0", cls: "swatch-echo" }
      ],
      rows: [
        { name: "Wildcard", sub: "/static/...", pulse: 8.11, echo: 14.40, unit: "ns", badge: "1.78× faster" },
        { name: "Param1", sub: "/api/v1/users/42", pulse: 14.56, echo: 25.69, unit: "ns", badge: "1.76× faster" },
        { name: "Static", sub: "/api/v1/users/admin/dashboard", pulse: 16.55, echo: 30.60, unit: "ns", badge: "1.85× faster" },
        { name: "Backtrack", sub: "/api/v1/users/admin/posts/99", pulse: 25.54, echo: 47.18, unit: "ns", badge: "1.85× faster" },
        { name: "Param3", sub: "/api/v1/repos/:o/:r/issues/:n/comments", pulse: 25.64, echo: 53.88, unit: "ns", badge: "2.10× faster" },
        { name: "405 + Allow", sub: "Single-walk shadow allow-mask", pulse: 30.62, echo: 69.04, unit: "ns", badge: "2.25× faster" },
        { name: "404 Not Found", sub: "Unmatched path miss", pulse: 42.42, echo: 45.63, unit: "ns", badge: "1.08× faster" }
      ]
    },
    pipeline: {
      title: "Full Pipeline & JSON Roundtrip (40-Route App, lower is better)",
      legend: [
        { label: "pulse v0.2.0 (2.6–2.8 MiB RSS)", cls: "swatch-pulse" },
        { label: "Go 1.27.5 + Echo v5.5.0", cls: "swatch-echo" }
      ],
      rows: [
        { name: "POST JSON Bind + Validate", sub: "/api/v1/echo (Echo: 17 allocs / 5.6 KB)", pulse: 155.3, echo: 1251.0, unit: "ns", badge: "8.06× faster" },
        { name: "Bare JSON GET", sub: "GET /api/v1/users/42", pulse: 185.8, echo: 303.8, unit: "ns", badge: "1.64× faster" },
        { name: "MW Stack (ReqID + Secure + CORS)", sub: "MwSlot + prescan + LIFO fusion", pulse: 505.5, echo: 737.7, unit: "ns", badge: "1.46× faster" },
        { name: "MW Stack + RateLimiter", sub: "SipHash-1-3 atomic CAS + Reset hdr", pulse: 715.1, echo: 1031.0, unit: "ns", badge: "1.44× faster" }
      ]
    },
    pq: {
      title: "Pure-Blood Post-Quantum Crypto & JWT (0 FFI, 2.0–2.7 MiB RSS, lower is better)",
      legend: [
        { label: "Post-Quantum (FIPS 203/204 / 256-bit)", cls: "swatch-pq" },
        { label: "Classical Reference (Ed25519 / P-256)", cls: "swatch-echo" }
      ],
      pqMode: true,
      rows: [
        { name: "JWT Verify — ML-DSA-65 (PQ Default)", sub: "~18,090 ops/s per core · FIPS 204", val: 55.3, max: 135, unit: "µs", pq: true, badge: "NIST Cat. 3 PQ" },
        { name: "Full HTTP + use_jwt (ML-DSA-65)", sub: "~17,775 req/s/core · ~240k+ on 14 cores", val: 56.3, max: 135, unit: "µs", pq: true, badge: "1.91× ES256" },
        { name: "JWT Sign — ML-DSA-65 (PQ Default)", sub: "~7,670 ops/s per core · FIPS 204", val: 130.4, max: 135, unit: "µs", pq: true, badge: "Pure Blood" },
        { name: "ML-KEM-768 Encaps / Decaps", sub: "19.7 µs encaps · 25.2 µs decaps", val: 25.2, max: 135, unit: "µs", pq: true, badge: "FIPS 203" },
        { name: "Hybrid X25519-MLKEM768 Decaps", sub: "40.7 µs encaps · 45.9 µs decaps", val: 45.9, max: 135, unit: "µs", pq: true, badge: "IETF Hybrid" },
        { name: "JWT Verify — HS512 (PQ Symmetric)", sub: "0.70 µs (700.3 ns) · ~1.43M ops/s", val: 0.70, max: 135, unit: "µs", pq: true, badge: "256-bit Safe" },
        { name: "JWT Verify — ES256 (Classical P-256)", sub: "~34,600 ops/s per core", val: 28.91, max: 135, unit: "µs", pq: false, badge: "Classical" },
        { name: "JWT Verify — EdDSA (Classical Ed25519)", sub: "~64,400 ops/s per core", val: 15.53, max: 135, unit: "µs", pq: false, badge: "Classical" }
      ]
    },
    http: {
      title: "Real Loopback HTTP/1.1 Keep-Alive Throughput (higher is better)",
      legend: [
        { label: "pulse v0.2.0 (3.2–5.6 MiB RSS, 0 errors)", cls: "swatch-pulse" },
        { label: "Go 1.27.5 + Echo v5.5.0 (16–47 MiB RSS)", cls: "swatch-echo" }
      ],
      higherIsBetter: true,
      rows: [
        { name: "1-Core GET /users/:id (c=256)", sub: "pulse 3.3 MiB vs Echo 20.1 MiB", pulse: 172.7, echo: 121.9, unit: "k req/s", badge: "+42% · 6.1× less RAM" },
        { name: "1-Core POST /echo bind+val (c=64)", sub: "pulse 3.3 MiB vs Echo 20.2 MiB", pulse: 171.5, echo: 118.1, unit: "k req/s", badge: "+45% · 6.1× less RAM" },
        { name: "1-Core MW Stack (c=256)", sub: "p99 1.68 ms vs Echo 3.40 ms", pulse: 168.2, echo: 110.5, unit: "k req/s", badge: "+52% · 6.0× less RAM" },
        { name: "8-Shard GET /users/:id (c=1024)", sub: "pulse 0 err / 5.5 MiB vs Echo 77 err / 47.4 MiB", pulse: 179.5, echo: 149.1, unit: "k req/s", badge: "+20% · 8.5× less RAM" },
        { name: "8-Shard MW Stack (c=1024)", sub: "pulse 0 err / 6.0 MiB vs Echo 126 err / 45.4 MiB", pulse: 174.9, echo: 147.3, unit: "k req/s", badge: "+19% · 7.5× less RAM" },
        { name: "8-Proc SO_REUSEPORT MW (c=1024)", sub: "pulse 23.7 MiB vs Echo 107.8 MiB (160 err)", pulse: 168.6, echo: 107.6, unit: "k req/s", badge: "+57% · 4.6× less RAM" }
      ]
    }
  };

  const DOC_ITEMS = [
    {
      cat: "Post-Quantum",
      title: "ML-DSA-65 & ML-KEM-768 Crypto",
      desc: "Pure-Blood FIPS 203/204 implementations, Hybrid X25519-MLKEM768, sealed envelopes, and pulse_pq_status().",
      path: "src/crypto/mldsa.blood · mlkem.blood",
      url: "https://github.com/simonepelosi/pulse/tree/main/src/crypto",
      keywords: "pq post quantum ml-dsa ml-kem x25519 fips 203 204 envelope crypto"
    },
    {
      cat: "Routing",
      title: "Radix Router, Groups & HostRouter",
      desc: "Flat-pool POD radix tree, suffix params, auto-HEAD, custom 404/405, nestable AppGroup, and virtual hosts.",
      path: "src/routing/router.blood · group.blood",
      url: "https://github.com/simonepelosi/pulse/tree/main/src/routing",
      keywords: "router radix group subdomain host_router reverse route 404 405 head"
    },
    {
      cat: "Core",
      title: "Context, Cookies, Multipart & HTML",
      desc: "Value-returning Response, HMAC-SHA-512 / AES-256-GCM / PQ sealed cookies, RFC 7578 multipart, and Blood html adapter.",
      path: "src/core/context.blood · cookies.blood",
      url: "https://github.com/simonepelosi/pulse/tree/main/src/core",
      keywords: "context response cookies signed encrypted sealed multipart html renderer"
    },
    {
      cat: "Errors & Binding",
      title: "IntoHttpError, Binder & @derive(Validate)",
      desc: "Typed domain errors, RFC 9457 ProblemDetails, unified JSON/query/form/header binder, and compile-time DTO validation.",
      path: "src/binding/binder.blood · validate.blood",
      url: "https://github.com/simonepelosi/pulse/tree/main/src/binding",
      keywords: "error intohttperror problem details binder json query form validate derive"
    },
    {
      cat: "Middleware",
      title: "Zero-Copy Pipeline & 23+ Built-Ins",
      desc: "MwSlot/MwStore pool, CORS, JWT (ML-DSA-65/HS512/EdDSA/ES256/JWKS), CSRF, Sessions, RateLimiter, ResponseCache, Compress, Trace, Metrics.",
      path: "src/middleware/pipeline.blood (+17)",
      url: "https://github.com/simonepelosi/pulse/tree/main/src/middleware",
      keywords: "middleware jwt cors csrf session rate limit cache compress decompress trace metrics logger timeout secure etag auth"
    },
    {
      cat: "OpenAPI 3.1",
      title: "@derive(ToSchema), Swagger UI & Scalar",
      desc: "Compile-time JSON Schema 2020-12 constraints, components.schemas + $ref, auto error responses, and pre-baked PreparedReply docs.",
      path: "src/openapi/openapi.blood",
      url: "https://github.com/simonepelosi/pulse/blob/main/src/openapi/openapi.blood",
      keywords: "openapi swagger scalar toschema derive schema json docs"
    },
    {
      cat: "Production",
      title: "TLS 1.3, Unix Sockets, Sharding & Probes",
      desc: "start_tls, start_unix, ServerLifecycle, multi-core start_sharded_until, Kubernetes /healthz & /readyz, StaticAssetBundle Range 206.",
      path: "src/server/server.blood · handler.blood",
      url: "https://github.com/simonepelosi/pulse/tree/main/src/server",
      keywords: "server tls unix socket sharded reuseport healthz readyz static range proxy"
    },
    {
      cat: "Real-Time",
      title: "SseBroker, WsHub & LiveStream",
      desc: "Room-based SSE pub-sub with Last-Event-ID replay, single-encode RFC 6455 WebSocket rooms, and PulseExchange streaming.",
      path: "src/server/realtime.blood",
      url: "https://github.com/simonepelosi/pulse/blob/main/src/server/realtime.blood",
      keywords: "sse websocket ws realtime broker hub stream exchange pipe"
    },
    {
      cat: "Testing",
      title: "In-Memory TestApp & TestSession",
      desc: "Zero-socket loopback testing over http.Call.Loopback with Dispatch DI, structured log assertions, and automatic cookie jar.",
      path: "src/testing/testing.blood",
      url: "https://github.com/simonepelosi/pulse/blob/main/src/testing/testing.blood",
      keywords: "test testing testapp testsession loopback cookie jar"
    }
  ];

  // Lightweight safe Blood syntax highlighter (escapes HTML first)
  function escapeHtml(str) {
    return str
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;");
  }

  function highlightBlood(code) {
    const escaped = escapeHtml(code);
    const tokenRe = /(\/\/[^\n]*)|("(?:\\.|[^"\\])*")|(@[A-Za-z_][A-Za-z0-9_.]*)|\b(namespace|pub|priv|struct|enum|fn|let|mut|move|return|match|if|else|for|in|try|catch|fail|fails|needs|provide|layer|service|impl|assert|test|true|false)\b|\b(u8|u16|u32|u64|i32|i64|f64|bool|str|Result|Option|Vec|App|Context|Response|HttpError|RouteError|CreateTask|UserError|UserRepo|ApiDispatch|JwtConfig|OpenApiConfig|DocsUi|TestRequest|CookieOptions)\b|\b(\d+(?:\.\d+)?(?:u8|u16|u32|u64|i32|i64)?|0x[0-9a-fA-F]+u?\d*)\b/g;
    return escaped.replace(tokenRe, (m, com, str, attr, kw, ty, num) => {
      if (com) return `<span class="tok-com">${com}</span>`;
      if (str) return `<span class="tok-str">${str}</span>`;
      if (attr) return `<span class="tok-attr">${attr}</span>`;
      if (kw) return `<span class="tok-kw">${kw}</span>`;
      if (ty) return `<span class="tok-type">${ty}</span>`;
      if (num) return `<span class="tok-num">${num}</span>`;
      return m;
    });
  }

  // Theme toggle
  const htmlEl = document.documentElement;
  const savedTheme = localStorage.getItem("pulse-theme");
  if (savedTheme === "light" || savedTheme === "dark") {
    htmlEl.setAttribute("data-theme", savedTheme);
  }
  const themeBtn = document.getElementById("theme-toggle");
  if (themeBtn) {
    themeBtn.addEventListener("click", () => {
      const next = htmlEl.getAttribute("data-theme") === "dark" ? "light" : "dark";
      htmlEl.setAttribute("data-theme", next);
      localStorage.setItem("pulse-theme", next);
    });
  }

  // Mobile nav drawer
  const menuBtn = document.getElementById("menu-toggle");
  const mobileNav = document.getElementById("mobile-nav");
  if (menuBtn && mobileNav) {
    menuBtn.addEventListener("click", () => {
      const isHidden = mobileNav.hasAttribute("hidden");
      if (isHidden) {
        mobileNav.removeAttribute("hidden");
        menuBtn.setAttribute("aria-expanded", "true");
      } else {
        mobileNav.setAttribute("hidden", "");
        menuBtn.setAttribute("aria-expanded", "false");
      }
    });
    mobileNav.querySelectorAll("a").forEach((a) => {
      a.addEventListener("click", () => {
        mobileNav.setAttribute("hidden", "");
        menuBtn.setAttribute("aria-expanded", "false");
      });
    });
  }

  // Code tabs
  let currentCodeKey = "quickstart";
  const codeDisplay = document.getElementById("code-display");
  const codeFilename = document.getElementById("code-filename");
  const codeTabBtns = document.querySelectorAll("[data-code-tab]");

  function renderCodeTab(key) {
    const item = CODE_SNIPPETS[key];
    if (!item || !codeDisplay || !codeFilename) return;
    currentCodeKey = key;
    codeFilename.textContent = item.filename;
    codeDisplay.innerHTML = highlightBlood(item.code);
    codeTabBtns.forEach((btn) => {
      const active = btn.getAttribute("data-code-tab") === key;
      btn.classList.toggle("active", active);
      btn.setAttribute("aria-selected", active ? "true" : "false");
    });
  }

  codeTabBtns.forEach((btn) => {
    btn.addEventListener("click", () => renderCodeTab(btn.getAttribute("data-code-tab")));
  });
  renderCodeTab("quickstart");

  // Copy helpers
  function attachCopy(btnId, getText) {
    const btn = document.getElementById(btnId);
    if (!btn) return;
    btn.addEventListener("click", async () => {
      try {
        await navigator.clipboard.writeText(getText());
        const prev = btn.textContent;
        btn.textContent = "Copied!";
        btn.classList.add("copied");
        setTimeout(() => {
          btn.textContent = prev;
          btn.classList.remove("copied");
        }, 1600);
      } catch (_err) {
        // Fallback ignored silently if clipboard blocked
      }
    });
  }

  attachCopy("copy-code-btn", () => CODE_SNIPPETS[currentCodeKey].code);
  attachCopy("copy-install-btn", () => {
    const el = document.getElementById("install-cmd");
    return el ? el.textContent.trim() : "";
  });

  // Benchmark renderer
  const benchPanel = document.getElementById("bench-panel");
  const benchTabBtns = document.querySelectorAll("[data-bench-tab]");

  function renderBenchTab(key) {
    const suite = BENCH_SUITES[key];
    if (!suite || !benchPanel) return;

    benchTabBtns.forEach((btn) => {
      const active = btn.getAttribute("data-bench-tab") === key;
      btn.classList.toggle("active", active);
      btn.setAttribute("aria-selected", active ? "true" : "false");
    });

    const legendHtml = suite.legend
      .map((l) => `<span class="legend-item"><span class="legend-swatch ${l.cls}"></span>${escapeHtml(l.label)}</span>`)
      .join("");

    let rowsHtml = "";
    if (suite.pqMode) {
      rowsHtml = suite.rows
        .map((r) => {
          const pct = Math.max(2, Math.min(100, (r.val / r.max) * 100));
          const fillCls = r.pq ? "bar-fill-pq" : "bar-fill-echo";
          const badgeCls = r.pq ? "bench-badge bench-badge-pq" : "bench-badge";
          return `
            <div class="bench-row">
              <div class="bench-name">${escapeHtml(r.name)}<span class="bench-sub">${escapeHtml(r.sub)}</span></div>
              <div class="bench-bars">
                <div class="bar-line">
                  <div class="bar-track"><div class="bar-fill ${fillCls}" style="width:${pct.toFixed(1)}%"></div></div>
                  <div class="bar-val"><strong>${r.val} ${escapeHtml(r.unit)}</strong></div>
                </div>
              </div>
              <span class="${badgeCls}">${escapeHtml(r.badge)}</span>
            </div>`;
        })
        .join("");
    } else {
      const maxVal = Math.max(...suite.rows.flatMap((r) => [r.pulse, r.echo]));
      rowsHtml = suite.rows
        .map((r) => {
          const pPct = Math.max(4, (r.pulse / maxVal) * 100);
          const ePct = Math.max(4, (r.echo / maxVal) * 100);
          return `
            <div class="bench-row">
              <div class="bench-name">${escapeHtml(r.name)}<span class="bench-sub">${escapeHtml(r.sub)}</span></div>
              <div class="bench-bars">
                <div class="bar-line">
                  <div class="bar-track"><div class="bar-fill bar-fill-pulse" style="width:${pPct.toFixed(1)}%"></div></div>
                  <div class="bar-val"><strong>${r.pulse} ${escapeHtml(r.unit)}</strong></div>
                </div>
                <div class="bar-line">
                  <div class="bar-track"><div class="bar-fill bar-fill-echo" style="width:${ePct.toFixed(1)}%"></div></div>
                  <div class="bar-val">${r.echo} ${escapeHtml(r.unit)}</div>
                </div>
              </div>
              <span class="bench-badge">${escapeHtml(r.badge)}</span>
            </div>`;
        })
        .join("");
    }

    benchPanel.innerHTML = `
      <div class="bench-summary">
        <h3>${escapeHtml(suite.title)}</h3>
        <div class="bench-legend">${legendHtml}</div>
      </div>
      <div class="bench-rows">${rowsHtml}</div>
    `;
  }

  benchTabBtns.forEach((btn) => {
    btn.addEventListener("click", () => renderBenchTab(btn.getAttribute("data-bench-tab")));
  });
  renderBenchTab("router");

  // Searchable docs grid
  const docsSearch = document.getElementById("docs-search");
  const docsGrid = document.getElementById("docs-grid");
  const docsCount = document.getElementById("docs-count");

  function renderDocs(query) {
    if (!docsGrid || !docsCount) return;
    const q = (query || "").trim().toLowerCase();
    const filtered = q
      ? DOC_ITEMS.filter((d) =>
          `${d.cat} ${d.title} ${d.desc} ${d.path} ${d.keywords}`.toLowerCase().includes(q)
        )
      : DOC_ITEMS;

    docsCount.textContent = `${filtered.length} / ${DOC_ITEMS.length} modules`;
    docsGrid.innerHTML = filtered
      .map(
        (d) => `
          <a class="doc-card" href="${escapeHtml(d.url)}" target="_blank" rel="noopener noreferrer">
            <div>
              <div class="doc-card-cat">${escapeHtml(d.cat)}</div>
              <h3>${escapeHtml(d.title)}</h3>
              <p>${escapeHtml(d.desc)}</p>
            </div>
            <div class="doc-card-path">${escapeHtml(d.path)} ↗</div>
          </a>`
      )
      .join("");
  }

  if (docsSearch) {
    docsSearch.addEventListener("input", (e) => renderDocs(e.target.value));
  }
  renderDocs("");
})();
