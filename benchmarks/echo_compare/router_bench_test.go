package echo_compare

import (
	"bytes"
	"net/http"
	"net/http/httptest"
	"net/url"
	"testing"

	"github.com/labstack/echo/v5"
	"github.com/labstack/echo/v5/middleware"
)

type routeSpec struct {
	method string
	path   string
}

var apiRoutes = []routeSpec{
	{http.MethodGet, "/"},
	{http.MethodGet, "/health"},
	{http.MethodGet, "/metrics"},
	{http.MethodGet, "/api/v1/users"},
	{http.MethodPost, "/api/v1/users"},
	{http.MethodGet, "/api/v1/users/me"},
	{http.MethodGet, "/api/v1/users/new"},
	{http.MethodGet, "/api/v1/users/:id"},
	{http.MethodPut, "/api/v1/users/:id"},
	{http.MethodDelete, "/api/v1/users/:id"},
	{http.MethodGet, "/api/v1/users/:id/posts"},
	{http.MethodPost, "/api/v1/users/:id/posts"},
	{http.MethodGet, "/api/v1/users/:id/posts/:post_id"},
	{http.MethodPatch, "/api/v1/users/:id/posts/:post_id"},
	{http.MethodDelete, "/api/v1/users/:id/posts/:post_id"},
	{http.MethodGet, "/api/v1/users/:id/followers"},
	{http.MethodGet, "/api/v1/users/:id/following"},
	{http.MethodGet, "/api/v1/users/admin/dashboard"},
	{http.MethodGet, "/api/v1/users/admin/audit"},
	{http.MethodGet, "/api/v1/orgs/:org"},
	{http.MethodGet, "/api/v1/orgs/:org/members"},
	{http.MethodGet, "/api/v1/orgs/:org/members/:username"},
	{http.MethodGet, "/api/v1/orgs/:org/repos"},
	{http.MethodPost, "/api/v1/orgs/:org/repos"},
	{http.MethodGet, "/api/v1/repos/:owner/:repo"},
	{http.MethodPatch, "/api/v1/repos/:owner/:repo"},
	{http.MethodDelete, "/api/v1/repos/:owner/:repo"},
	{http.MethodGet, "/api/v1/repos/:owner/:repo/issues"},
	{http.MethodPost, "/api/v1/repos/:owner/:repo/issues"},
	{http.MethodGet, "/api/v1/repos/:owner/:repo/issues/:number"},
	{http.MethodPatch, "/api/v1/repos/:owner/:repo/issues/:number"},
	{http.MethodGet, "/api/v1/repos/:owner/:repo/issues/:number/comments"},
	{http.MethodPost, "/api/v1/repos/:owner/:repo/issues/:number/comments"},
	{http.MethodGet, "/api/v1/repos/:owner/:repo/pulls"},
	{http.MethodGet, "/api/v1/repos/:owner/:repo/pulls/:number"},
	{http.MethodGet, "/api/v1/repos/:owner/:repo/releases/:tag"},
	{http.MethodGet, "/api/v1/repos/:owner/:repo/commits/:sha"},
	{http.MethodGet, "/api/v1/search/repositories"},
	{http.MethodGet, "/api/v1/search/issues"},
	{http.MethodGet, "/static/*"},
}

type benchUser struct {
	ID     string `json:"id"`
	Name   string `json:"name"`
	Active bool   `json:"active"`
}

type benchEchoIn struct {
	Message string `json:"message"`
	Count   uint32 `json:"count"`
}

var cachedOpenAPI = []byte(`{"openapi":"3.1.0","info":{"title":"Echo Bench API","version":"0.1.0"},"paths":{"/api/v1/users/{id}":{"get":{"summary":"Show user","responses":{"200":{"description":"OK"}}}}}}`)

func noopHandler(c *echo.Context) error {
	return nil
}

func newBenchEchoRouter() (*echo.Echo, echo.Router, *echo.Context) {
	e := echo.New()
	for _, r := range apiRoutes {
		e.Add(r.method, r.path, noopHandler)
	}
	c := e.AcquireContext()
	return e, e.Router(), c
}

