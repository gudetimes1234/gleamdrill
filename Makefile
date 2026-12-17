GLEAM_VERSION   := 1.18.1
RUNTIME_DIR     := assets/gleam-runtime/$(GLEAM_VERSION)
TARBALL_URL     := https://github.com/gleam-lang/gleam/releases/download/v$(GLEAM_VERSION)/gleam-v$(GLEAM_VERSION)-browser.tar.gz
BRYTHON_VERSION := 3.14.3
# `make worker` minifies with whatever bun is on PATH, and the output differs
# between bun versions. Pinned so a bundle built locally, in CI and in the web
# image are the same bytes -- an unpinned bun makes a deploy differ from what
# was tested for no reason anyone can see.
BUN_VERSION     := 1.3.14
PY_RUNTIME_DIR  := assets/python-runtime/$(BRYTHON_VERSION)

.PHONY: dev dev-app dev-api build bundle deploy vendor content verify worker \
        run logs clean-vendor fsrs-test fsrs-vectors server-dev server-test \
        server-smoke app-test api-fixtures e2e tour serve-dist up down \
        down-clean check-versions check-format wire-test tour-check \
        tour-vendor tour-report audit sql tui tui-test tui-runners coachd

# The whole dev stack in one terminal: frontend on :1234, backend on :1637.
# The app on :1234 points at 127.0.0.1:1637 (ffi.mjs apiBase), so the frontend
# alone shows the Offline screen to a signed-in user. Ctrl+C stops both.
dev: vendor content worker
	@$(MAKE) -j2 --no-print-directory dev-app dev-api

# Frontend only — guest mode works; signed in, boot needs the backend.
dev-app:
	gleam run -m lustre/dev start

# Backend only — needs server/.env (see server/.env.example) and Postgres, plus
# `elixir` on PATH: Elixir drills run through the API (server/priv/run.exs),
# here as your own user, in the container as a separate one (RUN_AS_USER).
dev-api:
	@[ -f server/.env ] || { echo "server/.env missing — copy server/.env.example and fill it in"; exit 1; }
	cd server && set -a && . ./.env; set +a; gleam run

build: vendor content bundle

# dist/ from exactly the committed sources, with no content regeneration.
#
# This is what deploy/web.Dockerfile runs, which is why it is split out: the
# image needs neither Elixir nor the drills tree, and it cannot silently ship a
# bundle built from drill content the commit does not actually contain.
bundle: worker
	gleam run -m lustre/dev build

# Both Railway services build from the repository root; the web image builds
# dist/ itself, so nothing has to be current here first. `railway up` picks the
# service from the linked environment.
deploy:
	railway up

# Regenerates src/gleamdrill/content/problems/generated/*.gleam from the drill sources,
# plus the two generated verifiers `verify` runs, and copies the Go prelude
# into the server's priv/ -- drills/go/prelude.go is the one written by hand;
# the server's build context only sees server/, so it carries a copy.
#
# The generator emits unformatted source, so it is formatted here rather than
# exempted from `gleam format --check` -- same as `fsrs-vectors` does for
# test/vectors.gleam. Without this every `make content` would break the CI
# format gate. Drill sources live inside these files as string literals, which
# the formatter does not touch, so the built bundle is unaffected.
content:
	cd drills/elixir && elixir surface.exs
	cd drills && gleam run -m generate
	cp drills/go/prelude.go server/priv/go/prelude.go
	gleam format \
	  src/gleamdrill/content/problems/generated/embedded.gleam \
	  src/gleamdrill/content/problems/generated/embedded_python.gleam \
	  src/gleamdrill/content/problems/generated/embedded_ts.gleam \
	  src/gleamdrill/content/problems/generated/embedded_elixir.gleam \
	  src/gleamdrill/content/problems/generated/embedded_go.gleam \
	  src/gleamdrill/content/problems/generated/embedded_haskell.gleam \
	  src/gleamdrill/content/problems/generated/embedded_ruby.gleam \
	  src/gleamdrill/content/problems/generated/embedded_ruby_refactor.gleam \
	  src/gleamdrill/content/problems/generated/embedded_python_refactor.gleam \
	  src/gleamdrill/content/problems/generated/embedded_go_refactor.gleam \
	  src/gleamdrill/content/problems/generated/embedded_tour.gleam \
	  src/gleamdrill/content/problems/generated/approaches.gleam \
	  src/gleamdrill/content/problems/generated/concepts.gleam \
	  src/gleamdrill/content/problems/generated/patterns.gleam

