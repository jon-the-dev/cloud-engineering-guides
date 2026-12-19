# How labs work

Every lab follows the same shape, so you always know where to find the cost, the check that proves it worked, and the teardown.

## Where things live

The lesson text is a page on this site. The code you run lives in the repo under `labs/`, one directory per lab:

```text
labs/
├── website/                      # the static site most labs deploy
├── terraform/
│   └── tf-101-first-apply/       # a finished, working copy of the lab
└── cicd/
    └── cicd-101-first-pipeline/
```

Each lab directory is a complete working solution. Try the steps yourself first and use the directory to check your work.

## Lab IDs

Labs are numbered by track and level: `tf-101`, `aws-210`, `cicd-120`. The 100 level assumes only the [prerequisites](./prerequisites.md). The 200 level assumes the 100 level of the same track. A 300-level lab pulls several tracks together.

## Sections in every lab

| Section | What it tells you |
| --- | --- |
| Objectives | What you'll be able to do afterward |
| Prerequisites | Labs to finish first, and tools you need |
| Cost | What it costs to run, and what it costs if you forget to clean up |
| Steps | Numbered, with every command and file shown |
| Verify | A command whose output proves the lab worked |
| Cleanup | How to remove everything you created |
| Going further | Optional extensions, no solutions given |

## Template for lab authors

Copy this into `docs/<track>/<lab-id>-<slug>.md`, put the code in `labs/<track>/<lab-id>-<slug>/`, and add the page to `nav` in `mkdocs.yml`.

````markdown
# TF-101: First apply

One or two sentences on what you build and why it matters.

## Objectives

- Something the learner can do after this lab

## Prerequisites

- [Prerequisites](../getting-started/prerequisites.md)
- Code: [`labs/terraform/tf-101-first-apply`](https://github.com/jon-the-dev/cloud-engineering-guides/tree/main/labs/terraform/tf-101-first-apply)

## Cost

About $0.00 if cleaned up the same day. Name the resources that bill by the hour.

## Steps

### 1. Short imperative title

Say why, then show the command or file.

```bash
terraform init
```

## Verify

```bash
terraform output
```

Show the expected output.

## Cleanup

```bash
terraform destroy
```

## Going further

- An extension to try
````

## Rules for lab code

Run `make check` before opening a pull request. CI runs the same checks.

- Terraform must pass `terraform fmt`, `terraform validate` and `tflint`.
- Pin `required_version` and every provider version.
- Packer templates must pass `packer fmt` and `packer validate`, with `required_version` and every plugin pinned. Shell scripts must pass `shellcheck`.
- Never commit credentials, state files or `.tfvars` files that hold secrets.
- Use roles and OIDC. No lab creates an IAM user or a long-lived access key.
- Tag everything through the provider's `default_tags`, with at least `Project` and `Environment`.
- Anything that bills hourly gets called out in the Cost section.