func newBenchEchoApp(withMW, withRateLimit bool) *echo.Echo {
	e := echo.New()
	if withMW {
		e.Use(middleware.RequestID())
		e.Use(middleware.Secure())
		e.Use(middleware.CORS("https://bench.example.com"))
	}
	if withRateLimit {
		e.Use(middleware.RateLimiter(middleware.NewRateLimiterMemoryStore(1_000_000)))
	}
	for _, r := range apiRoutes {
		if r.method == http.MethodGet && r.path == "/api/v1/users/:id" {
			continue
		}
		e.Add(r.method, r.path, func(c *echo.Context) error {
			return c.String(http.StatusOK, "ok")
		})
	}
	e.GET("/api/v1/users/:id", func(c *echo.Context) error {
		id := c.Param("id")
		return c.JSON(http.StatusOK, benchUser{
			ID:     id,
			Name:   "user-" + id,
			Active: true,
		})
	})
	e.POST("/api/v1/echo", func(c *echo.Context) error {
		var in benchEchoIn
		if err := c.Bind(&in); err != nil {
			return echo.NewHTTPError(http.StatusBadRequest, err.Error())
		}
		if in.Message == "" {
			return echo.NewHTTPError(http.StatusUnprocessableEntity, "message required")
		}
		return c.JSON(http.StatusOK, in)
	})
	e.GET("/openapi.json", func(c *echo.Context) error {
		c.Response().Header().Set("Cache-Control", "public, max-age=60")
		return c.JSONBlob(http.StatusOK, cachedOpenAPI)
	})
	return e
}

var benchSink int

func runRouterBench(b *testing.B, method, path string) {
	_, router, c := newBenchEchoRouter()
	req := &http.Request{
		Method: method,
		URL:    &url.URL{Path: path},
	}
	c.Reset(req, nil)
	acc := 0
	b.ReportAllocs()
	b.ResetTimer()
	for i := 0; i < b.N; i++ {
		_ = router.Route(c)
		vals := c.PathValues()
		if len(vals) > 0 {
			acc += len(vals[0].Value)
		} else {
			acc += len(c.Path())
		}
	}
	benchSink = acc
}

// --- Router Microbenchmarks (Echo v5.5.0 on Go 1.27.5) ---

func BenchmarkEchoV5Router_Static(b *testing.B) {
	runRouterBench(b, http.MethodGet, "/api/v1/users/admin/dashboard")
}

func BenchmarkEchoV5Router_Param1(b *testing.B) {
	runRouterBench(b, http.MethodGet, "/api/v1/users/42")
}

func BenchmarkEchoV5Router_Param3(b *testing.B) {
	runRouterBench(b, http.MethodGet, "/api/v1/repos/anomalyco/blood/issues/1337/comments")
}

func BenchmarkEchoV5Router_Backtrack(b *testing.B) {
	runRouterBench(b, http.MethodGet, "/api/v1/users/admin/posts/99")
}

func BenchmarkEchoV5Router_Wildcard(b *testing.B) {
	runRouterBench(b, http.MethodGet, "/static/assets/v2/js/swagger-ui-bundle.js")
}

func BenchmarkEchoV5Router_404(b *testing.B) {
	runRouterBench(b, http.MethodGet, "/api/v1/repos/anomalyco/blood/nonexistent/path")
}

func BenchmarkEchoV5Router_405(b *testing.B) {
	runRouterBench(b, http.MethodDelete, "/api/v1/users/admin/dashboard")
}

// --- Pipeline / Middleware / JSON Roundtrip Microbenchmarks (Echo v5.5.0) ---

type discardRW struct {
	hdr  http.Header
	code int
	n    int
}

func (d *discardRW) Header() http.Header        { return d.hdr }
func (d *discardRW) WriteHeader(statusCode int) { d.code = statusCode }
func (d *discardRW) Write(p []byte) (int, error) {
	d.n += len(p)
	return len(p), nil
}
func (d *discardRW) reset() {
	clear(d.hdr)
	d.code = 200
	d.n = 0
}

