#!/usr/bin/env bash
# usage: changed-images.sh <revision>
# Prints the images, as JSON objects with attr and tag, whose derivation on
# either architecture differs from the one at the revision.
set -euo pipefail

derivations() {
  nix eval --json "$1#packages" --apply \
    'p: map (builtins.mapAttrs (_: package: package.drvPath)) [ p.x86_64-linux p.aarch64-linux ]'
}

new=$(derivations .)
old=$(derivations "git+file://$PWD?rev=$1")
jq -cn --argjson new "$new" --argjson old "$old" '
  [ $new[0] | keys[] | select(test("^agent-image(-|$)")) as $attr
    | select([$new[][$attr]] != [$old[][$attr]])
    | {attr: $attr, tag: ($attr | ltrimstr("agent-image") | ltrimstr("-") | if . == "" then "latest" else . end)} ]'
