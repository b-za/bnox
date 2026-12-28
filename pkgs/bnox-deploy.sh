# bnox-deploy <ssh-destination> <pins path in the host repo>
# Run in the host repo, at the commit to deploy (v0.3.2; bnox-bg D632). Pushes
# each pinned thing's tag to <dest>:/srv/<name> and this commit to
# <dest>:/srv/bnox-host.git, then asks the host to deploy what changed and
# prints its result. No sudo; the host never fetches from GitHub: since
# v0.8.2 (D067) each pinned commit's flake inputs are copied to its store.
set -euo pipefail
if [ $# -ne 2 ]; then
  echo "usage: bnox-deploy <ssh-destination> <pins path in the host repo>" >&2
  exit 2
fi
dest=$1 pinsPath=$2
# v0.11.2 (D147): keep-alives on every SSH connection, not only the deploy
# request: the pushes and the copy of flake inputs (ssh-ng) too; a quiet
# stretch must not let a connection drop (bghub, 2026-12-27)
keep="-o ServerAliveInterval=30 -o ServerAliveCountMax=6"
export GIT_SSH_COMMAND="${GIT_SSH_COMMAND:-ssh} $keep"
export NIX_SSHOPTS="${NIX_SSHOPTS:+$NIX_SSHOPTS }$keep"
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
  # v0.8.2 (D067): the pinned commit's locked inputs, private ones included,
  # into the host's store; flake sources are content-addressed, so the daemon
  # takes them from a deployer who is not a trusted user
  echo "copy $name's inputs"
  nix --extra-experimental-features "nix-command flakes" flake archive \
    --to "ssh-ng://$dest" "git+file://$repo?ref=refs/tags/$tag&rev=$want" \
    || { echo "bnox-deploy: copying $name's flake inputs to $dest failed" >&2; exit 1; }
done
echo "push host repo $rev"
git push -q "ssh://$dest/srv/bnox-host.git" "+$rev:refs/heads/deploy"
# keep-alives: a quiet build must not let the session drop (b-za/bnox#9)
# shellcheck disable=SC2029 # rev is expanded here on purpose
ssh -o ServerAliveInterval=30 -o ServerAliveCountMax=6 "$dest" bnox-deploy-request "$rev"
