#!/usr/bin/env bash
fetch_source() {
 local name="$1" url="$2" ref="$3" dir=".sources/$1" commit
 if [[ -e "$dir" || -L "$dir" ]]; then
  [[ ! -L "$dir" && -d "$dir/.git" ]] || { echo "Invalid managed checkout: $name" >&2; return 1; }
  [[ "$(git -C "$dir" remote get-url origin)" == "$url" ]] || { echo "Repository URL mismatch: $name" >&2; return 1; }
  [[ -z "$(git -C "$dir" status --porcelain --untracked-files=all)" ]] || { echo "Managed checkout has local changes: $name" >&2; return 1; }
 else
  git init -q "$dir"
  git -C "$dir" remote add origin "$url"
 fi
 commit="$(fetch_commit "$dir" "$ref")"
 git -C "$dir" -c core.hooksPath=/dev/null checkout --detach "$commit"
 [[ "$(git -C "$dir" rev-parse HEAD)" == "$commit" ]]
 printf "%s=%s\n" "${name^^}_RESOLVED_COMMIT" "$commit" >> .deploy.lock/revisions
 echo "$name source verified at $commit"
}
