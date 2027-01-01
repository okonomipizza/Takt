#!/bin/bash
set -eu
cd "$(dirname "$0")/../.."
dest="${PI_CODING_AGENT_DIR:-$HOME/.pi/agent}/extensions/takt"
mkdir -p "$(dirname "$dest")"
if ! mkdir "$dest"; then
  echo "Takt extension directory already exists. Move it aside before reinstalling." >&2
  exit 1
fi
mkdir "$dest/skills"
cp -R Skills/takt-reader Skills/takt-diagrams "$dest/skills/"
cp Companion/Pi/takt.ts "$dest/"
cp Companion/Pi/index.ts "$dest/"
