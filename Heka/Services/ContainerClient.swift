import Darwin
import Foundation

enum ContainerClient {
    static let version = 1

    private static let permissions: mode_t = 0o755

    static func install(in mailbox: URL) throws {
        let data = Data(script.utf8)
        let mailboxDescriptor = open(mailbox.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard mailboxDescriptor >= 0 else { throw failure() }
        defer { close(mailboxDescriptor) }
        let bin = try binDescriptor(in: mailboxDescriptor)
        defer { close(bin) }
        if isInstalled(data, in: bin) { return }
        let temporary = ".heka.\(UUID().uuidString).tmp"
        let descriptor = openat(bin, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, permissions)
        guard descriptor >= 0 else { throw failure() }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        do {
            guard fchmod(descriptor, permissions) == 0 else { throw failure() }
            try handle.write(contentsOf: data)
            try handle.close()
            guard renameat(bin, temporary, bin, "heka") == 0 else { throw failure() }
        } catch {
            unlinkat(bin, temporary, 0)
            throw error
        }
    }

    private static func binDescriptor(in mailbox: Int32) throws -> Int32 {
        if mkdirat(mailbox, "bin", permissions) != 0, errno != EEXIST { throw failure() }
        var info = stat()
        guard fstatat(mailbox, "bin", &info, AT_SYMLINK_NOFOLLOW) == 0 else { throw failure() }
        if info.st_mode & S_IFMT != S_IFDIR {
            guard unlinkat(mailbox, "bin", 0) == 0, mkdirat(mailbox, "bin", permissions) == 0 else { throw failure() }
        }
        let descriptor = openat(mailbox, "bin", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { throw failure() }
        fchmod(descriptor, permissions)
        return descriptor
    }

    private static func isInstalled(_ data: Data, in bin: Int32) -> Bool {
        let descriptor = openat(bin, "heka", O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { return false }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_mode & 0o7777 == permissions,
              info.st_size == data.count else { return false }
        return (try? handle.read(upToCount: data.count + 1)) == data
    }

    private static func failure() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }

    static let script = #"""
    #!/bin/sh
    instance=${HEKA_INSTANCE:-/opt/heka}

    fail() {
      printf '{"ok":false,"message":"%s"}\n' "$1"
      exit 1
    }

    jstr() {
      printf '%s.' "$1" | LC_ALL=C awk '
        BEGIN {
          for (i = 1; i < 32; i++) map[sprintf("%c", i)] = sprintf("\\u%04x", i)
          map[sprintf("%c", 8)] = "\\b"
          map[sprintf("%c", 9)] = "\\t"
          map[sprintf("%c", 12)] = "\\f"
          map[sprintf("%c", 13)] = "\\r"
          map["\\"] = "\\\\"
          map["\""] = "\\\""
        }
        {
          line = ""
          count = length($0)
          for (i = 1; i <= count; i++) {
            ch = substr($0, i, 1)
            line = line ((ch in map) ? map[ch] : ch)
          }
          out = out (NR > 1 ? "\\n" : "") line
        }
        END { printf "\"%s\"", substr(out, 1, length(out) - 1) }
      '
    }

    wants_stdin() {
      case "$1 $2" in
        "terminal send" | "agent create") ;;
        *) return 1 ;;
      esac
      shift 2
      for argument in "$@"; do
        case $argument in
          --) return 1 ;;
          --stdin) return 0 ;;
        esac
      done
      return 1
    }

    write_request() {
      printf '{"version":1,"argv":['
      separator=
      for argument in "$@"; do
        printf '%s' "$separator"
        jstr "$argument"
        separator=,
      done
      printf '],"directory":'
      jstr "$(pwd)"
      if [ -n "$HEKA_TERMINAL_ID" ]; then printf ',"terminalID":'; jstr "$HEKA_TERMINAL_ID"; fi
      if [ -n "$HEKA_PROJECT_ID" ]; then printf ',"projectID":'; jstr "$HEKA_PROJECT_ID"; fi
      if [ -n "$HEKA_WORKTREE_ID" ]; then printf ',"worktreeID":'; jstr "$HEKA_WORKTREE_ID"; fi
      if [ -n "$HEKA_FORMAT" ]; then printf ',"format":'; jstr "$HEKA_FORMAT"; fi
      if wants_stdin "$@"; then
        input=$(cat; printf .)
        printf ',"stdin":'
        jstr "${input%.}"
      fi
      printf '}'
    }

    new_id() {
      value=$(cat /proc/sys/kernel/random/uuid 2>/dev/null)
      case $value in
        ????????-????-????-????-????????????) ;;
        *)
          value=$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n' | awk '{ printf "%s-%s-%s-%s-%s", substr($0, 1, 8), substr($0, 9, 4), substr($0, 13, 4), substr($0, 17, 4), substr($0, 21, 12) }')
          ;;
      esac
      printf '%s' "$value" | tr 'a-f' 'A-F'
    }

    [ -d "$instance" ] || fail "Heka's mailbox is missing in this environment. Restart the environment from Heka, then try again."

    id=$(new_id)
    [ -n "$id" ] || fail "Couldn't generate a request identifier."
    base="$instance/$id"

    cleanup() {
      rm -f "$base.request.tmp" "$base.request" "$base.accepted" "$base.stdout" "$base.exit"
    }
    trap cleanup EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM HUP

    if ! write_request "$@" > "$base.request.tmp" 2>/dev/null || ! mv "$base.request.tmp" "$base.request" 2>/dev/null; then
      fail "Couldn't send the request to Heka: the mailbox isn't writable."
    fi

    started=$(date +%s)
    limit=${HEKA_CLIENT_ACCEPT_TIMEOUT:-20}
    waiting=1
    while [ ! -f "$base.exit" ]; do
      if [ -n "$waiting" ] && [ -f "$base.accepted" ]; then
        timeout=$(cat "$base.accepted" 2>/dev/null)
        case $timeout in
          ''|*[!0-9]*) ;;
          *) limit=$timeout; waiting=; started=$(date +%s) ;;
        esac
      fi
      [ -d "$instance" ] || fail "The mailbox disappeared before Heka responded."
      if [ $(( $(date +%s) - started )) -ge "$limit" ]; then
        if [ -n "$waiting" ]; then
          fail "Heka isn't responding. Open the Heka app on your Mac and check that this environment is running, then try again."
        fi
        fail "Heka didn't respond within $limit seconds. The operation may still be running; check heka list before trying again."
      fi
      sleep 0.2 2>/dev/null || sleep 1
    done

    status=$(cat "$base.exit" 2>/dev/null)
    case $status in
      ''|*[!0-9]*) status=1 ;;
    esac
    cat "$base.stdout" 2>/dev/null
    exit "$status"
    """#
}