func BenchmarkEchoV5Pipe_BareJSON(b *testing.B) {
	e := newBenchEchoApp(false, false)
	req := httptest.NewRequest(http.MethodGet, "/api/v1/users/42", nil)
	req.Header.Set("Origin", "https://bench.example.com")
	rw := &discardRW{hdr: make(http.Header, 8)}
	acc := 0
	b.ReportAllocs()
	b.ResetTimer()
	for i := 0; i < b.N; i++ {
		rw.reset()
		e.ServeHTTP(rw, req)
		acc += rw.code
	}
	benchSink = acc
}

func BenchmarkEchoV5Pipe_MWStackJSON(b *testing.B) {
	e := newBenchEchoApp(true, false)
	req := httptest.NewRequest(http.MethodGet, "/api/v1/users/42", nil)
	req.Header.Set("Origin", "https://bench.example.com")
	rw := &discardRW{hdr: make(http.Header, 16)}
	acc := 0
	b.ReportAllocs()
	b.ResetTimer()
	for i := 0; i < b.N; i++ {
		rw.reset()
		e.ServeHTTP(rw, req)
		acc += rw.code
	}
	benchSink = acc
}

func BenchmarkEchoV5Pipe_MWRateLimitJSON(b *testing.B) {
	e := newBenchEchoApp(true, true)
	req := httptest.NewRequest(http.MethodGet, "/api/v1/users/42", nil)
	req.Header.Set("Origin", "https://bench.example.com")
	req.RemoteAddr = "127.0.0.1:50000"
	rw := &discardRW{hdr: make(http.Header, 16)}
	acc := 0
	b.ReportAllocs()
	b.ResetTimer()
	for i := 0; i < b.N; i++ {
		rw.reset()
		e.ServeHTTP(rw, req)
		acc += rw.code
	}
	benchSink = acc
}

func BenchmarkEchoV5Pipe_PostBindValidate(b *testing.B) {
	e := newBenchEchoApp(false, false)
	payload := []byte(`{"message":"hello","count":123}`)
	rw := &discardRW{hdr: make(http.Header, 8)}
	acc := 0
	b.ReportAllocs()
	b.ResetTimer()
	for i := 0; i < b.N; i++ {
		rw.reset()
		req := httptest.NewRequest(http.MethodPost, "/api/v1/echo", bytes.NewReader(payload))
		req.Header.Set("Content-Type", "application/json")
		e.ServeHTTP(rw, req)
		acc += rw.code
	}
	benchSink = acc
}

func BenchmarkEchoV5Pipe_OpenAPICached(b *testing.B) {
	e := newBenchEchoApp(false, false)
	req := httptest.NewRequest(http.MethodGet, "/openapi.json", nil)
	rw := &discardRW{hdr: make(http.Header, 8)}
	acc := 0
	b.ReportAllocs()
	b.ResetTimer()
	for i := 0; i < b.N; i++ {
		rw.reset()
		e.ServeHTTP(rw, req)
		acc += rw.code
	}
	benchSink = acc
}

func TestEchoV5RoutesSanity(t *testing.T) {
	_, router, c := newBenchEchoRouter()
	c.Reset(&http.Request{Method: http.MethodGet, URL: &url.URL{Path: "/api/v1/users/admin/posts/99"}}, nil)
	_ = router.Route(c)
	if c.Param("id") != "admin" || c.Param("post_id") != "99" {
		t.Fatalf("expected id=admin post_id=99, got id=%q post_id=%q", c.Param("id"), c.Param("post_id"))
	}
	c.Reset(&http.Request{Method: http.MethodGet, URL: &url.URL{Path: "/api/v1/repos/anomalyco/blood/issues/1337/comments"}}, nil)
	_ = router.Route(c)
	if c.Param("owner") != "anomalyco" || c.Param("repo") != "blood" || c.Param("number") != "1337" {
		t.Fatalf("unexpected params: %+v", c.PathValues())
	}
}
