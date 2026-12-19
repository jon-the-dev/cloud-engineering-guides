# CTR-101: Build and run an image

You package a small Node.js web server into a container image and run it on your own machine. The Dockerfile you write here is the one the next two labs scan, push and deploy, so it's built the way a production image should be: pinned base, tests in the build, small final stage, non-root user.

## Objectives

- Write a Dockerfile with a pinned base image and a multi-stage build
- Keep junk out of the image with a `.dockerignore`
- Run the container as a non-root user
- Publish a container port to your machine and prove the app answers
- Explain why a server inside a container has to listen on `0.0.0.0`

## Prerequisites

- [Prerequisites](../getting-started/prerequisites.md), with Docker installed and running (`docker version` shows a Server section)
- Code: [`labs/containers/ctr-101-build-and-run`](https://github.com/jon-the-dev/cloud-engineering-guides/tree/main/labs/containers/ctr-101-build-and-run)

You don't need Node.js on your machine. The tests and the server both run inside containers.

## Cost

$0.00. Everything runs locally.

## Steps

### 1. Start a project

CTR-102 tags images with the git commit they were built from, so make the directory a git repository now.

```bash
mkdir hello-container
cd hello-container
git init
```

### 2. Write the app

Create `index.js`:

```javascript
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
```

Two lines in there exist because of containers.

The server listens on `0.0.0.0`, not `127.0.0.1`. A container has its own network namespace, and `127.0.0.1` inside it means "this container only". Traffic that Docker forwards from your machine arrives on the container's other interface, so a server bound to loopback never sees it. The symptom is `curl: (52) Empty reply from server` or a connection reset, with the app's logs showing nothing wrong.

The `SIGTERM` handler is there because your process runs as PID 1 in the container, and the kernel doesn't apply default signal handling to PID 1. Without the handler, `docker stop` sends SIGTERM, nothing happens, and Docker kills the process ten seconds later. Every orchestrator stops containers the same way, so an app that ignores SIGTERM makes every deploy slower and drops in-flight requests.

### 3. Write a test

Create `index.test.js`. It uses the test runner built into Node, so there's nothing to install.

```javascript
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
```

### 4. Write a .dockerignore

`docker build` sends the whole directory to the builder before it reads the Dockerfile. A `.dockerignore` keeps things out of that upload, which makes builds faster and stops a stray `COPY . .` from baking your git history or a local `.env` file into an image.

Create `.dockerignore`:

```text
.git
.dockerignore
Dockerfile
node_modules
npm-debug.log
*.md
```

### 5. Write the Dockerfile

Create `Dockerfile`:

```dockerfile
ARG NODE_TAG=26.15.1-alpine3.24

FROM node:${NODE_TAG} AS build
WORKDIR /app
COPY index.js index.test.js ./
RUN node --test

FROM node:${NODE_TAG} AS runtime
ENV NODE_ENV=production
WORKDIR /app
COPY --from=build /app/index.js ./
ARG GIT_SHA=dev
ENV GIT_SHA=${GIT_SHA}
USER node
EXPOSE 3000
CMD ["node", "index.js"]
```

What each choice buys you:

1. The base image is pinned to an exact version, `26.15.1-alpine3.24`. That was the newest Node LTS release when this lab was written. `node:latest` means a different image every few weeks, so a build that passed on Monday can fail on Friday with no change on your side. With a pin, the base changes when you change it, in a commit someone can review. The tag is a build argument so CTR-102 can swap it without editing the file.
2. There are two stages. The `build` stage copies the source and the test and runs the test. If the test fails, the build fails and there's no image. The `runtime` stage starts again from a clean base and copies in `index.js` and nothing else. The test file never reaches the image you ship. This app is tiny, so the saving is tiny. In a real project the first stage holds compilers, dev dependencies and build caches, and leaving them behind is the difference between a 1 GB image and a 150 MB one.
3. `USER node` switches to an unprivileged user that the official Node image already contains. Without it your app runs as root, and a bug that lets an attacker run commands hands them root inside the container.
4. `GIT_SHA` is passed in at build time and stored as an environment variable, so the running app can tell you which commit it was built from. You'll use that in CTR-102 and CTR-103.
5. `CMD` uses the JSON array form. The string form (`CMD node index.js`) wraps your process in a shell, and the shell doesn't pass SIGTERM along.

`EXPOSE 3000` is documentation. It doesn't open or publish anything.

### 6. Build the image

```bash
docker build -t hello:dev .
```

Watch the output for the `RUN node --test` step. It should finish without an error. To see the build refuse to produce a broken image, change `Hello` to `Goodbye` in `index.js`, build again, read the failure, and change it back.

### 7. Run it

```bash
docker run --detach --name hello --publish 3000:3000 hello:dev
```

`--publish 3000:3000` maps port 3000 on your machine to port 3000 in the container. The left number is yours to choose, and the right one has to match the port the app listens on. Without `--publish`, the container runs and nothing outside it can reach the server.

### 8. Commit

```bash
git add .
git commit -m "Hello container"
```

## Verify

Ask the server for a page:

```bash
curl http://localhost:3000
```

```text
Hello from a container (build dev)
```

Check who the process runs as:

```bash
docker exec hello whoami
```

```text
node
```

Check that the test file stayed behind in the build stage:

```bash
docker exec hello ls /app
```

```text
index.js
```

Check that the container stops when asked. This should return in about a second, and the logs should show the shutdown message. If it takes ten seconds, the SIGTERM handler isn't working.

```bash
docker stop hello
docker logs hello
```

```text
listening on 0.0.0.0:3000
SIGTERM received, shutting down
```

## Cleanup

Remove the container. Keep the image and the `hello-container` directory if you're going on to CTR-102.

```bash
docker rm --force hello
```

To remove the image as well:

```bash
docker image rm hello:dev
```

## Going further

- Change the listen address in `index.js` to `127.0.0.1`, rebuild, run, and curl it. Look at what the failure looks like from outside so you recognise it later.
- Run `docker history hello:dev` and match each layer to a line in the Dockerfile.
- Run the container with `--read-only` and `--cap-drop ALL`. This app doesn't need a writable filesystem or any Linux capabilities, and most apps need fewer than they get by default.
- Pin the base image by digest (`node:26.15.1-alpine3.24@sha256:...`) so that even a re-pushed tag can't change what you build on. `docker buildx imagetools inspect node:26.15.1-alpine3.24` prints the digest.
- Add a `HEALTHCHECK` instruction and watch the status change in `docker ps`.
