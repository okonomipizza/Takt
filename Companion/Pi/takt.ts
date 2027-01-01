// Runs on the same machine as the workspace. No API provider or TCP relay.
import type { ExtensionAPI, ExtensionContext } from "@earendil-works/pi-coding-agent";
import { Type } from "typebox";
import { createHash } from "node:crypto";
import { createConnection } from "node:net";
import { homedir } from "node:os";
import { resolve, join } from "node:path";

const path = Type.String({ description: "Workspace-relative file path" });
const line = Type.Integer({ minimum: 1 });
const tools = {
  open_view: ["Restore this Pi session in Takt Reader", {}],
  get_view_state: ["Read the current Takt view for this session", {}],
  get_selection: ["Read explicitly shared line numbers and file revision, never source text", {}],
  show_code: ["Display source in Takt, optionally selecting inclusive 1-based lines", {
    path, line: Type.Optional(line), end: Type.Optional(line),
  }],
  show_diff: ["Display this file's Git diff against HEAD in Takt", { path }],
  show_diagram: ["Display a Takt diagram. Use the takt-diagrams skill. Supply parent UUID for revisions.", {
    diagram: Type.String({ description: "JSON string of a schemaVersion 1 diagram artifact" }),
    parent: Type.Optional(Type.String()),
  }],
  resolve_symbol: ["Find a Go definition using gopls, 1-based line and UTF-8 byte column", {
    path, line, column: line,
  }],
} as const;

type Action = keyof typeof tools;
type Args = Record<string, unknown>;

async function call(ctx: ExtensionContext, action: Action, args: Args, signal?: AbortSignal) {
  const id = ctx.sessionManager.getSessionId();
  if (!id) throw new Error("Pi session ID unavailable");
  const thread = "takt:pi:" + createHash("sha256").update(id).digest("hex");
  const root = resolve(process.env.TAKT_ROOT || ctx.cwd);
  const socket = process.env.TAKT_SOCKET || join(homedir(),process.platform === "darwin"
    ? "Library/Application Support/TaktReader/ipc/view.sock"
    : ".local/state/takt-reader/view.sock");
  const message = JSON.stringify({ canDefer:true, root, thread, action, args }) + "\n";
  if (Buffer.byteLength(message) > 1024 * 1024) throw new Error("Takt request too large");
  signal?.throwIfAborted();
  return new Promise<Args>((accept, reject) => {
    const client = createConnection(socket);
    const abort = () => client.destroy(new Error("Takt request cancelled"));
    signal?.addEventListener("abort",abort,{ once:true });
    client.on("close", () => signal?.removeEventListener("abort",abort));
    client.on("error",reject);
    client.setTimeout(20000, () => client.destroy(new Error("Takt timed out")));
    client.once("connect", () => client.write(message));
    client.setEncoding("utf8");
    let data = "";
    client.on("data", chunk => {
      data += chunk;
      if (data.length > 2 * 1024 * 1024) return client.destroy(new Error("Takt response too large"));
      if (!data.includes("\n")) return;
      try {
        const result = JSON.parse(data);
        if (result.error) throw new Error(result.error);
        accept(result);
      } catch (error) { reject(error); }
      client.destroy();
    });
    client.on("close", () => reject(new Error("Open the same workspace in Takt Reader")));
  });
}

export default function takt(pi: ExtensionAPI) {
  for (const action of Object.keys(tools) as Action[]) {
    const [description,fields] = tools[action];
    pi.registerTool({
      name:"takt_" + action, label:"Takt · " + action, description,
      parameters: Type.Object(fields,{ additionalProperties:false }),
      async execute(_id,args,signal,_update,ctx) {
        const details = await call(ctx,action,args,signal);
        return { content:[{ type:"text", text:JSON.stringify(details) }], details };
      },
    });
  }
  // Also usable offline without starting a model turn.
  pi.registerCommand("takt", {
    description:"/takt [relative/path[:line]] or /takt diff relative/path",
    async handler(raw,ctx) {
      const input = raw.trim();
      const diff = input.startsWith("diff ");
      const match = /^(.*):(\d+)$/.exec(input);
      try {
        const state = await call(ctx,!input ? "open_view" : diff ? "show_diff" : "show_code",
          !input ? {} : diff ? {path:input.slice(5)} : match ? {path:match[1],line:Number(match[2])} : {path:input});
        if (state.deferred) { ctx.ui.notify("Takt · Pending in Reader","info"); return; }
        ctx.ui.notify("Takt · " + (state.path || "Ready") + " · " + (state.tab === 2 ? "Diff" : "View"),"info");
      } catch (error) { ctx.ui.notify(String(error),"error"); }
    },
  });
}
