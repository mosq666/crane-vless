#!/bin/sh
# crane-vless entrypoint: generate configs from env, run Xray + Caddy.
#
# Caddy owns the public port: GET / (and any non-WS path) answers 200 so
# platform health probes pass; the WS path is reverse-proxied to Xray.
# Xray listens on 127.0.0.1:${XRAY_PORT} only. If either process exits,
# the container exits so the platform restarts it.
#
# Environment:
#   UUID         VLESS client UUID. When unset/empty, one is generated and
#                printed to the log (read it from the platform logs, then set
#                it explicitly so it survives restarts).
#   PORT         Public listen port (Caddy). Default: 8080.
#   WS_PATH      WebSocket path. Default: /tk-rail.
#   XRAY_PORT    Internal Xray listen port. Default: 10000.
#   XRAY_BIN     Xray binary path. Default: /usr/local/bin/xray.
#   CADDY_BIN    Caddy binary path. Default: /usr/local/bin/caddy.
#   XRAY_CONFIG  Generated Xray config path. Default: /etc/xray/config.json.
#   CADDYFILE    Generated Caddyfile path. Default: /etc/caddy/Caddyfile.
set -eu

XRAY_BIN="${XRAY_BIN:-/usr/local/bin/xray}"
CADDY_BIN="${CADDY_BIN:-/usr/local/bin/caddy}"
XRAY_CONFIG="${XRAY_CONFIG:-/etc/xray/config.json}"
CADDYFILE="${CADDYFILE:-/etc/caddy/Caddyfile}"

# Trim stray whitespace (platform UIs sometimes add it when pasting values).
PORT="$(printf '%s' "${PORT:-8080}" | tr -d ' \t\r\n')"
WS_PATH="$(printf '%s' "${WS_PATH:-/tk-rail}" | tr -d ' \t\r\n')"
XRAY_PORT="$(printf '%s' "${XRAY_PORT:-10000}" | tr -d ' \t\r\n')"
UUID="$(printf '%s' "${UUID:-}" | tr -d ' \t\r\n')"

# --- validate a port value: digits only, 1-65535 ---
validate_port() {
  case "$2" in
    ''|*[!0-9]*)
      echo "[entrypoint] ERROR: $1 must be a number, got: $2" >&2
      exit 1
      ;;
  esac
  if [ "$2" -lt 1 ] || [ "$2" -gt 65535 ]; then
    echo "[entrypoint] ERROR: $1 out of range (1-65535): $2" >&2
    exit 1
  fi
}
validate_port PORT "${PORT}"
validate_port XRAY_PORT "${XRAY_PORT}"
if [ "${PORT}" = "${XRAY_PORT}" ]; then
  echo "[entrypoint] ERROR: PORT and XRAY_PORT must differ (both ${PORT})" >&2
  exit 1
fi

