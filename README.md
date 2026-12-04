# crane-vless

Xray **VLESS + WebSocket** exit node in a small Alpine image, built for
deployment on Crane Cloud (Uganda) as a free exit node. Works on any Docker
host or container PaaS.

- Xray-core **v26.11.9** (pinned, SHA-256 verified against the official `.dgst` at build time)
- Caddy **v2.11.9** (pinned, SHA-512 verified against the official checksums at build time)
  fronts the public port: `GET /` answers `200` so platform health probes
  pass, the WS path is reverse-proxied to Xray
- Inbound: VLESS over WS, Xray on `127.0.0.1:10000`, WS path `/tk-rail`, `decryption: none`
- Public port: `8080` (Caddy); any non-WS path returns `200 OK`
- Outbound: `freedom` (direct egress from the host)
- Runs as non-root user `xray` (uid 10001); if Xray or Caddy exits, the
  container exits so the platform restarts it
- Architectures: `linux/amd64`, `linux/arm64`

## Environment variables

| Variable | Default | Description |
|---|---|---|
| `UUID` | *(generated)* | VLESS client UUID. When unset, the entrypoint generates one and prints it to the container log. Set it explicitly so it survives restarts. |
| `PORT` | `8080` | Public listen port (Caddy). |
| `WS_PATH` | `/tk-rail` | WebSocket path (must start with `/`). |
| `XRAY_PORT` | `10000` | Internal Xray listen port (loopback only). |
| `XRAY_BIN` | `/usr/local/bin/xray` | Xray binary path (testing override). |
| `CADDY_BIN` | `/usr/local/bin/caddy` | Caddy binary path (testing override). |
| `XRAY_CONFIG` | `/etc/xray/config.json` | Generated Xray config path (testing override). |
| `CADDYFILE` | `/etc/caddy/Caddyfile` | Generated Caddyfile path (testing override). |

## Run locally

```bash
docker build -t crane-vless .
docker run --rm -p 8080:8080 -e UUID="<your-uuid>" crane-vless
```

Without `UUID`, read the generated value from the log line
`[entrypoint] UUID not set; generated UUID: ...`, then restart with it set.

## Client (VLESS + WS, no TLS)

Point any Xray/sing-box/Shadowrocket/Clash client at the deployed host:

- address: `<host>`, port: `443` if behind the platform's HTTPS endpoint
  (TLS on, SNI = host), or `8080` for a direct plain-WS connection
- uuid: the `UUID` value above
- transport: `ws`, path: `/tk-rail`, host header: `<host>`
- encryption: `none`

Example Xray client outbound:

```json
{
  "protocol": "vless",
  "settings": {
    "vnext": [
      {
        "address": "<host>",
        "port": 443,
        "users": [{ "id": "<your-uuid>", "encryption": "none" }]
      }
    ]
  },
  "streamSettings": {
    "network": "ws",
    "security": "tls",
    "tlsSettings": { "serverName": "<host>" },
    "wsSettings": { "path": "/tk-rail", "headers": { "Host": "<host>" } }
  }
}
```

## Files

- `Dockerfile` — multi-stage build (download + verify Xray and Caddy, minimal runtime)
- `entrypoint.sh` — generates the Xray config and Caddyfile from env, supervises both processes
- `config.template.json` — reference copy of the generated Xray config (`${UUID}` placeholder)
- `.github/workflows/docker-publish.yml` — CI: build + push `mosq666/crane-vless` to Docker Hub (secrets `DOCKERHUB_USERNAME` / `DOCKERHUB_TOKEN`)

`uuid.txt` (local only, git-ignored) holds the generated deployment UUID and
is never copied into the image.
