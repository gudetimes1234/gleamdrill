# The two processes of deploy/fly.Dockerfile: Caddy on $PORT, the API behind
# it on loopback. Both read PORT, so each gets its own here.
#
# If either one exits, the other is stopped and the script exits non-zero, so
# Fly sees the machine fail and restarts it whole rather than leaving a front
# door with nothing behind it. On a stop signal both are stopped cleanly.
#
# POSIX sh (busybox ash): no `wait -n`, so a short poll watches the two.
set -u

API_PORT=1637

PORT="${PORT:-8080}" API_UPSTREAM="127.0.0.1:${API_PORT}" \
  caddy run --config /etc/caddy/Caddyfile --adapter caddyfile &
caddy=$!

# The shipment's script has no shebang, hence `sh` (see server/Dockerfile).
(cd /app && PORT="$API_PORT" BIND=127.0.0.1 exec sh ./entrypoint.sh run) &
api=$!

stop() {
  kill "$caddy" "$api" 2>/dev/null
  wait
}
trap 'stop; exit 0' TERM INT

while kill -0 "$caddy" 2>/dev/null && kill -0 "$api" 2>/dev/null; do
  sleep 1
done

echo "fly-start: a process exited; stopping the other" >&2
stop
exit 1
