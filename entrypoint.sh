#!/bin/sh
# crane-vless entrypoint: generate the Xray config from env and exec Xray.
#
# Environment:
#   UUID         VLESS client UUID. When unset/empty, one is generated and
#                printed to the log (read it from the platform logs, then set
#                it explicitly so it survives restarts).
#   PORT         Listen port. Default: 8080.
#   WS_PATH      WebSocket path. Default: /tk-rail.
#   XRAY_BIN     Xray binary path. Default: /usr/local/bin/xray.
#   XRAY_CONFIG  Generated config path. Default: /etc/xray/config.json.
set -eu

XRAY_BIN="${XRAY_BIN:-/usr/local/bin/xray}"
XRAY_CONFIG="${XRAY_CONFIG:-/etc/xray/config.json}"
PORT="${PORT:-8080}"
WS_PATH="${WS_PATH:-/tk-rail}"

# --- validate PORT (digits only, 1-65535) ---
case "${PORT}" in
  ''|*[!0-9]*)
    echo "[entrypoint] ERROR: PORT must be a number, got: ${PORT}" >&2
    exit 1
    ;;
esac
if [ "${PORT}" -lt 1 ] || [ "${PORT}" -gt 65535 ]; then
  echo "[entrypoint] ERROR: PORT out of range (1-65535): ${PORT}" >&2
  exit 1
fi

# --- validate WS_PATH (leading slash, URL-safe chars only; keeps JSON safe) ---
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
if [ -z "${UUID:-}" ]; then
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

# --- generate config ---
CONFIG_DIR="$(dirname "${XRAY_CONFIG}")"
mkdir -p "${CONFIG_DIR}"

cat > "${XRAY_CONFIG}" <<EOF
{
  "log": {
    "loglevel": "warning"
  },
  "inbounds": [
    {
      "tag": "vless-ws-in",
      "listen": "0.0.0.0",
      "port": ${PORT},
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

echo "[entrypoint] config written to ${XRAY_CONFIG} (listen 0.0.0.0:${PORT}, ws path ${WS_PATH}, outbound freedom)"
echo "[entrypoint] starting xray: ${XRAY_BIN} run -c ${XRAY_CONFIG}"

exec "${XRAY_BIN}" run -c "${XRAY_CONFIG}"
