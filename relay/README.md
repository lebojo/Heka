# heka-relay

Lets the Heka iPhone app reach its Mac from anywhere, not only on the local network. Run it on any small server with a public IP address.

The relay only forwards bytes. Traffic between the iPhone and the Mac stays end-to-end encrypted with TLS and the Heka pairing code, which the relay never sees. The relay password only decides who may use the relay.

## Install

On a Linux server with systemd (x86_64 or arm64):

```sh
curl -fsSL https://raw.githubusercontent.com/lebojo/Heka/main/relay/dist/install.sh | sh
```

The script installs `/usr/local/bin/heka-relay`, generates a password in `/etc/heka-relay/password`, starts the `heka-relay` service on port 7443 and prints the address and password to enter in Heka. Open TCP port 7443 in the firewall. Run the script again to update.

Options go after `sh -s --`: `--port 8443`, `--version relay-v0.1.0`, `--no-service` (only install the binary).

With Docker:

```sh
docker build -t heka-relay relay
PASSWORD="$(openssl rand -hex 24)"; echo "Relay password: $PASSWORD"
docker run -d --restart unless-stopped -p 7443:7443 -e HEKA_RELAY_PASSWORD="$PASSWORD" heka-relay
```

## Configuration

| | Option | Environment |
|---|---|---|
| Listen address | `--listen 0.0.0.0:7443` | `HEKA_RELAY_LISTEN` |
| Password (16+ characters) | `--password-file PATH` | `HEKA_RELAY_PASSWORD` or `HEKA_RELAY_PASSWORD_FILE` |
| Connection limit | `--max-connections 1024` | |

`heka-relay generate-password` prints a random password. Logs go to stderr (`journalctl -u heka-relay`).

## Protocol

Every TCP connection starts with one line (at most 512 bytes, sent within 10 seconds):

```
<COMMAND> <id> <timestamp> <nonce> <signature>\n
```

- `timestamp`: Unix time in seconds, within 2 minutes of the relay's clock.
- `nonce`: 16 to 64 random hex characters, never reused.
- `signature`: lowercase hex of HMAC-SHA256, keyed with the relay password, of `heka-relay/1 <COMMAND> <id> <timestamp> <nonce>`.

A connection with a bad line is closed without a reply. After 20 failures within 10 minutes, an IP address is ignored for the next 10 minutes. Accepted sockets use TCP keepalive, so a phone that vanishes is dropped within about 30 seconds.

| Command | Sent by | `id` | Then |
|---|---|---|---|
| `HELLO` | Mac, control connection | Host ID (1–64 of `A-Z a-z 0-9 - _ .`) | The relay replies `OK\n`, then sends `OPEN <session>\n` for each iPhone connection and `PING\n` every 20 seconds. The Mac must send something (for example `PONG\n`) at least every 65 seconds. A new `HELLO` for the same host replaces the previous one. |
| `CONNECT` | iPhone | Host ID | Raw bytes (the TLS handshake) follow right after the line. The connection is closed if the host is offline or doesn't join within 10 seconds. |
| `JOIN` | Mac, data connection | Session from `OPEN` | The connection is spliced with the waiting iPhone connection. The Mac connects it to its own listener on `127.0.0.1`. |

## Development

```sh
cargo test
cargo clippy --all-targets -- -D warnings
```

Releases are built by `.github/workflows/relay.yml` when a `relay-vX.Y.Z` tag matching `Cargo.toml` is pushed. They are never marked as the latest release, which stays the Heka app.
