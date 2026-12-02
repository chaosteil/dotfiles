#!/usr/bin/env bash
set -euo pipefail

target=$1
dotfiles_hooks=$2
symposium_hooks=$3
state=$4
jq=$5

mkdir -p "$(dirname "$target")" "$(dirname "$state")"
existing=$target
if [[ ! -e $existing ]]; then
  existing=/dev/null
fi

previous=$state
if [[ ! -e $previous ]]; then
  previous=/dev/null
fi

temp=$(mktemp "$target.XXXXXX")
manifest=$(mktemp "$state.XXXXXX")
trap 'rm -f "$temp" "$manifest"' EXIT

# shellcheck disable=SC2016
"$jq" -e -n \
  --slurpfile dotfiles "$dotfiles_hooks" \
  --slurpfile symposium "$symposium_hooks" '
    {hooks: (reduce (($dotfiles[0].hooks, $symposium[0].hooks) | to_entries[]) as $event ({};
      .[$event.key] += $event.value
    ))}
  ' > "$manifest"

# Codex uses the group position in each hook trust key.
# Keep an empty group in the position of a removed group.
# shellcheck disable=SC2016
"$jq" -e -n \
  --slurpfile existing "$existing" \
  --slurpfile previous "$previous" \
  --slurpfile managed "$manifest" '
    ($existing[0] // {}) as $current
    | if ($current | type) != "object" or (($current.hooks // {}) | type) != "object"
      then error("Expected an object in the Codex hook file.")
      else $current
      end
    | reduce (($previous[0].hooks // {}) | to_entries[]) as $event (.;
        if (.hooks[$event.key] | type) != "array" then .
        else .hooks[$event.key] |= map(
          . as $group
          | if ($event.value | index($group)) != null
               and (($managed[0].hooks[$event.key] // []) | index($group)) == null
            then {hooks: []}
            else .
            end
        )
        end
      )
    | reduce ($managed[0].hooks | to_entries[]) as $event (.;
        reduce $event.value[] as $group (.;
          .hooks[$event.key] |= (
            if . == null then [$group]
            elif type != "array" then error("Expected an array of Codex hook groups.")
            elif index($group) == null then . + [$group]
            else .
            end
          )
        )
      )
  ' > "$temp"

if [[ -L $target ]] || ! cmp -s "$temp" "$target"; then
  mv -f "$temp" "$target"
fi

if ! cmp -s "$manifest" "$state"; then
  mv -f "$manifest" "$state"
fi
