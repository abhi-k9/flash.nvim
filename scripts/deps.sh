# Sourced by scripts/test and scripts/docs. Export only the pinned Lua tree,
# so a checkout cannot register plugins or load a developer's local settings.
set -euo pipefail

install_lua() (
  set -e  # Bash can clear errexit inside a command substitution.
  local repo=$1 rev=$2 tree=$3 dest=$4
  local cache=".tests/$repo/$rev"
  if [[ ! -d "$cache" ]]; then
    if [[ ${LAZY_OFFLINE:-} == 1 || ${LAZY_OFFLINE:-} == true ]]; then
      echo "Missing $repo at $rev. Run once without LAZY_OFFLINE." >&2
      exit 1
    fi
    mkdir -p ".tests/$repo"
    local tmp
    tmp=$(mktemp -d ".tests/$repo/.install.XXXXXXXX")
    trap 'rm -rf -- "$tmp"' EXIT
    git init -q --bare "$tmp/repo"
    git -C "$tmp/repo" fetch -q --depth=1 --no-tags "https://github.com/$repo.git" "$rev"
    mkdir -p "$tmp/runtime/lua/$dest"
    git -C "$tmp/repo" archive "$rev:$tree" | tar -xf - -C "$tmp/runtime/lua/$dest"
    mv "$tmp/runtime" "$cache"
  fi
  printf '%s\n' "$cache"
)
