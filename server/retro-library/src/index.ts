import "dotenv/config";
import { serve } from "@hono/node-server";
import { Hono } from "hono";
import { cors } from "hono/cors";
import {
  bootstrapCatalog,
  registerRomRoutes,
  startRescanInterval,
} from "./rom-routes.js";
import { registerWebRoutes } from "./web-routes.js";
import { retroListenPort } from "./listen-port.js";

const app = new Hono();
app.use("*", cors({ origin: "*" }));
registerRomRoutes(app);
registerWebRoutes(app);

app.notFound((c) => c.json({ error: "not_found" }, 404));

const port = retroListenPort();

await bootstrapCatalog();
startRescanInterval();

console.log(`[retro-library] listening on :${port}`);
serve({ fetch: app.fetch, port, hostname: "0.0.0.0" });
