# bnox-deploy <ssh-destination> <pins path in the host repo>
# Run in the host repo, at the commit to deploy (v0.3.2; bnox-bg D632). Pushes
# each pinned thing's tag to <dest>:/srv/<name> and this commit to
# <dest>:/srv/bnox-host.git, then asks the host to deploy what changed and
# prints its result. No sudo; the host never fetches from GitHub.
set -euo pipefail
if [ $# -ne 2 ]; then
  echo "usage: bnox-deploy <ssh-destination> <pins path in the host repo>" >&2
  exit 2
fi
dest=$1 pinsPath=$2
git diff --quiet HEAD -- "$pinsPath" || { echo "bnox-deploy: $pinsPath has uncommitted changes; commit first" >&2; exit 1; }
rev=$(git rev-parse HEAD)
pins=$(git show "HEAD:$pinsPath")
cache=${XDG_CACHE_HOME:-$HOME/.cache}/bnox-deploy
mkdir -p "$cache"
for name in $(echo "$pins" | jq -r '.things | keys[]'); do
  url=$(echo "$pins" | jq -r --arg n "$name" '.things[$n].url')
  tag=$(echo "$pins" | jq -r --arg n "$name" '.things[$n].tag')
  want=$(echo "$pins" | jq -r --arg n "$name" '.things[$n].rev')
  repo=$cache/$name.git
  [ -d "$repo" ] || git init -q --bare "$repo"
  git -C "$repo" fetch -q "${url#git+}" "refs/tags/$tag:refs/tags/$tag"
  got=$(git -C "$repo" rev-parse "refs/tags/$tag^{commit}")
  [ "$got" = "$want" ] || { echo "bnox-deploy: $name $tag is $got upstream, the pins file says $want" >&2; exit 1; }
  echo "push $name $tag"
  git -C "$repo" push -q "ssh://$dest/srv/$name" "refs/tags/$tag:refs/tags/$tag"
done
echo "push host repo $rev"
git push -q "ssh://$dest/srv/bnox-host.git" "+$rev:refs/heads/deploy"
# shellcheck disable=SC2029 # rev is expanded here on purpose
ssh "$dest" bnox-deploy-request "$rev"
