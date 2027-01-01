# Takt Reader

A macOS companion for Codex, Pi, and other MCP clients that lets you read code, Git diffs, and diagrams side by side with your conversation, locally or over SSH.

## Build from source

You'll need macOS 26 or later, Xcode Command Line Tools with Swift 6, and Nix with `nixpkgs` available to `nix-build` and `nix-shell`.

```sh
git clone https://github.com/okonomipizza/Takt.git
cd Takt
bash Companion/build.sh
open ../TaktReader.app
```

The build creates `TaktReader.app` in the parent directory of the repository.