# --- validate WS_PATH (leading slash, URL-safe chars only; keeps JSON/Caddyfile safe) ---
case "${WS_PATH}" in
  /*) ;;
  *)
    echo "[entrypoint] ERROR: WS_PATH must start with /, got: ${WS_PATH}" >&2
    exit 1
    ;;
esac
case "${WS_PATH}" in
  *[!A-Za-z0-9/_-]*)
    echo "[entrypoint] ERROR: WS_PATH contains unsupported characters: ${WS_PATH}" >&2
    exit 1
    ;;
esac

# --- resolve UUID ---
if [ -z "${UUID}" ]; then
  if [ -r /proc/sys/kernel/random/uuid ]; then
    UUID="$(cat /proc/sys/kernel/random/uuid)"
  elif command -v uuidgen >/dev/null 2>&1; then
    UUID="$(uuidgen | tr '[:upper:]' '[:lower:]')"
  elif command -v openssl >/dev/null 2>&1; then
    # Format 16 random bytes as a version-4 style UUID.
    HEX="$(openssl rand -hex 16)"
    UUID="$(printf '%s-%s-4%s-%s-%s' \
      "$(printf '%s' "${HEX}" | cut -c1-8)" \
      "$(printf '%s' "${HEX}" | cut -c9-12)" \
      "$(printf '%s' "${HEX}" | cut -c14-16)" \
      "$(printf '%s' "${HEX}" | cut -c17-20)" \
      "$(printf '%s' "${HEX}" | cut -c21-32)")"
  else
    echo "[entrypoint] ERROR: UUID is unset and no UUID generator is available" >&2
    exit 1
  fi
  echo "[entrypoint] UUID not set; generated UUID: ${UUID}"
  echo "[entrypoint] Set this value as the UUID environment variable to keep it stable across restarts."
else
  echo "[entrypoint] UUID provided via environment."
fi

# --- validate UUID format (8-4-4-4-12 hex; pure shell, busybox-safe) ---
case "${UUID}" in
  ????????-????-????-????-????????????) ;;
  *)
    echo "[entrypoint] ERROR: UUID has an invalid format (expected xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx)" >&2
    exit 1
    ;;
esac
case "${UUID}" in
  *[!0-9a-fA-F-]*)
    echo "[entrypoint] ERROR: UUID contains non-hex characters" >&2
    exit 1
    ;;
esac

# --- generate Xray config (internal port, loopback only) ---
mkdir -p "$(dirname "${XRAY_CONFIG}")" "$(dirname "${CADDYFILE}")"
mkdir -p "${XDG_DATA_HOME:-/tmp/caddy-data}" "${XDG_CONFIG_HOME:-/tmp/caddy-config}"

cat > "${XRAY_CONFIG}" <<EOF
{
  "log": {
    "loglevel": "warning"
  },
  "inbounds": [
    {
      "tag": "vless-ws-in",
      "listen": "127.0.0.1",
      "port": ${XRAY_PORT},
      "protocol": "vless",
      "settings": {
        "clients": [
          {
            "id": "${UUID}",
            "level": 0
          }
        ],
        "decryption": "none"
      },
      "streamSettings": {
        "network": "ws",
        "wsSettings": {
          "path": "${WS_PATH}"
        }
      }
    }
  ],
  "outbounds": [
    {
      "tag": "direct",
      "protocol": "freedom",
      "settings": {}
    }
  ]
}
EOF

# --- generate Caddyfile (public port; 200 on /, WS path proxied to Xray) ---
cat > "${CADDYFILE}" <<EOF
{
	auto_https off
	admin off
}

:${PORT} {
	@ws path ${WS_PATH}
	handle @ws {
		reverse_proxy 127.0.0.1:${XRAY_PORT}
	}
	handle {
		respond "OK" 200
	}
}
EOF

echo "[entrypoint] xray config written to ${XRAY_CONFIG} (listen 127.0.0.1:${XRAY_PORT}, ws path ${WS_PATH}, outbound freedom)"
echo "[entrypoint] caddyfile written to ${CADDYFILE} (public port ${PORT}, health 200 on /)"

# --- run both; container exits if either dies ---
"${XRAY_BIN}" run -c "${XRAY_CONFIG}" &
XRAY_PID=$!
echo "[entrypoint] xray started (pid ${XRAY_PID})"

"${CADDY_BIN}" run --config "${CADDYFILE}" --adapter caddyfile &
CADDY_PID=$!
echo "[entrypoint] caddy started (pid ${CADDY_PID})"

# Forward platform stop signals to both children for a clean shutdown.
# shellcheck disable=SC2064
trap "kill -TERM ${XRAY_PID} ${CADDY_PID} 2>/dev/null; wait; exit 0" TERM INT

while kill -0 "${XRAY_PID}" 2>/dev/null && kill -0 "${CADDY_PID}" 2>/dev/null; do
  sleep 1
done

echo "[entrypoint] ERROR: a child process exited; shutting down" >&2
kill -TERM "${XRAY_PID}" "${CADDY_PID}" 2>/dev/null || true
wait 2>/dev/null || true
exit 1
