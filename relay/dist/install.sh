#!/bin/sh
# Installs heka-relay: curl -fsSL https://raw.githubusercontent.com/lebojo/Heka/main/relay/dist/install.sh | sh
# Options (after `sh -s --`): --version relay-vX.Y.Z, --port N, --no-service
set -eu

REPO="lebojo/Heka"
BIN_DIR="/usr/local/bin"
CONFIG_DIR="/etc/heka-relay"
UNIT="/etc/systemd/system/heka-relay.service"

say() { printf '%s\n' "$*"; }
fail() { printf 'heka-relay install: %s\n' "$*" >&2; exit 1; }

main() {
    version="${HEKA_RELAY_VERSION:-}"
    port=""
    service=1
    while [ $# -gt 0 ]; do
        case "$1" in
            --version) version="$2"; shift 2 ;;
            --port) port="$2"; shift 2 ;;
            --no-service) service=0; shift ;;
            *) fail "unknown option $1" ;;
        esac
    done
    case "$port" in *[!0-9]*) fail "invalid port $port" ;; esac

    command -v curl >/dev/null || fail "curl is required"
    command -v tar >/dev/null || fail "tar is required"

    sudo=""
    if [ "$(id -u)" -ne 0 ]; then
        command -v sudo >/dev/null || fail "run as root or install sudo"
        sudo="sudo"
    fi

    case "$(uname -s)-$(uname -m)" in
        Linux-x86_64|Linux-amd64) target="x86_64-unknown-linux-musl" ;;
        Linux-aarch64|Linux-arm64) target="aarch64-unknown-linux-musl" ;;
        Darwin-arm64) target="aarch64-apple-darwin" ;;
        Darwin-x86_64) target="x86_64-apple-darwin" ;;
        *) fail "unsupported system $(uname -s) $(uname -m)" ;;
    esac

    if [ -z "$version" ]; then
        version="$(curl -fsSL "https://api.github.com/repos/$REPO/releases?per_page=100" \
            | grep -o '"tag_name": *"relay-v[^"]*"' | head -n 1 | sed 's/.*"\(relay-v[^"]*\)"/\1/')"
        [ -n "$version" ] || fail "no heka-relay release found"
    fi

    archive="heka-relay-$target.tar.gz"
    url="https://github.com/$REPO/releases/download/$version/$archive"
    work="$(mktemp -d)"
    trap 'rm -rf "$work"' EXIT

    say "Downloading heka-relay $version ($target)…"
    curl -fsSL -o "$work/$archive" "$url" || fail "download failed: $url"
    curl -fsSL -o "$work/$archive.sha256" "$url.sha256" || fail "checksum download failed"
    expected="$(cut -d ' ' -f 1 < "$work/$archive.sha256")"
    if command -v sha256sum >/dev/null; then actual="$(sha256sum "$work/$archive" | cut -d ' ' -f 1)"
    else actual="$(shasum -a 256 "$work/$archive" | cut -d ' ' -f 1)"; fi
    [ "$expected" = "$actual" ] || fail "checksum mismatch for $archive"

    tar -xzf "$work/$archive" -C "$work"
    $sudo mkdir -p "$BIN_DIR"
    $sudo install -m 755 "$work/heka-relay" "$BIN_DIR/heka-relay"
    say "Installed $("$BIN_DIR/heka-relay" --version) to $BIN_DIR/heka-relay"

    if [ "$service" -eq 0 ] || [ "$(uname -s)" != "Linux" ] || ! command -v systemctl >/dev/null || [ ! -d /run/systemd/system ]; then
        say ""
        say "Start it with:"
        say "  HEKA_RELAY_PASSWORD=\"\$(heka-relay generate-password)\" heka-relay --listen 0.0.0.0:${port:-7443}"
        return
    fi

    $sudo mkdir -p "$CONFIG_DIR"
    $sudo chmod 700 "$CONFIG_DIR"
    if ! $sudo test -s "$CONFIG_DIR/password"; then
        "$BIN_DIR/heka-relay" generate-password | $sudo tee "$CONFIG_DIR/password" >/dev/null
        $sudo chmod 600 "$CONFIG_DIR/password"
    fi
    if [ -n "$port" ] || ! $sudo test -s "$CONFIG_DIR/env"; then
        printf 'HEKA_RELAY_LISTEN=0.0.0.0:%s\n' "${port:-7443}" | $sudo tee "$CONFIG_DIR/env" >/dev/null
    fi
    port="$($sudo sed -n 's/^HEKA_RELAY_LISTEN=.*:\([0-9]*\)$/\1/p' "$CONFIG_DIR/env")"
    port="${port:-7443}"

    curl -fsSL -o "$work/heka-relay.service" \
        "https://raw.githubusercontent.com/$REPO/$version/relay/dist/heka-relay.service" || fail "service download failed"
    systemd_version="$(systemctl --version | sed -n '1s/^systemd \([0-9]*\).*/\1/p')"
    if [ "${systemd_version:-0}" -lt 248 ]; then
        id heka-relay >/dev/null 2>&1 || $sudo useradd --system --no-create-home --shell /usr/sbin/nologin heka-relay
        $sudo chown heka-relay "$CONFIG_DIR/password"
        $sudo chmod 711 "$CONFIG_DIR"
        sed -e 's|--password-file %d/password|--password-file /etc/heka-relay/password|' \
            -e '/^LoadCredential=/d' -e 's/^DynamicUser=yes/User=heka-relay/' \
            "$work/heka-relay.service" > "$work/heka-relay.service.legacy"
        mv "$work/heka-relay.service.legacy" "$work/heka-relay.service"
    fi
    $sudo install -m 644 "$work/heka-relay.service" "$UNIT"
    $sudo systemctl daemon-reload
    $sudo systemctl enable heka-relay >/dev/null 2>&1
    $sudo systemctl restart heka-relay
    sleep 2
    if ! $sudo systemctl is-active --quiet heka-relay; then
        $sudo journalctl -u heka-relay -n 20 --no-pager >&2 || true
        fail "the heka-relay service didn't start, see the log above"
    fi

    address="$(curl -fsS4 --max-time 5 https://api.ipify.org 2>/dev/null || hostname)"
    say ""
    say "heka-relay is running (systemctl status heka-relay)."
    say ""
    say "  Relay:    $address:$port"
    say "  Password: $($sudo cat "$CONFIG_DIR/password")"
    say ""
    say "Enter both in Heka on your Mac and iPhone. Open TCP port $port in your firewall"
    say "(for example: ufw allow $port/tcp). New password: delete $CONFIG_DIR/password and run this script again."
}

main "$@"
