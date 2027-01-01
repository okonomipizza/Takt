import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";
import { fileURLToPath } from "node:url";
import register from "./takt";

export default function extension(pi: ExtensionAPI) {
  register(pi);
  pi.on("resources_discover", async () => ({
    skillPaths:[fileURLToPath(new URL("./skills/", import.meta.url))],
  }));
}
