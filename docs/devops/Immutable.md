# Immutable infrastructure

Immutable infrastructure means you never change a running server. To ship a new version, a patch or a config change, you build a new image, start new instances or containers from it, send them traffic, and delete the old ones.

## Why bother

The alternative is a server that's been patched, hot-fixed and hand-edited for two years. Nobody can say exactly what's on it, a replacement built from the docs doesn't behave the same way, and two servers that started identical have drifted apart. This is configuration drift, and it's behind a lot of "works in staging, fails in prod" incidents.

Baking the change into an image removes the drift, because there's nothing to drift. Every instance started from image `abc123` has the same packages, the same files and the same config. The image you tested in dev is byte for byte the one that runs in prod, so the test means something.

Rollback gets simple too. The previous image still exists, so going back means starting instances from it. You don't have to work out how to undo a half-applied upgrade on a live machine.

Scaling and recovery get faster. A new instance is ready when it boots, because the install already happened at build time. It doesn't spend ten minutes downloading packages while your users wait, and it can't fail because a package mirror is down at 3am.

It's also easier to secure. If nobody changes running servers, nobody needs to log in to them, so you can close SSH entirely and treat any change on a live machine as a sign something is wrong.

## What it costs you

Every change means a build and a rollout, even a one-line config fix, so you need a pipeline that makes that cheap. Images pile up and need a retention rule. And anything that must survive a replacement (databases, uploads, sessions) has to live outside the server, in a managed database, object storage or a cache.

Configuration that differs between environments stays out of the image. The same image runs in dev and prod, and the environment supplies the differences at start-up through environment variables, SSM parameters or secrets.

## Two ways to practise it

The idea is the same for virtual machines and containers. Only the artifact changes.

- [PKR-101: Bake an AMI with Packer](./Packer.md) builds a machine image for EC2 and tests it before it's registered.
- [PKR-102](./pkr-102-azure-image.md) and [PKR-103](./pkr-103-gcp-image.md) build the same machine image on Azure and Google Cloud, [PKR-104](./pkr-104-multi-cloud.md) builds all three from one template, and [PKR-201](./pkr-201-ami-lifecycle.md) covers what happens to an AMI after the build: encryption, region copies, publishing the ID and retiring old images.
- [CTR-101: Build and run an image](../containers/ctr-101-build-and-run.md) builds a container image, and the two labs after it push that image to a registry and deploy it by tag.

In both, look for the same three habits: the artifact is built once and promoted unchanged, its version is traceable to a commit, and a deploy replaces what's running without modifying it.
