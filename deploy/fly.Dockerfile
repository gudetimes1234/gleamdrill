# The whole app in one image, for Fly.io: the static app behind Caddy and the
# API, in one machine. Fly runs one image per app, where Railway and
# compose.yaml run deploy/web.Dockerfile and server/Dockerfile as two
# services; this file is those two folded together, and deploy/fly-start.sh
# runs both processes. Postgres stays outside (Fly Postgres, or any
# DATABASE_URL). Build context is the REPOSITORY ROOT; fly.toml points here.
#
#   fly deploy                                         # see fly.toml for setup
#   podman build -f deploy/fly.Dockerfile -t gleamdrill-fly .
#
# The two build stages are copies of the other two Dockerfiles' build stages,
# and the runtime stage is server/Dockerfile's runtime plus Caddy. Their
# comments explain each step; change them there and here together.

# ---- The static app (deploy/web.Dockerfile's build stage) -------------------
FROM ghcr.io/gleam-lang/gleam:v1.18.1-erlang-alpine AS web

COPY --from=docker.io/oven/bun:1.3.14-alpine /usr/local/bin/bun /usr/local/bin/bun
RUN apk add --no-cache make

WORKDIR /build
COPY gleam.toml manifest.toml ./
COPY fsrs fsrs
COPY wire wire
COPY tools/gleam-path-fingerprints.mjs tools/
RUN bun tools/gleam-path-fingerprints.mjs . && gleam deps download

COPY package.json bun.lock ./
RUN bun install --frozen-lockfile

COPY . .
RUN make bundle

# ---- The API (server/Dockerfile's build stage) ------------------------------
FROM ghcr.io/gleam-lang/gleam:v1.18.1-elixir-alpine AS api

RUN apk add --no-cache build-base
RUN mix local.hex --force && mix local.rebar --force

WORKDIR /build
COPY fsrs ./fsrs
COPY wire ./wire
COPY server ./server

WORKDIR /build/server
RUN gleam export erlang-shipment

# ---- Runtime: server/Dockerfile's runtime, plus Caddy in front --------------
FROM ghcr.io/gleam-lang/gleam:v1.18.1-elixir-alpine

# Elixir, Go, Haskell and Ruby drills run here, as the `runner` user; see
# server/Dockerfile for why the API stays root and why the uid is odd.
RUN apk add --no-cache libstdc++ openssl ncurses go ghc ruby \
 && adduser -D -H -s /sbin/nologin -u 31337 runner

# Warm Go's build cache as `runner`, exactly as server/Dockerfile does.
RUN mkdir -p /opt/gocache /tmp/gowarm && chown runner /opt/gocache \
 && printf 'module warm\n\ngo 1.21\n' > /tmp/gowarm/go.mod \
 && printf 'package main\nimport (_ "encoding/json"; _ "fmt"; _ "os"; _ "runtime/debug"; _ "sort"; _ "strconv"; _ "strings"; _ "math"; _ "container/heap"; _ "container/list"; _ "math/bits"; _ "slices"; _ "unicode"; _ "bytes"; _ "math/rand"; _ "regexp"; _ "go/scanner"; _ "go/token"; _ "errors"; _ "maps"; _ "cmp")\nfunc main() {}\n' > /tmp/gowarm/main.go \
 && chmod -R a+rX /tmp/gowarm \
 && su -s /bin/sh runner -c 'cd /tmp/gowarm && HOME=/tmp GOCACHE=/opt/gocache GOFLAGS=-mod=mod GOTOOLCHAIN=local CGO_ENABLED=0 GOPROXY=off GOMAXPROCS=1 go build -o /dev/null .' \
 && rm -rf /tmp/gowarm

# Caddy is one static binary; the official image is the cleanest source of it.
COPY --from=docker.io/library/caddy:2-alpine /usr/bin/caddy /usr/bin/caddy
COPY deploy/Caddyfile /etc/caddy/Caddyfile
COPY --from=web /build/dist /srv

COPY --from=api /build/server/build/erlang-shipment /app
COPY deploy/fly-start.sh /usr/local/bin/fly-start.sh

WORKDIR /app

# PORT is Caddy's, the one Fly's proxy talks to. The API listens on loopback
# only, on its own port (fly-start.sh), so the outside world reaches it
# solely through Caddy's /api/* and /health, as under compose.
ENV PORT=8080 RUN_AS_USER=runner
EXPOSE 8080

CMD ["sh", "/usr/local/bin/fly-start.sh"]
