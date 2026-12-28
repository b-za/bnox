# bnox-backup-read (v0.12.0, bnox D152, D153; D070, D071, D081): the
# backup read helper. Run as root by bnox-backup-read@.service, one
# instance per connection on /run/bnox/backup-read/sock, which only the
# backup actor's reader may open. It reads one request line and answers
# with one status line ("ok" or "error <why>"), then, for a read, the
# folder or slot as a tar stream (numeric owners).
#
#   read state <thing> <name>    /var/lib/<thing>/state/<name>
#   read shared <folder>         /var/lib/bnox/shared/<folder>
#   read slot <thing> <slot>     /var/lib/bnox/secrets/<thing>/<slot>
#   stop <unit> <leaseSec>       stops a unit the host named; started again
#                                after the lease, or by "start"
#   start <unit>                 starts it now and drops the lease
#
# Only what the host granted (the JSON file in $1) is answered. Nothing
# here writes a thing's files.
grants=$1

say() { printf '%s\n' "$1"; }
refuse() { say "error $1"; echo "bnox-backup-read: refused: $1" >&2; exit 0; }
tok() { [[ $1 =~ ^[A-Za-z0-9_][A-Za-z0-9_.@~-]*$ ]] && [[ $1 != *..* ]]; }
granted() { jq -e --arg k "$1" --arg v "$2" '(.[$k] // []) | index($v) != null' "$grants" >/dev/null; }

IFS= read -r -t 10 line || refuse "no request"
line=${line%$'\r'}
read -r -a w <<<"$line"
for x in "${w[@]}"; do tok "$x" || refuse "bad token"; done

case "${w[0]:-} ${w[1]:-}" in
  "read state")
    [ "${#w[@]}" -eq 4 ] || refuse "usage: read state <thing> <name>"
    granted state "${w[2]}.${w[3]}" || refuse "state ${w[2]}.${w[3]} is not granted"
    dir=/var/lib/${w[2]}/state; item=${w[3]} ;;
  "read shared")
    [ "${#w[@]}" -eq 3 ] || refuse "usage: read shared <folder>"
    granted shared "${w[2]}" || refuse "shared ${w[2]} is not granted"
    dir=/var/lib/bnox/shared; item=${w[2]} ;;
  "read slot")
    [ "${#w[@]}" -eq 4 ] || refuse "usage: read slot <thing> <slot>"
    granted slots "${w[2]}/${w[3]}" || refuse "slot ${w[2]}/${w[3]} is not granted"
    dir=/var/lib/bnox/secrets/${w[2]}; item=${w[3]} ;;
  stop\ *)
    [ "${#w[@]}" -eq 3 ] && [[ ${w[2]} =~ ^[0-9]+$ ]] || refuse "usage: stop <unit> <leaseSec>"
    granted stop "${w[1]}" || refuse "unit ${w[1]} is not granted"
    max=$(jq -r '.stopLeaseMaxSec' "$grants")
    [ "${w[2]}" -ge 1 ] && [ "${w[2]}" -le "$max" ] || refuse "lease must be 1 to $max seconds"
    lease=bnox-backup-lease-${w[1]//[@.]/-}
    systemctl stop "$lease.timer" 2>/dev/null || true
    systemctl reset-failed "$lease.timer" "$lease.service" 2>/dev/null || true
    systemd-run --quiet --unit="$lease" --on-active="${w[2]}s" --timer-property=AccuracySec=1s \
      systemctl start "${w[1]}" || refuse "could not set the lease"
    systemctl stop "${w[1]}" || refuse "could not stop ${w[1]}"
    say ok; exit 0 ;;
  start\ *)
    [ "${#w[@]}" -eq 2 ] || refuse "usage: start <unit>"
    granted stop "${w[1]}" || refuse "unit ${w[1]} is not granted"
    lease=bnox-backup-lease-${w[1]//[@.]/-}
    systemctl stop "$lease.timer" 2>/dev/null || true
    systemctl start "${w[1]}" || refuse "could not start ${w[1]}"
    say ok; exit 0 ;;
  *) refuse "unknown request" ;;
esac

[ -e "$dir/$item" ] || refuse "$dir/$item does not exist"
say ok
# a live folder may change while it is read: tar says so on stderr (the
# journal) and exits 1; the stream is still complete. A thing that needs a
# still copy pauses first (D071, D153).
tar --numeric-owner --one-file-system -C "$dir" -cf - -- "$item" || [ $? -eq 1 ]
