# syntax=docker/dockerfile:1.7
# Multi-stage, reproducible container build for a Blood v0.0.30 + pulse HTTP server.
#
# Build (defaults to serving the pulse documentation site & JSON APIs):
#   docker build -t pulse-server .
#   docker run --rm -p 8080:8080 pulse-server
#
# Override ENTRYPOINT to compile any other `pub fn main()` in your Blood package:
#   docker build --build-arg ENTRYPOINT=my_api.main -t my-api .

FROM debian:bookworm-slim@sha256:8fc23199a66929a35c183c2592c022cd5a99f07fd512fc0e1b9cee4b7329fe2c AS builder

ARG ENTRYPOINT=pulse.examples.site.main
ENV BLOOD_VERSION=0.0.30 \
    PATH="/root/.blood/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        ca-certificates \
        clang-19 \
        curl \
        git \
        lld-19 \
    && ln -sfn /usr/bin/clang-19 /usr/local/bin/clang \
    && ln -sfn /usr/bin/ld.lld-19 /usr/local/bin/ld.lld \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /src

# 1. Install pinned Blood v0.0.30 toolchain (SHA-256 verified for linux/amd64 and linux/arm64)
COPY scripts/install-blood.sh scripts/install-blood.sh
RUN bash scripts/install-blood.sh

# 2. Fetch and verify locked dependencies first for Docker layer caching
COPY package.blood package.lock ./
RUN blood pkg fetch && blood pkg fetch --frozen

# 3. Copy sources and build an LTO-optimized native release binary
COPY src ./src
COPY examples ./examples
COPY site ./site
COPY blood-lint.json ./

RUN mkdir -p /out \
    && blood build "${ENTRYPOINT}" -o /out/pulse-server --release --opt 3 --lto thin

FROM debian:bookworm-slim@sha256:8fc23199a66929a35c183c2592c022cd5a99f07fd512fc0e1b9cee4b7329fe2c AS runtime

RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates curl \
    && rm -rf /var/lib/apt/lists/* \
    && groupadd --gid 10001 pulse \
    && useradd --uid 10001 --gid 10001 --home-dir /app --shell /usr/sbin/nologin pulse

WORKDIR /app
COPY --from=builder /out/pulse-server /usr/local/bin/pulse-server
COPY --from=builder --chown=10001:10001 /src/site /app/site

USER 10001:10001
EXPOSE 8080

HEALTHCHECK --interval=15s --timeout=3s --start-period=5s --retries=3 \
    CMD curl --fail --silent http://127.0.0.1:8080/api/benchmarks >/dev/null || exit 1

ENTRYPOINT ["/usr/local/bin/pulse-server"]
CMD ["--serve", "0.0.0.0:8080"]
