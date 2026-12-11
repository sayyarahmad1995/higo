#!/usr/bin/env bash
# Resolve a remote branch, tag or exact commit without ambiguous DWIM lookup.
fetch_commit() {
 local dir="$1" ref="$2" remote_ref listing head tag commit
 if [[ "$ref" =~ ^[0-9a-fA-F]{40}$ ]]; then
  remote_ref="$ref"
 elif [[ "$ref" == refs/heads/* || "$ref" == refs/tags/* ]]; then
  git check-ref-format "$ref" || return 1
  remote_ref="$ref"
 else
  git check-ref-format "refs/heads/$ref" || return 1
  listing="$(GIT_TERMINAL_PROMPT=0 git -C "$dir" ls-remote --refs origin "refs/heads/$ref" "refs/tags/$ref")" || return 1
  head="$(awk -v ref="refs/heads/$ref" '$2==ref {print $2}' <<< "$listing")"
  tag="$(awk -v ref="refs/tags/$ref" '$2==ref {print $2}' <<< "$listing")"
  if [[ -n "$head" && -n "$tag" ]]; then
   echo "Ambiguous ref: use refs/heads/ or refs/tags/ explicitly." >&2
   return 1
  fi
  remote_ref="${head:-$tag}"
  [[ -n "$remote_ref" ]] || { echo "Remote reference not found." >&2; return 1; }
 fi
 GIT_TERMINAL_PROMPT=0 git -C "$dir" -c core.hooksPath=/dev/null fetch --no-tags origin "$remote_ref" >&2 || return 1
 commit="$(git -C "$dir" rev-parse --verify 'FETCH_HEAD^{commit}')" || return 1
 if [[ "$ref" =~ ^[0-9a-fA-F]{40}$ && "$commit" != "${ref,,}" ]]; then
  echo "Fetched commit does not match requested SHA." >&2; return 1
 fi
 printf '%s\n' "$commit"
}
