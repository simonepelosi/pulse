package main

import (
	"bufio"
	"bytes"
	"flag"
	"fmt"
	"io"
	"net"
	"slices"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"
)

// High-performance HTTP/1.1 keep-alive load generator with zero per-request client allocations
// so benchmark numbers reflect the server under test rather than Go's net/http client overhead.
func readHTTPResponse(r *bufio.Reader, scratch []byte) (int, error) {
	line, err := r.ReadSlice('\n')
	if err != nil {
		return 0, err
	}
	if len(line) < 12 || !bytes.HasPrefix(line, []byte("HTTP/1.")) {
		return 0, fmt.Errorf("bad status line: %q", string(line))
	}
	status := int(line[9]-'0')*100 + int(line[10]-'0')*10 + int(line[11]-'0')

	contentLen := -1
	chunked := false
	for {
		hdr, err := r.ReadSlice('\n')
		if err != nil {
			return 0, err
		}
		if len(hdr) <= 2 && (bytes.Equal(hdr, []byte("\r\n")) || bytes.Equal(hdr, []byte("\n"))) {
			break
		}
		if len(hdr) >= 16 && bytes.EqualFold(hdr[:15], []byte("content-length:")) {
			v := bytes.TrimSpace(hdr[15:])
			n, perr := strconv.Atoi(string(v))
			if perr != nil {
				return 0, perr
			}
			contentLen = n
		} else if len(hdr) >= 18 && bytes.EqualFold(hdr[:18], []byte("transfer-encoding:")) {
			if bytes.Contains(bytes.ToLower(hdr[18:]), []byte("chunked")) {
				chunked = true
			}
		}
	}

	if chunked {
		for {
			szLine, err := r.ReadSlice('\n')
			if err != nil {
				return 0, err
			}
			szStr := strings.TrimSpace(string(szLine))
			if semi := strings.IndexByte(szStr, ';'); semi >= 0 {
				szStr = szStr[:semi]
			}
			sz, err := strconv.ParseInt(szStr, 16, 64)
			if err != nil {
				return 0, err
			}
			if sz == 0 {
				// consume trailing CRLF
				if _, err := r.ReadSlice('\n'); err != nil {
					return 0, err
				}
				break
			}
			if _, err := io.CopyN(io.Discard, r, sz+2); err != nil {
				return 0, err
			}
		}
		return status, nil
	}

	if contentLen > 0 {
		rem := contentLen
		for rem > 0 {
			n := rem
			if n > len(scratch) {
				n = len(scratch)
			}
			got, err := io.ReadFull(r, scratch[:n])
			if err != nil {
				return 0, err
			}
			rem -= got
		}
	}
	return status, nil
}

func buildRawRequest(method, path, origin, body string) []byte {
	var b bytes.Buffer
	b.WriteString(method)
	b.WriteByte(' ')
	b.WriteString(path)
	b.WriteString(" HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: keep-alive\r\n")
	if origin != "" {
		b.WriteString("Origin: ")
		b.WriteString(origin)
		b.WriteString("\r\n")
	}
	if len(body) > 0 {
		b.WriteString("Content-Type: application/json\r\nContent-Length: ")
		b.WriteString(strconv.Itoa(len(body)))
		b.WriteString("\r\n\r\n")
		b.WriteString(body)
	} else {
		b.WriteString("\r\n")
	}
	return b.Bytes()
}

func main() {
	addr := flag.String("addr", "127.0.0.1:18080", "Server address")
	method := flag.String("method", "GET", "HTTP method")
	path := flag.String("path", "/api/v1/users/42", "Request path")
	origin := flag.String("origin", "https://bench.example.com", "Origin header")
	body := flag.String("body", "", "Request JSON body")
	conc := flag.Int("c", 64, "Concurrent keep-alive connections")
	dur := flag.Duration("d", 3*time.Second, "Measurement duration")
	warmup := flag.Duration("w", 500*time.Millisecond, "Warmup duration")
	flag.Parse()

	rawReq := buildRawRequest(*method, *path, *origin, *body)

	var okCount atomic.Int64
	var errCount atomic.Int64
	var measuring atomic.Bool
	var stop atomic.Bool

	workerSamples := make([][]int64, *conc)
	var wg sync.WaitGroup
	wg.Add(*conc)

	for i := 0; i < *conc; i++ {
		workerID := i
		go func() {
			defer wg.Done()
			samples := make([]int64, 0, 8192)
			scratch := make([]byte, 4096)

			var conn net.Conn
			var r *bufio.Reader
			var w *bufio.Writer

			dial := func() bool {
				if conn != nil {
					_ = conn.Close()
				}
				c, err := net.DialTimeout("tcp4", *addr, 2*time.Second)
				if err != nil {
					return false
				}
				if tc, ok := c.(*net.TCPConn); ok {
					_ = tc.SetNoDelay(true)
				}
				conn = c
				r = bufio.NewReaderSize(c, 8192)
				w = bufio.NewWriterSize(c, 4096)
				return true
			}

			defer func() {
				if conn != nil {
					_ = conn.Close()
				}
				workerSamples[workerID] = samples
			}()

			if !dial() {
				errCount.Add(1)
				return
			}

			iter := uint64(0)
			for !stop.Load() {
				t0 := time.Now()
				if _, err := w.Write(rawReq); err != nil {
					if measuring.Load() {
						errCount.Add(1)
					}
					if !dial() {
						return
					}
					continue
				}
				if err := w.Flush(); err != nil {
					if measuring.Load() {
						errCount.Add(1)
					}
					if !dial() {
						return
					}
					continue
				}
				status, err := readHTTPResponse(r, scratch)
				if err != nil || status < 200 || status >= 300 {
					if measuring.Load() {
						errCount.Add(1)
					}
					if !dial() {
						return
					}
					continue
				}
				if measuring.Load() {
					okCount.Add(1)
					// Sample 1 in 4 requests to keep latency histogram overhead negligible
					if (iter & 3) == 0 {
						samples = append(samples, time.Since(t0).Microseconds())
					}
				}
				iter++
			}
		}()
	}

	time.Sleep(*warmup)
	start := time.Now()
	measuring.Store(true)
	time.Sleep(*dur)
	stop.Store(true)
	elapsed := time.Since(start)
	wg.Wait()

	totalOK := okCount.Load()
	totalErr := errCount.Load()
	rps := float64(totalOK) / elapsed.Seconds()

	var all []int64
	for _, s := range workerSamples {
		all = append(all, s...)
	}
	slices.Sort(all)
	pct := func(p float64) float64 {
		if len(all) == 0 {
			return 0
		}
		idx := int(float64(len(all)-1) * p)
		return float64(all[idx]) / 1000.0 // ms
	}

	fmt.Printf("rps=%.1f ok=%d err=%d p50_ms=%.3f p95_ms=%.3f p99_ms=%.3f max_ms=%.3f\n",
		rps, totalOK, totalErr, pct(0.50), pct(0.95), pct(0.99), pct(1.00))
}
