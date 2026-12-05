import Foundation

enum EnvironmentBootstrap {
    static let version = 1
    static let markerPath = "/etc/heka-bootstrap"
    static let scriptName = "heka-bootstrap"
    static let rootUser = "root"
    static let timeout: TimeInterval = 1_800
    static let markerTimeout: TimeInterval = 30
    static let markerCommand = ["/bin/sh", "-c", "cat \(markerPath) 2>/dev/null; exit 0"]

    static func exec(container: String, uid: UInt32 = getuid(), gid: UInt32 = getgid()) -> ContainerExec {
        ContainerExec(container: container, command: command(uid: uid, gid: gid), user: rootUser)
    }

    static func markerExec(container: String) -> ContainerExec {
        ContainerExec(container: container, command: markerCommand, user: rootUser)
    }

    static func command(uid: UInt32, gid: UInt32) -> [String] {
        ["/bin/sh", "-c", script, scriptName, String(uid), String(gid), String(version)]
    }

    static func needsBootstrap(marker: Data) -> Bool {
        let text = String(decoding: marker, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let installed = Int(text) else { return true }
        return installed < version
    }

    static let script = #"""
    set -u
    uid="${1:-}"
    gid="${2:-}"
    version="${3:-}"
    root="${HEKA_BOOTSTRAP_ROOT:-}"
    user=heka
    home=/home/heka

    fail() {
        printf 'heka-bootstrap: %s\n' "$*" >&2
        exit 1
    }

    is_number() {
        case "$1" in
            ''|*[!0-9]*) return 1 ;;
            *) return 0 ;;
        esac
    }

    have() {
        command -v "$1" >/dev/null 2>&1
    }

    has_certificates() {
        for bundle in /etc/ssl/certs/ca-certificates.crt /etc/pki/tls/certs/ca-bundle.crt /etc/ssl/cert.pem; do
            [ -s "$bundle" ] && return 0
        done
        return 1
    }

    missing_packages() {
        for tool in git bash curl less; do
            have "$tool" || printf '%s ' "$tool"
        done
        have ps || printf '%s ' procps
        has_certificates || printf '%s ' ca-certificates
    }

    dnf_names() {
        for package in "$@"; do
            case "$package" in
                procps) printf '%s\n' procps-ng ;;
                *) printf '%s\n' "$package" ;;
            esac
        done
    }

    install_packages() {
        if have apt-get; then
            DEBIAN_FRONTEND=noninteractive
            export DEBIAN_FRONTEND
            apt-get update -qq >/dev/null || return 1
            apt-get install -y -qq --no-install-recommends -o Dpkg::Use-Pty=0 "$@" >/dev/null || return 1
            apt-get clean
            rm -rf /var/lib/apt/lists/*
        elif have apk; then
            apk add --no-cache --quiet "$@" || return 1
        elif have dnf; then
            dnf install -y -q $(dnf_names "$@") >/dev/null || return 1
            dnf clean all >/dev/null 2>&1
        elif have microdnf; then
            microdnf install -y $(dnf_names "$@") >/dev/null || return 1
            microdnf clean all >/dev/null 2>&1
        else
            fail "this image has no supported package manager (apt-get, apk, dnf or microdnf) to install: $*. Choose an image that includes them."
        fi
        return 0
    }

    name_with_id() {
        while IFS=: read -r entry_name _ entry_id _; do
            if [ "$entry_id" = "$2" ]; then
                printf '%s\n' "$entry_name"
                return 0
            fi
        done < "$1"
        return 1
    }

    set_entry() {
        entry_file="$1"
        entry_key="$2"
        entry_line="$3"
        grep -qxF "$entry_line" "$entry_file" && return 0
        entry_temporary="$entry_file.heka-bootstrap.$$"
        grep -v "^$entry_key:" "$entry_file" > "$entry_temporary"
        printf '%s\n' "$entry_line" >> "$entry_temporary" || { rm -f "$entry_temporary"; return 1; }
        cat "$entry_temporary" > "$entry_file" || { rm -f "$entry_temporary"; return 1; }
        rm -f "$entry_temporary"
    }

    add_shadow_entry() {
        [ -f "$1" ] || return 0
        grep -q "^$2:" "$1" && return 0
        set_entry "$1" "$2" "$3"
    }

    is_number "$uid" || fail "invalid user ID: $uid"
    is_number "$gid" || fail "invalid group ID: $gid"
    is_number "$version" || fail "invalid version: $version"
    [ "$uid" -ne 0 ] || fail "the heka user can't be root"

    missing=$(missing_packages)
    if [ -n "$missing" ]; then
        install_packages $missing || fail "couldn't install: $missing(check the network connection, or choose an image that already includes them)"
        still_missing=$(missing_packages)
        [ -z "$still_missing" ] || fail "still missing after the installation: $still_missing"
    fi

    passwd_file="$root/etc/passwd"
    group_file="$root/etc/group"
    [ -f "$passwd_file" ] || fail "/etc/passwd is missing"
    [ -f "$group_file" ] || fail "/etc/group is missing"

    group_name=$(name_with_id "$group_file" "$gid") || {
        group_name=$user
        if grep -q "^$user:" "$group_file"; then
            group_name="$user$gid"
        fi
        set_entry "$group_file" "$group_name" "$group_name:x:$gid:" || fail "couldn't add the group $group_name"
        add_shadow_entry "$root/etc/gshadow" "$group_name" "$group_name:!::" || fail "couldn't update /etc/gshadow"
    }

    shell=$(command -v bash 2>/dev/null) || shell=/bin/sh
    set_entry "$passwd_file" "$user" "$user:x:$uid:$gid:Heka:$home:$shell" || fail "couldn't add the user $user"
    add_shadow_entry "$root/etc/shadow" "$user" "$user:!::0:99999:7:::" || fail "couldn't update /etc/shadow"

    mkdir -p "$root$home" || fail "couldn't create $home"

    mkdir -p "$root/etc/profile.d" || fail "couldn't create /etc/profile.d"
    cat > "$root/etc/profile.d/heka.sh" <<'PROFILE' || fail "couldn't write /etc/profile.d/heka.sh"
    case ":$PATH:" in
        *:/opt/heka/bin:*) ;;
        *) PATH="/opt/heka/bin:/home/heka/.local/bin:$PATH" ;;
    esac
    export PATH
    NPM_CONFIG_PREFIX=/home/heka/.local
    export NPM_CONFIG_PREFIX
    PROFILE

    gitconfig="$root$home/.gitconfig"
    if [ -L "$gitconfig" ] || { [ -e "$gitconfig" ] && [ ! -f "$gitconfig" ]; }; then
        rm -f "$gitconfig" 2>/dev/null || fail "couldn't replace $home/.gitconfig"
    fi
    if ! git config --file "$gitconfig" --get-all safe.directory >/dev/null 2>&1; then
        git config --file "$gitconfig" --add safe.directory '*' || fail "couldn't write $home/.gitconfig"
    fi
    chown -h "$uid:$gid" "$gitconfig" 2>/dev/null || printf 'heka-bootstrap: warning: %s still belongs to root\n' "$home/.gitconfig" >&2

    printf '%s\n' "$version" > "$root/etc/heka-bootstrap" || fail "couldn't write /etc/heka-bootstrap"
    printf 'heka-bootstrap: ready (version %s, user %s %s:%s, group %s)\n' "$version" "$user" "$uid" "$gid" "$group_name"
    """#
}
