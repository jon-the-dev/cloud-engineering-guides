const assert = require("node:assert");
const http = require("node:http");
const { test } = require("node:test");

const { handler } = require("./index.js");

test("responds 200 with a greeting", async () => {
  const server = http.createServer(handler).listen(0);
  const { port } = server.address();

  const res = await fetch(`http://127.0.0.1:${port}/`);
  const body = await res.text();
  server.close();

  assert.strictEqual(res.status, 200);
  assert.match(body, /^Hello from a container/);
});
