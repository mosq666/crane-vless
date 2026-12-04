# syntax=docker/dockerfile:1
# crane-vless: Xray VLESS + WebSocket exit node for Crane Cloud (or any Docker host).
# Caddy fronts the public port (default 8080, override with PORT): GET / answers
# 200 for platform health probes, the WS path (default /tk-rail, override with
# WS_PATH) is reverse-proxied to Xray on 127.0.0.1:10000. UUID via env UUID
# (auto-generated and printed to logs when unset).

# ---------- download stage ----------
FROM alpine:3.21 AS download

ARG XRAY_VERSION=v26.11.9
ARG CADDY_VERSION=v2.11.9
# BuildKit provides TARGETARCH (amd64 / arm64). Fall back to amd64 for plain `docker build`.
ARG TARGETARCH=amd64

# Pinned SHA-256 of the official release archives (cross-checked against the
# publishers' checksum files at build time).
ARG XRAY_SHA256_AMD64=b651f7e1d9966ee2c1b1ee1bf8b52c72771824d3065dce96bbc8bcc19ed95f82
ARG XRAY_SHA256_ARM64=64ed6858982a7f5eb85d88b811089063bd4f17561f4c8f44e0f1dc8e6f6430be
ARG CADDY_SHA256_AMD64=5b8cb7faf8726a2028ad96a66e54e6e81e8f361bc6175e5d22bbd997cc5177fb
ARG CADDY_SHA256_ARM64=5e377cff994fc9362a6fcf695c53f226cfca3a3ef85bd3a3687cf252d6310165

SHELL ["/bin/ash", "-o", "pipefail", "-c"]

# Alpine package versions roll with the pinned base image; pinning apk
# versions would break rebuilds when the 3.21 repo updates.
# hadolint ignore=DL3018
RUN apk add --no-cache ca-certificates curl unzip \
 && case "${TARGETARCH}" in \
      amd64) XRAY_ZIP="Xray-linux-64.zip";       XRAY_SHA256="${XRAY_SHA256_AMD64}"; \
             CADDY_TGZ="caddy_2.11.9_linux_amd64.tar.gz"; CADDY_SHA256="${CADDY_SHA256_AMD64}" ;; \
      arm64) XRAY_ZIP="Xray-linux-arm64-v8a.zip"; XRAY_SHA256="${XRAY_SHA256_ARM64}"; \
             CADDY_TGZ="caddy_2.11.9_linux_arm64.tar.gz"; CADDY_SHA256="${CADDY_SHA256_ARM64}" ;; \
      *) echo "unsupported TARGETARCH: ${TARGETARCH}" >&2; exit 1 ;; \
    esac \
 && curl -fsSL -o "/tmp/${XRAY_ZIP}" \
      "https://github.com/XTLS/Xray-core/releases/download/${XRAY_VERSION}/${XRAY_ZIP}" \
 && curl -fsSL -o "/tmp/${XRAY_ZIP}.dgst" \
      "https://github.com/XTLS/Xray-core/releases/download/${XRAY_VERSION}/${XRAY_ZIP}.dgst" \
 && DGST_SHA256="$(awk -F'= ' '/^SHA2-256=/{gsub(/[ \r]/, "", $2); print $2}' "/tmp/${XRAY_ZIP}.dgst")" \
 && test -n "${DGST_SHA256}" \
 && test "${DGST_SHA256}" = "${XRAY_SHA256}" \
 && printf '%s  %s\n' "${XRAY_SHA256}" "/tmp/${XRAY_ZIP}" > /tmp/SHA256SUMS \
 && sha256sum -c /tmp/SHA256SUMS \
 && curl -fsSL -o "/tmp/${CADDY_TGZ}" \
      "https://github.com/caddyserver/caddy/releases/download/${CADDY_VERSION}/${CADDY_TGZ}" \
 && curl -fsSL -o /tmp/caddy_checksums.txt \
      "https://github.com/caddyserver/caddy/releases/download/${CADDY_VERSION}/caddy_2.11.9_checksums.txt" \
 && OFFICIAL_SHA512="$(awk -v f="${CADDY_TGZ}" '$2 == f {print $1}' /tmp/caddy_checksums.txt)" \
 && test -n "${OFFICIAL_SHA512}" \
 && test "${OFFICIAL_SHA512}" = "$(sha512sum "/tmp/${CADDY_TGZ}" | awk '{print $1}')" \
 && printf '%s  %s\n' "${CADDY_SHA256}" "/tmp/${CADDY_TGZ}" > /tmp/CADDY_SHA256SUMS \
 && sha256sum -c /tmp/CADDY_SHA256SUMS \
 && mkdir -p /tmp/xray /tmp/caddy /out \
 && unzip -o "/tmp/${XRAY_ZIP}" -d /tmp/xray \
 && cp /tmp/xray/xray /out/xray \
 && cp /tmp/xray/*.dat /out/ 2>/dev/null || true \
 && tar -xzf "/tmp/${CADDY_TGZ}" -C /tmp/caddy caddy \
 && cp /tmp/caddy/caddy /out/caddy \
 && chmod +x /out/xray /out/caddy \
 && /out/xray version \
 && /out/caddy version

# ---------- runtime stage ----------
FROM alpine:3.21

ARG XRAY_VERSION=v26.11.9
ARG CADDY_VERSION=v2.11.9

LABEL org.opencontainers.image.title="crane-vless" \
      org.opencontainers.image.description="Xray VLESS+WS exit node behind Caddy (port 8080, path /tk-rail)" \
      org.opencontainers.image.version="${XRAY_VERSION}" \
      org.opencontainers.image.source="https://github.com/XTLS/Xray-core"

# hadolint ignore=DL3018
RUN apk add --no-cache ca-certificates tzdata \
 && addgroup -S xray \
 && adduser -S -G xray -u 10001 xray \
 && mkdir -p /etc/xray /etc/caddy \
 && chown -R xray:xray /etc/xray /etc/caddy

# Binaries and geo data live side by side so Xray finds its assets without extra env.
COPY --from=download /out/ /usr/local/bin/
COPY entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod +x /usr/local/bin/xray /usr/local/bin/caddy /usr/local/bin/entrypoint.sh

ENV PORT=8080 \
    WS_PATH=/tk-rail \
    XRAY_PORT=10000 \
    HOME=/tmp \
    XDG_DATA_HOME=/tmp/caddy-data \
    XDG_CONFIG_HOME=/tmp/caddy-config

EXPOSE 8080

USER xray

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
