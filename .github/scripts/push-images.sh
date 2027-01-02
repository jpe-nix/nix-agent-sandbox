#!/usr/bin/env bash
# usage: push-images.sh <arch>
# Publishes every loaded image of the agent-images build as <tag>-<arch>.
set -euo pipefail

repository=ghcr.io/jpe-nix/nix-agent-sandbox/agent
for image in result/*; do
  tag=${image##*/}
  docker tag "$repository:$tag" "$repository:$tag-$1"
  docker push "$repository:$tag-$1"
done
