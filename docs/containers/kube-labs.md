# Kubernetes: where to go next

This page isn't a lab. The container track here stops at ECS, because ECS teaches images, registries, task roles and rolling deploys with far less to set up. Kubernetes is the other orchestrator you'll meet at work, and this page says what's different about it and a sensible order to learn it in.

## What ECS doesn't teach you

ECS is an AWS API. You describe a service and AWS runs it. Kubernetes is a control plane you (or a managed service like EKS, AKS or GKE) operate, and it brings ideas that have no ECS equivalent:

- Everything is a declarative object stored in the cluster's API: Pods, Deployments, Services, ConfigMaps. Controllers watch those objects and keep changing the real world until it matches. Terraform does that when you run it. Kubernetes does it all the time.
- Networking is its own subject. Every Pod gets an IP, Services give groups of Pods a stable name, and Ingress or the Gateway API routes outside traffic in. NetworkPolicies are the firewall, and nothing is blocked until you write one.
- Scheduling is visible. You set resource requests and limits, and the scheduler packs Pods onto nodes. Get the numbers wrong and Pods sit unschedulable or get killed for using too much memory.
- Access control is separate from AWS IAM. Kubernetes has its own RBAC, and on EKS you also map Pods to IAM roles with EKS Pod Identity.
- The cluster itself needs care. Kubernetes ships a new minor version about three times a year, and each one is supported for about a year, so cluster and node upgrades are regular work.
- The ecosystem is large and most of it is optional. Helm, operators, service meshes and custom resources solve real problems you might not have yet.

## A sensible order

1. Run a cluster on your laptop with [kind](https://kind.sigs.k8s.io/) or [minikube](https://minikube.sigs.k8s.io/docs/). It's free, and you can break it and start over in a minute.
2. Deploy the image from CTR-101 with a Deployment and a Service, written as plain YAML and applied with `kubectl apply`. Scale it, delete a Pod and watch it come back, roll out a new image tag, roll it back.
3. Add configuration and health: ConfigMaps, Secrets, readiness and liveness probes, resource requests and limits.
4. Learn to debug before you need to: `kubectl describe`, `kubectl logs`, `kubectl get events`, and what `CrashLoopBackOff`, `ImagePullBackOff` and `Pending` each mean.
5. Package the manifests with [Helm](https://helm.sh/docs/) or [Kustomize](https://kustomize.io/) so one definition serves dev and prod with different values.
6. Only then build a managed cluster in the cloud. On AWS that's EKS, created with Terraform. An EKS control plane costs about $73 a month before any nodes, so build it, learn from it and destroy it.
7. Deploy with GitOps. [Argo CD](https://argo-cd.readthedocs.io/) or [Flux](https://fluxcd.io/flux/) runs in the cluster, watches a git repository and applies what's there. A merge is a deploy, the repository shows what's running, and nobody needs cluster credentials on a laptop or in a pipeline. Pick either one. Argo CD has a web UI that helps while you're learning.

## Good material

- The official [Kubernetes tutorials](https://kubernetes.io/docs/tutorials/) cover steps 1 to 4 in the browser or on a local cluster.
- [Kubernetes the Hard Way](https://github.com/kelseyhightower/kubernetes-the-hard-way) builds a cluster by hand. Do it once, after you're comfortable using one, to see what a managed service does for you.
- The [EKS Workshop](https://www.eksworkshop.com/) is AWS's own hands-on course for step 6.

## When to choose which

If your team runs a handful of services on AWS and nobody wants to operate a platform, ECS on Fargate does the job with less to learn and less to patch. Kubernetes earns its overhead when you need to run on more than one cloud, need something from its ecosystem, or have enough teams and services that a shared platform with its own staff makes sense.
