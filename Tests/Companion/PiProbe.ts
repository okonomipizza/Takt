// Loaded by an isolated, offline Pi process; exercise the same handlers as a model.
import register from "./takt";
import { writeFileSync } from "node:fs";
import assert from "node:assert/strict";

export default function probe(pi:any) {
  const tools = new Map();
  register({
    registerTool(tool:any) { tools.set(tool.name,tool); pi.registerTool(tool); },
    registerCommand(...args:any[]) { pi.registerCommand(...args); }
  } as any);
  pi.on("session_start",async (_:unknown,ctx:any) => {
    try {
      assert.equal(tools.size,7);
      const run = async (name:string,args={}) =>
        (await tools.get("takt_"+name).execute("fixture",args,undefined,undefined,ctx)).details;
      const first = await run("open_view");
      assert.equal(first.count,0);
      assert.equal((await run("show_code",{path:"sample.go",line:2})).path,"sample.go");
      assert.equal((await run("get_view_state")).tab,1);
      await assert.rejects(run("get_selection"));
      await assert.rejects(run("show_code",{path:"../outside"}));
      assert.equal((await run("show_diff",{path:"sample.go"})).tab,2);
      const diagram = JSON.stringify({schemaVersion:1,type:"artifact",format:"diagram",id:"probe",
        pattern:"calls",title:"Pi test",content:{nodes:[{id:"one",label:"Next",file:"sample.go",line:2}],edges:[]}});
      const parent = (await run("show_diagram",{diagram})).diagramId;
      assert.ok(parent);
      assert.equal((await run("show_diagram",{diagram,parent})).count,2);
      if (process.env.TEST_GOPLS) {
        const r = await run("resolve_symbol",{path:"sample.go",line:2,column:6});
        assert.match(r.definition,/sample.go:2:6/);
      }
      writeFileSync(process.env.PROBE_RESULT!, "PASS");
    } catch (e) { writeFileSync(process.env.PROBE_RESULT!, String(e)); }
  });
}
