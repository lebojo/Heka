import Foundation

enum ContainerProbeScript {
    static let beginMarker = "#HEKA-PROBE BEGIN"
    static let endMarker = "#HEKA-PROBE END"
    static let capturedVariables = ["HEKA_TERMINAL_ID", "HEKA_FLOATING_ID", "HEKA_LAUNCH_ID", "CLAUDE_CONFIG_DIR", "CODEX_HOME", "XDG_DATA_HOME", "OPENCODE_DB"]

    static let text = #"""
    {
    LC_ALL=C
    export LC_ALL
    unset CDPATH
    proc=${HEKA_PROBE_PROC:-/proc}
    interval=${HEKA_PROBE_INTERVAL:-1}
    tab=$(printf '\t')
    soh=$(printf '\001')
    stx=$(printf '\002')
    etx=$(printf '\003')
    nl='
    '
    clk=$(getconf CLK_TCK 2>/dev/null)
    case $clk in ''|*[!0-9]*) clk=100 ;; esac
    btime=0
    {
      while read -r key value rest; do
        if [ "$key" = btime ]; then btime=$value; break; fi
      done < "$proc/stat"
    } 2>/dev/null
    case $btime in ''|*[!0-9]*) btime=0 ;; esac
    exec 3<&0
    ( cat <&3 >/dev/null 2>&1; kill -TERM $$ 2>/dev/null ) &
    exec 3<&-

    esc() {
      case $1 in
      *\\*|*"$tab"*|*"$nl"*)
        out=$(printf '%s' "$1" | tr '\n\t' '\001\003' | sed -e 's/\\/\\\\/g' -e "s/$soh/\\\\n/g" -e "s/$etx/\\\\t/g") ;;
      *) out=$1 ;;
      esac
    }

    arguments() {
      args=$(tr '\000\n\t' '\002\001\003' 2>/dev/null < "$1/cmdline" | sed -e 's/\\/\\\\/g' -e "s/$soh/\\\\n/g" -e "s/$etx/\\\\t/g" -e "s/$stx/$tab/g")
    }

    variables() {
      envs=
      while IFS= read -r entry; do
        case $entry in
        HEKA_TERMINAL_ID=*|HEKA_FLOATING_ID=*|HEKA_LAUNCH_ID=*|CLAUDE_CONFIG_DIR=*|CODEX_HOME=*|XDG_DATA_HOME=*|OPENCODE_DB=*)
          esc "${entry#*=}"
          envs="$envs${envs:+$nl}E$tab$pid$tab${entry%%=*}$tab$out" ;;
        esac
      done <<HEKA_ENVIRON
    $(tr '\000' '\n' 2>/dev/null < "$1/environ")
    HEKA_ENVIRON
    }

    files() {
      for f in "$1"/fd/*; do
        if [ -S "$f" ] || [ -p "$f" ] || [ -c "$f" ] || [ -d "$f" ]; then continue; fi
        target=$(readlink "$f" 2>/dev/null) || continue
        case $target in
        */rollout-*.jsonl|*/session-state/*|*/opencode*.db)
          esc "$target"
          printf 'F\t%s\t%s\n' "$pid" "$out" ;;
        esac
      done
    }

    seq=0
    known=
    while :; do
      seq=$((seq + 1))
      printf '#HEKA-PROBE BEGIN %s %s %s\n' "$seq" "$btime" "$clk"
      for d in "$proc"/[0-9]*; do
        pid=${d##*/}
        case $pid in ''|*[!0-9]*) continue ;; esac
        [ "$pid" = "$$" ] && continue
        line=
        { IFS= read -r line < "$d/stat"; } 2>/dev/null || [ -n "$line" ] || continue
        rest=${line##*) }
        [ "$rest" = "$line" ] && continue
        head=${line%) *}
        comm=${head#*(}
        set -f
        set -- $rest
        set +f
        [ $# -ge 20 ] || continue
        ppid=$2 pgid=$3 tty=$5 tpgid=$6 start=${20}
        if [ "$pid" = 2 ] || [ "$ppid" = 2 ] || [ "$ppid" = "$$" ]; then continue; fi
        eval "cached=\${ck_$pid-}"
        if [ "$cached" = "$start:$comm" ]; then
          eval "args=\${ca_$pid}"
          eval "envs=\${ce_$pid}"
        else
          [ -z "$cached" ] && known="$known $pid"
          arguments "$d"
          variables "$d"
          eval "ck_$pid=\$start:\$comm"
          eval "ca_$pid=\$args"
          eval "ce_$pid=\$envs"
        fi
        eval "cs_$pid=\$seq"
        cwd=
        if cd -P "$d/cwd" 2>/dev/null; then
          cwd=$PWD
          cd /
        fi
        esc "$cwd"
        cwd=$out
        esc "$comm"
        printf 'P\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$pid" "$ppid" "$pgid" "$tpgid" "$start" "$tty" "$out" "$cwd"
        [ -n "$args" ] && printf 'A\t%s\t%s\n' "$pid" "$args"
        [ -n "$envs" ] && printf '%s\n' "$envs"
        case $args in *codex*|*copilot*|*opencode*) files "$d" ;; esac
      done
      printf '#HEKA-PROBE END %s\n' "$seq"
      kept=
      for pid in $known; do
        eval "gen=\${cs_$pid-}"
        if [ "$gen" = "$seq" ]; then
          kept="$kept $pid"
        else
          unset "ck_$pid" "ca_$pid" "ce_$pid" "cs_$pid"
        fi
      done
      known=$kept
      sleep "$interval" 2>/dev/null || sleep 1
    done
    }

    """#
}
