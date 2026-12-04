# bnox-pin <pins.json> <thing> <url> <tag> [dir]
# Pins <thing> at <tag> in a host's pins file (v0.3.2; bnox-bg D631): resolves
# the tag's commit and content hash and writes them. <url> as Nix and git take
# it, e.g. git+ssh://git@github.com/b-za/bnox-gd.git; [dir] is the folder
# holding the thing's .bnox (default ".").
set -euo pipefail
if [ $# -lt 4 ]; then
  echo "usage: bnox-pin <pins.json> <thing> <url> <tag> [dir]" >&2
  exit 2
fi
file=$1 name=$2 url=$3 tag=$4 dir=${5:-.}
echo "$tag" | grep -Eq '^v[0-9]+\.[0-9]+\.[0-9]+(-rc\.[0-9]+)?$' || { echo "bnox-pin: tag must be vX.Y.Z or vX.Y.Z-rc.N, got $tag" >&2; exit 2; }
giturl=${url#git+}
rev=$(git ls-remote "$giturl" "refs/tags/$tag^{}" | awk '{print $1}')
[ -n "$rev" ] || rev=$(git ls-remote "$giturl" "refs/tags/$tag" | awk '{print $1}')
[ -n "$rev" ] || { echo "bnox-pin: no tag $tag at $giturl" >&2; exit 1; }
narHash=$(nix flake prefetch --json "$url?ref=refs/tags/$tag&rev=$rev" | jq -r .hash)
[ -f "$file" ] || echo '{"things":{}}' > "$file"
tmp=$(mktemp)
jq --arg n "$name" --arg url "$url" --arg tag "$tag" --arg rev "$rev" --arg h "$narHash" --arg dir "$dir" \
  '.things[$n] = {url: $url, tag: $tag, rev: $rev, narHash: $h, dir: $dir}' "$file" > "$tmp"
mv "$tmp" "$file"
echo "pinned $name at $tag ($rev) in $file"