# Runs every solution variant — primaries and alternates, all five languages —
# against its harness, then the scheduler's conformance suite, the wire format,
# and the app's and server's unit tests (none need Postgres). A new alternate
# is not done until this passes.
verify: content fsrs-test wire-test app-test server-test tour-check
	cd drills && gleam run -m solutions
	cd drills/python && python3 verify_all.py && python3 refactor/verify_all.py
	cd drills/ts && bun verify_all.ts
	cd drills/elixir && elixir verify_all.exs
	cd drills/go && gofmt -l solutions harnesses prelude.go refactor/before refactor/after refactor/harnesses && ./verify_all.sh && python3 refactor/verify_all.py
	cd drills/haskell && ./verify_all.sh
	cd drills/ruby && ./verify_all.sh && refactor/verify_all.sh

# The language tour's 63 lessons are not graded, so the only thing that can
# go wrong with one is that it no longer compiles against the stdlib the
# browser ships. One throwaway project with every lesson as its own module
# catches that for all of them in a single build.
TOUR_CHECK := drills/build/tour_check
tour-check:
	rm -rf $(TOUR_CHECK) && mkdir -p $(TOUR_CHECK)/src
	printf 'name = "tour_check"\nversion = "0.0.0"\ntarget = "javascript"\n\n[dependencies]\ngleam_stdlib = ">= 0.44.0 and < 2.0.0"\n' \
	  > $(TOUR_CHECK)/gleam.toml
	for d in drills/tour/chapter*/lesson*; do \
	  c=$$(basename $$(dirname $$d)); l=$$(basename $$d); \
	  cp $$d/code.gleam $(TOUR_CHECK)/src/$${c}_$${l}.gleam; \
	done
	cp $(RUNTIME_DIR)/precompiled/my_package_ffi.mjs $(TOUR_CHECK)/src/
	cd $(TOUR_CHECK) && gleam build

