import { PGlite } from "@electric-sql/pglite";
import { WebSocketServer } from "ws";
import { readFileSync, readdirSync } from "node:fs";
import { createServer } from "node:http";

const db = new PGlite();
await db.exec(`
  create role authenticated; create role anon; create role service_role;
  create schema auth;
  create function auth.uid() returns uuid language sql as $$
    select current_setting('request.jwt.claim.sub', true)::uuid
  $$;
  create publication supabase_realtime;
  create schema realtime;
  create table realtime.messages(extension text);
  alter table realtime.messages enable row level security;
  grant usage on schema realtime to authenticated;
  grant select, insert on realtime.messages to authenticated;
  create function realtime.topic() returns text language sql as $$
    select current_setting('fixture.topic', true)
  $$;
  insert into realtime.messages values ('broadcast');
`);
const folder = "backend/supabase/migrations/";
for (const name of readdirSync(folder).filter((f) => f.endsWith(".sql")).sort()) {
  await db.exec(readFileSync(folder + name, "utf8"));
}
if (process.argv.includes("--test-sql")) {
  for (const name of ["team-spaces", "team-sharing", "team-profiles"]) {
    await db.exec(readFileSync(`backend/tests/${name}.sql`, "utf8"));
    console.log(`PASS ${name}.sql`);
  }
  await db.close();
  process.exit(0);
}
const uuid = /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const http = createServer(async (req, res) => {
  res.setHeader("content-type", "application/json");
  const user = req.headers.authorization?.replace(/^Bearer /, "");
  if (!uuid.test(user) || req.method !== "POST" || req.url !== "/rest/v1/rpc/lens_team_space") {
    res.writeHead(403).end("{}");
    return;
  }
  try {
    let body = "";
    for await (const chunk of req) {
      body += chunk;
      if (body.length > 65536) throw new Error("Fixture limit");
    }
    const { action, team, payload, expected_revision, release_number } = JSON.parse(body);
    const result = await db.transaction(async (tx) => {
      await tx.query("insert into public.lens_accounts(supabase_user_id) values($1) on conflict do nothing", [user]);
      await tx.exec("set local role authenticated");
      await tx.query("select set_config('request.jwt.claim.sub',$1,true)", [user]);
      const { rows } = await tx.query(
        "select public.lens_team_space($1,$2,$3::jsonb,$4,$5) as result",
        [action, team ?? null, JSON.stringify(payload), expected_revision ?? null, release_number ?? null],
      );
      return rows[0].result;
    });
    res.end(JSON.stringify(result));
    if (["save", "save_text", "publish", "grant", "revoke"].includes(action)) {
      for (const socket of ws.clients) {
        if (socket.team !== result.id) continue;
        const topic = "realtime:team-" + socket.team;
        if (!socket.subscribed) {
          socket.subscribed = true;
          socket.send(JSON.stringify({ event: "system", topic, payload: { extension: "postgres_changes", status: "ok" } }));
        } else {
          socket.send(JSON.stringify({ event: "postgres_changes", topic, payload: {} }));
        }
      }
    }
  } catch (error) {
    if (error.code === "PGRST") {
      const { status } = JSON.parse(error.detail);
      res.writeHead(status).end(error.message);
      return;
    }
    const status = error.code === "42501" ? 403 : error.code === "40001" ? 500 : 400;
    res.writeHead(status).end(JSON.stringify({ code: error.code, message: error.message }));
  }
});
const ws = new WebSocketServer({ server: http, path: "/realtime/v1/websocket", maxPayload: 4096 });
ws.on("connection", (socket) => {
  socket.on("message", async (data) => {
    try {
      const { event, payload, ref, topic } = JSON.parse(data);
      if (event === "broadcast") {
        if (!socket.topic || topic !== socket.topic || payload.event !== "caret") return socket.close();
        for (const peer of ws.clients) {
          if (peer !== socket && peer.topic === topic) peer.send(JSON.stringify({ event, topic, payload }));
        }
        return;
      }
      if (event === "phx_join" && payload.config.private === true) {
        if (!uuid.test(payload.access_token) || !topic.startsWith("realtime:lens-edit-")) return socket.close();
        await db.transaction(async (tx) => {
          await tx.exec("set local role authenticated");
          await tx.query("select set_config('request.jwt.claim.sub',$1,true),set_config('fixture.topic',$2,true)",
            [payload.access_token, topic.slice("realtime:".length)]);
          const { rows } = await tx.query("select 1 from realtime.messages limit 1");
          if (!rows.length) throw new Error("Read denied");
          await tx.exec("insert into realtime.messages values ('broadcast')");
        });
        socket.topic = topic;
      } else if (event === "phx_join") {
        const team = payload.config.postgres_changes[0].filter.split("eq.")[1];
        if (!uuid.test(team) || topic !== "realtime:team-" + team || !uuid.test(payload.access_token)) {
          socket.close();
          return;
        }
        socket.team = team;
      }
      socket.send(JSON.stringify({ event: "phx_reply", ref, topic, payload: { status: "ok" } }));
    } catch { socket.close(); }
  });
});
http.listen(0, "127.0.0.1", () => console.log(http.address().port));
