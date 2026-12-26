package main

import (
	"context"
	"flag"
	"fmt"
	"net"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"

	"github.com/labstack/echo/v5"
	"github.com/labstack/echo/v5/middleware"
)

type benchUser struct {
	ID     string `json:"id"`
	Name   string `json:"name"`
	Active bool   `json:"active"`
}

type benchEchoIn struct {
	Message string `json:"message"`
	Count   uint32 `json:"count"`
}

var apiRoutes = []struct{ method, path string }{
	{http.MethodGet, "/"},
	{http.MethodGet, "/health"},
	{http.MethodGet, "/metrics"},
	{http.MethodGet, "/api/v1/users"},
	{http.MethodPost, "/api/v1/users"},
	{http.MethodGet, "/api/v1/users/me"},
	{http.MethodGet, "/api/v1/users/new"},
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

var cachedOpenAPI = []byte(`{"openapi":"3.1.0","info":{"title":"Echo Bench API","version":"0.1.0"},"paths":{"/api/v1/users/{id}":{"get":{"summary":"Show user","responses":{"200":{"description":"OK"}}}}}}`)

func buildEcho(withMW bool) *echo.Echo {
	e := echo.New()
	if withMW {
		e.Use(middleware.RequestID())
		e.Use(middleware.Secure())
		e.Use(middleware.CORS("https://bench.example.com"))
	}
	for _, r := range apiRoutes {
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

func listenSocket(addr string, reusePort bool) (net.Listener, error) {
	lc := net.ListenConfig{}
	if reusePort {
		lc.Control = func(network, address string, c syscall.RawConn) error {
			var sockErr error
			if err := c.Control(func(fd uintptr) {
				sockErr = syscall.SetsockoptInt(int(fd), syscall.SOL_SOCKET, syscall.SO_REUSEADDR, 1)
				if sockErr == nil {
					sockErr = syscall.SetsockoptInt(int(fd), syscall.SOL_SOCKET, syscall.SO_REUSEPORT, 1)
				}
			}); err != nil {
				return err
			}
			return sockErr
		}
	}
	return lc.Listen(context.Background(), "tcp4", addr)
}

func main() {
	port := flag.Int("port", 18081, "TCP listen port on 127.0.0.1")
	withMW := flag.Bool("mw", false, "Enable RequestID + Secure + CORS middleware stack")
	reusePort := flag.Bool("reuseport", false, "Enable SO_REUSEPORT for multi-process serving")
	flag.Parse()

	addr := fmt.Sprintf("127.0.0.1:%d", *port)
	ln, err := listenSocket(addr, *reusePort)
	if err != nil {
		fmt.Fprintf(os.Stderr, "listen %s failed: %v\n", addr, err)
		os.Exit(1)
	}

	e := buildEcho(*withMW)
	srv := &http.Server{
		Handler:           e,
		ReadHeaderTimeout: 10 * time.Second,
	}

	go func() {
		sigCh := make(chan os.Signal, 1)
		signal.Notify(sigCh, syscall.SIGINT, syscall.SIGTERM)
		<-sigCh
		ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
		defer cancel()
		_ = srv.Shutdown(ctx)
	}()

	if err := srv.Serve(ln); err != nil && err != http.ErrServerClosed {
		fmt.Fprintf(os.Stderr, "serve failed: %v\n", err)
		os.Exit(1)
	}
}
