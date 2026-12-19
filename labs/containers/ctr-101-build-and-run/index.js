const http = require("node:http");

const port = Number(process.env.PORT) || 3000;
const build = process.env.GIT_SHA || "dev";

function handler(req, res) {
  res.writeHead(200, { "Content-Type": "text/plain" });
  res.end(`Hello from a container (build ${build})\n`);
}

if (require.main === module) {
  const server = http.createServer(handler);

  server.listen(port, "0.0.0.0", () => {
    console.log(`listening on 0.0.0.0:${port}`);
  });

  process.on("SIGTERM", () => {
    console.log("SIGTERM received, shutting down");
    server.close(() => process.exit(0));
  });
}

module.exports = { handler };