# Re-vendors the language tour at the commit pinned in drills/tour/UPSTREAM
# (pass TOUR_REF=<sha> to move it). Only the two files the app uses per lesson
# are kept, plus the one FFI module the externals lessons import.
TOUR_REF ?= $$(sed -n 's/^commit \([0-9a-f]*\).*/\1/p' drills/tour/UPSTREAM)
tour-vendor:
	rm -rf drills/build/language-tour
	git clone -q https://github.com/gleam-lang/language-tour.git drills/build/language-tour
	cd drills/build/language-tour && git checkout -q $(TOUR_REF)
	rm -rf drills/tour/chapter*
	for d in drills/build/language-tour/src/content/chapter*/lesson*; do \
	  rel=$${d#drills/build/language-tour/src/content/}; \
	  mkdir -p drills/tour/$$rel; cp $$d/code.gleam $$d/en.html drills/tour/$$rel/; \
	done
	cp drills/build/language-tour/static/precompiled/my_package_ffi.mjs $(RUNTIME_DIR)/precompiled/
	@echo "vendored $$(ls -d drills/tour/chapter*/lesson* | wc -l) lessons at $(TOUR_REF); now: make content"

# The scheduler is compiled to Erlang by the server and to JavaScript by the
# app, so it is tested both ways: identical results are what licenses sharing
# one module between them.
fsrs-test:
	cd fsrs && gleam test
	cd fsrs && gleam test --target javascript

# The wire format is shared the same way, and for the same reason: every
# payload round-trips through its own encoder and decoder on both targets.
wire-test:
	cd wire && gleam test
	cd wire && gleam test --target javascript

# Rebuilds test/vectors.gleam from the reference py-fsrs package. A diff here
# means upstream FSRS changed; read it before committing.
fsrs-vectors:
	cd fsrs && uv run --with fsrs python tools/gen_vectors.py
	cd fsrs && gleam format test/vectors.gleam

# The app's unit tests: its decoders against captured server responses (so a
# change to the API's shape fails here rather than as a blank screen), plus the
# pure modules -- guest store, queue, keys, walk and the update handlers.
app-test:
	gleam test --target javascript

# The terminal app (tui/, etui on Node 22+): the same catalogue, scheduler
# and tmux keys, on the desktop or in Termux. GLEAMDRILL_API points it at a
# local backend, e.g. http://127.0.0.1:1637.
# The coach daemon is built first when its shipment is missing: the TUI runs
# coachd/build/erlang-shipment/entrypoint.sh (GLEAMDRILL_COACHD=0 keeps it off).
tui:
	@if [ -d coachd ] && [ ! -x coachd/build/erlang-shipment/entrypoint.sh ]; then \
		cd coachd && gleam export erlang-shipment; \
	fi
	cd tui && gleam run

# Its own logic: keys, the prefix and command line, run reports, the guest file.
tui-test:
	cd tui && gleam test

# Every drill's reference solution through the terminal's local runners
# (python3, Node, gleam, ruby), then every starter stub, which must fail. Minutes.
tui-runners:
	cd tui && for lang in python typescript gleam ruby; do \
		gleam run -m runners_check -- $$lang && \
		gleam run -m runners_check -- $$lang 1000 starters || exit 1; \
	done

# The coach daemon (coachd/, Erlang): one waggle run per concept, the
# understanding score and help level, spoken to over JSON lines. The TUI
# spawns coachd/build/erlang-shipment/entrypoint.sh run, which this builds.
# Its tests: cd coachd && gleam test; by hand against the shipment:
# coachd/test/roundtrip.sh. See docs/prd/coachd.md.
coachd:
	cd coachd && gleam export erlang-shipment

# Recaptures those responses from a running backend. Run after changing
# anything the API returns.
api-fixtures:
	./test/capture-fixtures.sh

# Serves the committed dist/ for the browser suites. Port 4173 on purpose:
# :1234 belongs to `make dev`, and the two running at once is how e2e testing
# once broke `make dev` with Eaddrinuse.
serve-dist:
	python3 tools/serve_dist.py dist

# The whole stack -- Caddy, the backend (Go and Elixir inside), Postgres --
# on http://localhost:8080, behind one origin: the same three images Railway
# runs. Needs SECRET_KEY_BASE in .env (see .env.example); GLEAMDRILL_PORT there
# moves it off 8080. Serves the committed dist/, like production: `make build`
# first when the frontend has changed. Docker when its daemon answers, else
# Podman; COMPOSE="podman compose" forces it.
COMPOSE ?= $(shell docker info >/dev/null 2>&1 && echo "docker compose" || echo "podman compose")

run:
	$(COMPOSE) up -d --build
	@echo "GleamDrill: http://localhost:$$(sed -n 's/^GLEAMDRILL_PORT=//p' .env 2>/dev/null | grep . || echo 8080)"

up: run

down:
	$(COMPOSE) down

logs:
	$(COMPOSE) logs -f

# Drops the database volume too. Everything stored locally is lost.
down-clean:
	$(COMPOSE) down --volumes

# Drives a real browser against a built app and a running backend. Checks the
# things only a browser can: the grading rule in the DOM, a session surviving a
# reload, a review reaching the database. Needs chromium on PATH (or set
# CHROMIUM), the backend on :1637, and dist/ served on :4173 (make serve-dist).
e2e:
	bun test/browser/flow.mjs
	bun test/browser/grading.mjs
	bun test/browser/guest.mjs
	bun test/browser/board.mjs
	bun test/browser/offline.mjs

# Walks every route and every user-initiated message, photographing each state.
# Broader and slower than $(MAKE) e2e: it is what catches screens no
# task-shaped test visits, and its screenshots are the only check on layout.
# Set SHOTS to choose where the images land.
# The report (test/browser/report.mjs) is always built, even after a failing
# tour: a red report is the thing worth looking at. Open $SHOTS/index.html.
SHOTS ?= /tmp/gleamdrill-tour
export SHOTS
# `build` first, always: the tour serves dist/, and a tour run against a stale
# bundle tests last hour's code while reading this hour's sources -- a failure
# mode that has already cost a day of chasing "bugs" the source did not have.
tour: build
	bun test/browser/tour.mjs; status=$$?; \
	bun test/browser/report.mjs; \
	exit $$status

# Re-render the report from the last tour's tour.json without rerunning it.
tour-report:
	bun test/browser/report.mjs

# The backend. Needs the environment from server/.env.example; `server-dev`
# reads server/.env if it exists.
server-dev: dev-api

server-test:
	cd server && gleam test

# Exercises the real HTTP surface against a server already running on $$BASE
# (default http://127.0.0.1:1637) — status codes, JSON shapes, the auth
# boundary. Things a unit test cannot reach.
server-smoke:
	cd server && ./test/smoke.sh

# Regenerates each server/src/**/sql.gleam from the .sql files beside it
# (Squirrel), typed against the database server/.env points at. That database
# must be up and migrated: after adding a migration, boot the server once
# first. Commit the result; CI runs `squirrel check` and fails on drift.
sql:
	@[ -f server/.env ] || { echo "server/.env missing — copy server/.env.example and fill it in"; exit 1; }
	cd server && set -a && . ./.env; set +a; gleam run -m squirrel

# The Gleam and Brython versions are pinned in eight places that must agree.
# The Makefile's own variables are the source of truth; this asserts the rest.
check-versions:
	./tools/check-versions.sh

# Asks Jev (TypeSafe's System One model) the same rubric about every first-party
# Gleam file, then ranks what is worth improving. Needs network and a key:
# export TYPESAFE_API_KEY, see https://typesafe.ai. Deliberately out of `verify`
# — it costs money and its output is a reading list, not a pass/fail.
# Answers are cached under build/jev_audit by content hash, so a re-run only
# pays for files that changed.
AUDIT_TOP ?= 20
audit:
	tools/jev_audit.py fetch
	tools/jev_audit.py report --top $(AUDIT_TOP)

# Every package, including the generated content that `make content` formats.
check-format:
	gleam format --check src test
	cd server && gleam format --check src test
	cd fsrs && gleam format --check src test
	cd wire && gleam format --check src test
	cd drills && gleam format --check src

# The workers are separate JS entry points: their Gleam logic is compiled,
# then bundled (with the FFI graph) into single files the bootstraps load.
# The Gleam worker is an ES module; the Python worker must be an IIFE because
# it runs in a classic worker (Brython requires importScripts).
worker:
	gleam build --target javascript
	bun build build/dev/javascript/gleamdrill/gleamdrill/runner/worker.mjs \
		--format=esm --minify --outfile=assets/worker-main.js
	printf 'import { main } from "./gleamdrill/runner/py_worker.mjs";\nmain();\n' \
		> build/dev/javascript/gleamdrill/py-worker-entry.mjs
	bun build build/dev/javascript/gleamdrill/py-worker-entry.mjs \
		--format=iife --minify --outfile=assets/python-worker-main.js
	bun build build/dev/javascript/gleamdrill/gleamdrill/runner/ts_worker.mjs \
		--format=esm --minify --outfile=assets/ts-worker-main.js

# Downloads the browser build of the Gleam compiler and assembles everything the
# in-browser runner needs: the wasm compiler itself, the stdlib SOURCE (written into
# the compiler's virtual filesystem at runtime) and the CLI-precompiled stdlib JS +
# FFI + prelude (fetched as real modules by the code we execute).
#
# The directory is version-stamped rather than query-string cache-busted: the wasm
# is located with new URL('...wasm', import.meta.url), which discards any query.
vendor: $(RUNTIME_DIR)/gleam_wasm_bg.wasm $(RUNTIME_DIR)/stdlib.js $(RUNTIME_DIR)/precompiled/gleam.mjs $(PY_RUNTIME_DIR)/brython.min.js

$(PY_RUNTIME_DIR)/brython.min.js: node_modules/brython/brython.min.js
	mkdir -p $(PY_RUNTIME_DIR)
	cp node_modules/brython/brython.min.js node_modules/brython/brython_stdlib.js $(PY_RUNTIME_DIR)/

node_modules/brython/brython.min.js:
	bun install

$(RUNTIME_DIR)/gleam_wasm_bg.wasm:
	mkdir -p $(RUNTIME_DIR)
	curl -sSfL $(TARBALL_URL) | tar -xz -C $(RUNTIME_DIR)
	rm -f $(RUNTIME_DIR)/.gitignore $(RUNTIME_DIR)/README.md $(RUNTIME_DIR)/package.json $(RUNTIME_DIR)/*.d.ts

# The stdlib SOURCE, keyed by module name: the wasm compiler has no dependency
# support, so the worker writes these into its virtual filesystem each session.
# The generator writes $(RUNTIME_DIR)/stdlib.js itself and pins the same version.
$(RUNTIME_DIR)/stdlib.js: build/packages/gleam_stdlib/src
	cd drills && gleam run -m bundle_stdlib

$(RUNTIME_DIR)/precompiled/gleam.mjs: build/dev/javascript/prelude.mjs
	mkdir -p $(RUNTIME_DIR)/precompiled
	cp build/dev/javascript/prelude.mjs $(RUNTIME_DIR)/precompiled/gleam.mjs
	cp build/packages/gleam_stdlib/src/gleam_stdlib.mjs $(RUNTIME_DIR)/precompiled/
	cp build/packages/gleam_stdlib/src/dict.mjs $(RUNTIME_DIR)/precompiled/
	cp -r build/dev/javascript/gleam_stdlib/gleam $(RUNTIME_DIR)/precompiled/

build/packages/gleam_stdlib/src build/dev/javascript/prelude.mjs:
	gleam build --target javascript

clean-vendor:
	rm -rf assets/gleam-runtime
