# Takt for Pi

Open the project in Takt Reader, then start Pi at the same project root on the same machine as the files. For an SSH workspace, run Pi on the SSH host. The Mac viewer must stay connected to that workspace. No extra network listener is needed.

From a checkout on the machine running Pi, install the extension and both Takt skills once with `bash Companion/Pi/install.sh`. Restart Pi or run `/reload`. The installer creates `~/.pi/agent/extensions/takt` (or uses `PI_CODING_AGENT_DIR`) and refuses to replace an existing installation. Move that directory outside the extensions directory to disable it. For one run without installing skills, use `pi -e /absolute/path/to/Companion/Pi/takt.ts`.

Try these offline commands in Pi:

```text
/takt
/takt Server/companion.go:25
/takt diff Server/companion.go
```

The agent can use `takt_open_view`, `takt_show_code`, `takt_show_diff`, `takt_show_diagram`, `takt_get_view_state`, `takt_get_selection` and `takt_resolve_symbol`. The extension passes the current Pi session automatically. Each Pi session has its own diagram history. Select lines and enable sharing in Reader before asking about a selection. Only the range and revision metadata are returned, not the selected text.

Set `TAKT_ROOT` to the exact workspace root if Pi starts in another directory. Override `TAKT_SOCKET` for a nonstandard viewer socket. Defaults are `~/Library/Application Support/TaktReader/ipc/view.sock` on macOS and `~/.local/state/takt-reader/view.sock` on Linux. For a macOS SSH host using the Linux-style viewer command, set the latter explicitly. Use only trusted local sockets.
