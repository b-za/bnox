# release <X.Y.Z[-rc.N]> [--contract N] [--build-on <ssh-dest>] [--notes <text>]
#
# Cuts a release of this repo (bnox-bg D618 point 2, D630 point 4): checks,
# then an annotated tag vX.Y.Z on the current commit, pushed with the branch.
# Written once in bnox (pkgs/bnox-release.sh) and copied into each thing repo
# as tools/scripts/release; change it in bnox, then copy again.
#
#   checks: a clean tree on the default branch, level with origin; sebig's
#   spec-validate and link-check; go vet and go test in every Go module;
#   every images.x86_64-linux.* output evaluates (and builds, with
#   --build-on <ssh-dest>, on that x86_64 host: the Mac cannot build them).
#   rules: tags are never moved or deleted; a fix is a new release. A release
#   is proven on a host before its final tag: pin vX.Y.Z-rc.N on the test
#   host first, then release vX.Y.Z on the same commit.
set -euo pipefail
die() { echo "release: $*" >&2; exit 1; }
[ $# -ge 1 ] || die "usage: release <X.Y.Z[-rc.N]> [--contract N] [--build-on <ssh-dest>] [--notes <text>]"
version=$1; shift
contract="" buildOn="" notes=""
while [ $# -gt 0 ]; do
  case "$1" in
    --contract) contract=$2; shift 2;;
    --build-on) buildOn=$2; shift 2;;
    --notes) notes=$2; shift 2;;
    *) die "unknown flag $1";;
  esac
done
case "$version" in
  [0-9]*.[0-9]*.[0-9]*) ;;
  *) die "version must be X.Y.Z or X.Y.Z-rc.N, got $version";;
esac
echo "$version" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+(-rc\.[0-9]+)?$' || die "version must be X.Y.Z or X.Y.Z-rc.N, got $version"
tag=v$version
root=$(git rev-parse --show-toplevel)
cd "$root"

# 1. the tree
[ -z "$(git status --porcelain)" ] || die "the tree is not clean"
branch=$(git rev-parse --abbrev-ref HEAD)
default=$(git symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null | sed 's|^origin/||' || true)
[ -n "$default" ] || default=main
[ "$branch" = "$default" ] || die "on $branch, not $default"
git fetch -q --tags origin
[ "$(git rev-parse HEAD)" = "$(git rev-parse "origin/$branch")" ] || die "$branch is not level with origin/$branch (push or pull first)"
git rev-parse -q --verify "refs/tags/$tag" >/dev/null && die "$tag exists already (tags are never moved)"
last=$(git tag -l 'v[0-9]*' | grep -Ev -- '-rc\.' | sort -V | tail -1 || true)
if [ -n "$last" ]; then
  newest=$(printf '%s\n%s\n' "${last#v}" "${version%%-rc.*}" | sort -V | tail -1)
  [ "$newest" = "${version%%-rc.*}" ] && [ "${last#v}" != "${version%%-rc.*}" ] || die "$tag is not above the last release $last"
fi

# 2. the notes
if [ -x .sebig/tools/scripts/spec-validate ]; then
  echo "== spec-validate"; .sebig/tools/scripts/spec-validate | tail -2
  echo "== link-check"; .sebig/tools/scripts/link-check | tail -1
fi

# 3. the code: the repo's own tools/scripts/release-test if it has one (e.g.
# tests that need a library only the image build has), else go vet and go test
# in every Go module
export BNOX_RELEASE_BUILD_ON="$buildOn"
if [ -x tools/scripts/release-test ]; then
  echo "== tools/scripts/release-test"
  tools/scripts/release-test
else
  while IFS= read -r mod; do
    d=$(dirname "$mod")
    echo "== go vet, go test: $d"
    (cd "$d" && go vet ./... && go test ./...)
  done < <(git ls-files '*go.mod' | grep -v '^reference/' || true)
fi

# 4. the images
if [ -f flake.nix ]; then
  imgs=$(nix eval --raw .#images.x86_64-linux --apply 'x: builtins.concatStringsSep " " (builtins.attrNames x)' 2>/dev/null || true)
  if [ -z "$imgs" ]; then
    # no image to check: fine for bnox itself or a thing whose every
    # component is host-install; a container component needs its image
    # (found by bnox-agent's release, 2026-12-05)
    containers=""
    for f in .bnox/*.nix; do
      [ -e "$f" ] || continue
      [ "$(basename "$f")" = thing.nix ] && continue
      grep -q 'host-install' "$f" || containers="$containers $(basename "$f" .nix)"
    done
    [ -z "$containers" ] || die "no images.x86_64-linux output, but container components:$containers"
    echo "== no images.x86_64-linux output (no container component): no image checked"
  fi
  for img in $imgs; do
    drv=$(nix eval --raw ".#images.x86_64-linux.$img.drvPath") || die "image $img does not evaluate"
    echo "== image $img: $drv"
    if [ -n "$buildOn" ]; then
      nix copy --derivation --to "ssh-ng://$buildOn" "$drv"
      # shellcheck disable=SC2029 # drv is expanded here on purpose
      ssh "$buildOn" nix build --no-link --print-out-paths "'$drv^out'" || die "image $img does not build on $buildOn"
    fi
  done
fi

# 5. the tag
msg="$tag"
[ -n "$contract" ] && msg="$msg — contract v$contract"
[ -n "$notes" ] && msg="$msg

$notes"
git tag -a "$tag" -m "$msg"
git push -q origin "$tag"
echo "released $tag at $(git rev-parse HEAD)"
