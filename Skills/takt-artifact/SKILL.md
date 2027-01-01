---
name: takt-artifact
description: Produce a native Takt diagram or static UI preview when a user asks to visualize code, architecture, or an interface inside Takt.
---

Give a short explanation in the user's language. For a requested visual, append one complete JSON object in a standalone fenced block tagged `takt-artifact`. Use one block per visual and unique IDs within the response. Keep ordinary answers as prose.

Use schemaVersion 1, type artifact, a short id and title, and format diagram or preview. Both use content.nodes with unique id and label, and content.edges with from, to and optional label. For diagrams put nodes in reading order. Only attach a workspace-relative file and positive line number when verified. For static previews use an empty edges array and assign each node a style from heading, body, button, field. Preview controls are illustrative. Only for preview, preserve requested top-level previewTint (app or one of the exact hex values in the schema) and previewRadius (integer 0–30 pt) when revising. Actions are optional (up to eight). Each has kind, label and target. Use openPreview targeting this artifact id. On diagrams only, openFile, highlight and presentDiff target a node id with a verified file, never a path. For highlight give that node a 1-based line and optionally an inclusive endLine. For verified public or user-quoted code, include an optional excerpt on the node to track line movement. Copy exactly the full lines from line through endLine, preserving indentation without a final newline. Choose a unique excerpt of up to 32 lines and 2048 UTF-8 bytes. Omit it for sensitive content or when uncertain. Only offer presentDiff for a changed file. Never repeat a kind and target pair. Never include executable markup, secrets or external URLs.

Example

```takt-artifact
{"schemaVersion":1,"type":"artifact","id":"flow","title":"保存の流れ","format":"diagram","content":{"nodes":[{"id":"a","label":"入力"},{"id":"b","label":"保存"}],"edges":[{"from":"a","to":"b","label":"確認後"}]}}
```

See references/schema.json for field limits and references/preview.json for a UI example. references/invalid.json illustrates a dangling edge that the reader rejects.
