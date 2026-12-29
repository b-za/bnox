# bnox-restore-write (v0.12.0, bnox D148 item 4; D073 point 3, D081 point
# 3, D152's shape): writes a restored folder or slot back, for the restore
# actor's reader. Run as root by bnox-restore-write@.service, one instance
# per connection on /run/bnox/restore-write/sock, which only that reader may
# open. Only while the restore switch is on, and only what the host granted
# for backups (bnox.nats.backup.state, .shared, .slots: restored on the same
# terms, D081 point 3).
#
#   write state <thing> <name>    then a tar of <name>/ on the same stream
#   write shared <folder>         then a tar of <folder>/
#   write slot <thing> <slot>     then a tar of the one file <slot>
#
# One status line answers: "ok" or "error <why>". The tar is unpacked
# beside the target; the target, if any, is kept as .<name>.before-restore-
# <time>, and the new copy is put in its place, owned as bnox owns it. A
# state folder is refused while any of its thing's units runs.
grants=$1
switch=$2

say() { printf '%s\n' "$1"; }
# a refusal reads what was sent and drops it, so the answer is not lost to
# a reset when the connection closes
refuse() { say "error $1"; echo "bnox-restore-write: refused: $1" >&2; timeout 120 cat >/dev/null || true; exit 0; }
tok() { [[ $1 =~ ^[A-Za-z0-9_][A-Za-z0-9_.@~-]*$ ]] && [[ $1 != *..* ]]; }
granted() { jq -e --arg k "$1" --arg v "$2" '(.[$k] // []) | index($v) != null' "$grants" >/dev/null; }

IFS= read -r -t 10 line || refuse "no request"
line=${line%$'\r'}
read -r -a w <<<"$line"
for x in "${w[@]}"; do tok "$x" || refuse "bad token"; done

until=$(cat "$switch" 2>/dev/null || echo 0)
[[ $until =~ ^[0-9]+$ ]] && [ "$until" -gt "$(date +%s)" ] || refuse "the restore switch is off (bnox-restore-switch on, as root)"

case "${w[0]:-} ${w[1]:-}" in
  "write state")
    [ "${#w[@]}" -eq 4 ] || refuse "usage: write state <thing> <name>"
    granted state "${w[2]}.${w[3]}" || refuse "state ${w[2]}.${w[3]} is not granted"
    t=${w[2]}
    active=$(systemctl list-units --plain --no-legend --state=active "$t-*.service" "podman-$t-*.service" "$t.service" 2>/dev/null | awk '{print $1}' | tr '\n' ' ')
    [ -z "$active" ] || refuse "stop $t first: $active"
    dir=/var/lib/$t/state; item=${w[3]}; owner="$t:$t"; kind=dir ;;
  "write shared")
    [ "${#w[@]}" -eq 3 ] || refuse "usage: write shared <folder>"
    granted shared "${w[2]}" || refuse "shared ${w[2]} is not granted"
    dir=/var/lib/bnox/shared; item=${w[2]}; owner="root:bnox-shared-${w[2]}"; kind=shared ;;
  "write slot")
    [ "${#w[@]}" -eq 4 ] || refuse "usage: write slot <thing> <slot>"
    granted slots "${w[2]}/${w[3]}" || refuse "slot ${w[2]}/${w[3]} is not granted"
    dir=/var/lib/bnox/secrets/${w[2]}; item=${w[3]}; owner="root:root"; kind=slot ;;
  *) refuse "unknown request" ;;
esac

[ -d "$dir" ] || refuse "$dir does not exist"
now=$(date -u +%Y%m%dT%H%M%SZ)
tmp=$(mktemp -d "$dir/.$item.restore-XXXXXX")
trap 'rm -rf "$tmp"' EXIT
# owners and modes are bnox's, not the archive's; nothing outside $tmp
tar --no-same-owner --no-same-permissions --no-overwrite-dir -C "$tmp" -xf - || refuse "the tar stream could not be unpacked"
[ -e "$tmp/$item" ] || refuse "the tar stream holds no $item"
[ "$(find "$tmp" -mindepth 1 -maxdepth 1 | wc -l)" -eq 1 ] || refuse "the tar stream holds more than $item"
if [ "$kind" = slot ]; then
  [ -f "$tmp/$item" ] && [ ! -L "$tmp/$item" ] || refuse "$item is not a plain file"
  chown "$owner" "$tmp/$item"; chmod 0600 "$tmp/$item"
else
  [ -d "$tmp/$item" ] && [ ! -L "$tmp/$item" ] || refuse "$item is not a folder"
  chown -R --no-dereference "$owner" "$tmp/$item"
  if [ "$kind" = shared ]; then chmod -R u+rwX,g+rwX,o-rwx "$tmp/$item"; find "$tmp/$item" -type d -exec chmod g+s {} +
  else chmod -R u+rwX,go-rwx "$tmp/$item"; fi
fi
if [ -e "$dir/$item" ]; then mv "$dir/$item" "$dir/.$item.before-restore-$now"; fi
mv "$tmp/$item" "$dir/$item"
say ok
echo "bnox-restore-write: wrote $dir/$item (the old copy, if any, is $dir/.$item.before-restore-$now)" >&2
