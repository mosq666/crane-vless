# syntax=docker/dockerfile:1
# crane-vless: Xray VLESS + WebSocket exit node for Crane Cloud (or any Docker host).
# Listens on 8080 (override with PORT), WS path /tk-rail (override with WS_PATH),
# UUID via env UUID (auto-generated and printed to logs when unset).

# ---------- download stage ----------
FROM alpine:3.21 AS download

ARG XRAY_VERSION=v26.11.9
# BuildKit provides TARGETARCH (amd64 / arm64). Fall back to amd64 for plain `docker build`.
ARG TARGETARCH=amd64

# Pinned SHA-256 of the official release zips (cross-checked against the .dgst at build time).
ARG XRAY_SHA256_AMD64=b651f7e1d9966ee2c1b1ee1bf8b52c72771824d3065dce96bbc8bcc19ed95f82
ARG XRAY_SHA256_ARM64=64ed6858982a7f5eb85d88b811089063bd4f17561f4c8f44e0f1dc8e6f6430be

# Alpine package versions roll with the pinned base image; pinning apk
# versions would break rebuilds when the 3.21 repo updates.
# hadolint ignore=DL3018
RUN apk add --no-cache ca-certificates curl unzip \
 && case "${TARGETARCH}" in \
      amd64) XRAY_ZIP="Xray-linux-64.zip";       XRAY_SHA256="${XRAY_SHA256_AMD64}" ;; \
      arm64) XRAY_ZIP="Xray-linux-arm64-v8a.zip"; XRAY_SHA256="${XRAY_SHA256_ARM64}" ;; \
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
 && mkdir -p /tmp/xray /out \
 && unzip -o "/tmp/${XRAY_ZIP}" -d /tmp/xray \
 && cp /tmp/xray/xray /out/xray \
 && cp /tmp/xray/*.dat /out/ 2>/dev/null || true \
 && chmod +x /out/xray \
 && /out/xray version

# ---------- runtime stage ----------
FROM alpine:3.21

ARG XRAY_VERSION=v26.11.9

LABEL org.opencontainers.image.title="crane-vless" \
      org.opencontainers.image.description="Xray VLESS+WS exit node (port 8080, path /tk-rail)" \
      org.opencontainers.image.version="${XRAY_VERSION}" \
      org.opencontainers.image.source="https://github.com/XTLS/Xray-core"

# hadolint ignore=DL3018
RUN apk add --no-cache ca-certificates tzdata \
 && addgroup -S xray \
 && adduser -S -G xray -u 10001 xray \
 && mkdir -p /etc/xray \
 && chown -R xray:xray /etc/xray

# Binary and geo data live side by side so Xray finds its assets without extra env.
COPY --from=download /out/ /usr/local/bin/
COPY entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod +x /usr/local/bin/xray /usr/local/bin/entrypoint.sh

ENV PORT=8080 \
    WS_PATH=/tk-rail

EXPOSE 8080

USER xray

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
