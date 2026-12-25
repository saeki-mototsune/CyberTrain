// The official MCP TypeScript SDK's client against a running CyberTrain
// app, in the handshakes the server speaks: 2026-07-28 (server/discover),
// 2025-11-25 and 2025-06-18 (initialize). In each it lists the tools, then
// lists, creates and updates a record, and checks what is refused.
// script/e2e.d/mcp_client.sh installs the SDK beside a copy of this file.
//
// usage: MCP_TOKEN=ctat_... node client.mjs URL PLAN
//
// PLAN is JSON:
//   collection  "articles": the resource, opened with `agent: true`
//   create      the arguments of one record; "{era}" in a value becomes the
//               revision, so that each handshake makes a record of its own
//   update      the arguments that change it
//   others      the other tools the app lists (optional)
//   refused     {tool, text}: one of them that a before_action keeps from
//               the token's user, and what the refusal says (optional)
//
// Prints a line per check; the first one that fails ends it with status 1.
import assert from "node:assert/strict";
import { Client, StreamableHTTPClientTransport } from "@modelcontextprotocol/client";

const url = new URL(process.argv[2]);
const plan = JSON.parse(process.argv[3]);
const name = (action) => `${plan.collection}_${action}`;

// The options that make the SDK open the connection in one revision only.
const HANDSHAKES = {
  "2026-07-28": { versionNegotiation: { mode: { pin: "2026-07-28" } } },
  "2025-11-25": { supportedProtocolVersions: ["2025-11-25"] },
  "2025-06-18": { supportedProtocolVersions: ["2025-06-18"] },
};

async function connected(revision, token) {
  const headers = token === "" ? {} : { Authorization: `Bearer ${token}` };
  const client = new Client({ name: "cybertrain-e2e", version: "1.0.0" }, HANDSHAKES[revision]);
  await client.connect(new StreamableHTTPClientTransport(url, { requestInit: { headers } }));
  return client;
}

const filled = (fields, revision) =>
  Object.fromEntries(Object.entries(fields).map(([key, value]) => [key, value.replaceAll("{era}", revision)]));
const textOf = (result) => result.content.map((block) => block.text).join("\n");

async function check(revision) {
  const passed = (what) => console.log(`${revision}: ${what}`);
  const client = await connected(revision, process.env.MCP_TOKEN);
  assert.equal(client.getNegotiatedProtocolVersion(), revision);
  passed("connected");

  const { tools } = await client.listTools();
  const names = tools.map((tool) => tool.name).sort();
  const open = ["list", "get", "create", "update"].map(name);
  assert.deepEqual(names, [...open, ...(plan.others ?? [])].sort());
  passed(`tools: ${names.join(" ")}`);
  for (const tool of tools) {
    const hints = ["readOnlyHint", "destructiveHint", "idempotentHint", "openWorldHint"];
    for (const hint of hints) assert.equal(typeof tool.annotations?.[hint], "boolean", `${tool.name} ${hint}`);
  }

  const call = (tool, args) => client.callTool({ name: tool, arguments: args });
  const succeed = async (tool, args) => {
    const result = await call(tool, args);
    assert.ok(!result.isError, `${tool}: ${textOf(result)}`);
    return result;
  };

  const before = textOf(await succeed(name("list"), {}));
  const wanted = filled(plan.create, revision);
  const made = (await succeed(name("create"), wanted)).structuredContent;
  assert.ok(Number.isInteger(made.id), JSON.stringify(made));
  for (const [key, value] of Object.entries(wanted)) assert.equal(made[key], value);
  passed(`${name("create")}: id ${made.id}`);

  const changes = filled(plan.update, revision);
  const changed = (await succeed(name("update"), { id: made.id, ...changes })).structuredContent;
  assert.equal(changed.id, made.id);
  for (const [key, value] of Object.entries(changes)) {
    assert.equal(changed[key], value);
    assert.ok(textOf(await succeed(name("get"), { id: made.id })).includes(value));
    assert.ok(!before.includes(value));
    assert.ok(textOf(await succeed(name("list"), {})).includes(value));
  }
  passed(`${name("update")}, then ${name("get")} and ${name("list")}: they show the change`);

  const unknown = await call(name("update"), { id: made.id, colour: "red" });
  assert.equal(unknown.isError, true);
  assert.match(textOf(unknown), /colour: is not an argument of this tool/);
  passed("an unknown argument is refused");

  await assert.rejects(call(name("delete"), { id: made.id }), { code: -32602 });
  await succeed(name("get"), { id: made.id });
  passed(`${name("delete")} does not exist`);

  if (plan.refused) {
    const { tool, text } = plan.refused;
    assert.ok(names.includes(tool));
    const refused = await call(tool, {});
    assert.equal(refused.isError, true);
    // An action that crashed is an error too, with another text.
    assert.equal(textOf(refused), text);
    passed(`${tool} is listed, and refused: ${text}`);
  }
  await client.close();

  for (const [what, token] of [["no token", ""], ["a made-up token", `ctat_${"1".repeat(32)}`]]) {
    await assert.rejects(connected(revision, token), (error) => {
      assert.match(`${error.status ?? ""} ${error.message}`, /401|Unauthorized/i);
      passed(`${what} is refused: ${error.name}: ${error.message}`);
      return true;
    });
  }
}

for (const revision of Object.keys(HANDSHAKES)) await check(revision);
