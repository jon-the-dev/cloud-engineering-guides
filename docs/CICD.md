# CI/CD

Continuous integration means every change is built and checked automatically before it joins the main branch. Continuous delivery means that branch can be released at any time, and the release itself is automated and repeatable. A pipeline is the code that does both, and it earns its keep when nobody runs a deploy by hand.

The labs in this track build one pipeline for a small AWS site, a private S3 bucket behind CloudFront, using Terraform and GitHub Actions. Each one adds a layer to the same repository.

| Lab | What you add |
| --- | --- |
| [CICD-101: First pipeline](./cicd/cicd-101-first-pipeline.md) | Format, validate and lint checks on every pull request, and a protected `main` |
| [CICD-102: OIDC to AWS](./cicd/cicd-102-oidc-to-aws.md) | Short-lived AWS credentials for workflows, with no stored keys |
| [CICD-103: Plan on PR, apply on merge](./cicd/cicd-103-plan-apply.md) | Reviewable plans and applies from a saved plan |
| [CICD-104: Environment promotion](./cicd/cicd-104-environment-promotion.md) | One commit to dev automatically, then to prod after approval |
| [CICD-105: Releases and rollback](./cicd/cicd-105-releases-rollback.md) | Versioned releases, content rollback, and reverting infrastructure |

## What a delivery pipeline does

A change moves through the same stages every time. Checks run on the pull request, so a broken change never reaches the main branch. A merge triggers the deploy, which goes to a low-risk environment first. Something verifies it there, and a promotion carries the same commit to the next environment. If it goes wrong, there's a defined way back. Everything in the labs maps onto one of those stages, and each stage should fail early and loudly instead of late and quietly.

Two ideas keep the stages honest. Build once and promote the result, so the thing you tested is the thing you ship. And keep environments identical in code, different only in configuration, so a success in dev means something about prod.

## Deployment strategies

The strategy decides how new code replaces old code, and it sets your downtime, your rollback speed, and your bill.

| Strategy | Downtime | Rollback | Extra cost | Fits when |
| --- | --- | --- | --- | --- |
| In-place | Possible | Redeploy the old version | None | Small systems where a brief interruption is acceptable |
| Blue/green | None | Switch back to the old environment | A second environment during the switch | The deploy is slow or can't be undone in place |
| Canary | None | Send traffic back to the old version | Traffic routing and metrics | You have real traffic and can measure harm automatically |
| A/B | None | End the experiment | Segmentation and analysis | You're comparing user behavior |

### In-place

The new version replaces the old one on the same infrastructure. It's the simplest to build and run, costs nothing extra, and every team already understands it. The price is a window of downtime or degraded service during the deploy, little room to test under production conditions first, and a rollback that means deploying again while something is already wrong.

### Blue/green

Two identical environments run side by side. Blue serves users while you deploy and test the new version on green, then you switch traffic over. The switch is quick, nothing is lost if you need to switch back, and green gets tested in production-like conditions before anyone sees it. It costs a second environment for as long as both exist, takes more to set up, and gets complicated whenever the two share state such as a database.

### Canary

You send the new version to a small slice of traffic first and widen it as the numbers stay healthy. A bad release hurts a few users instead of all of them, and you learn from real usage. It needs routing that can split traffic, monitoring good enough to judge the new version automatically, and patience, because a full rollout takes longer. With little traffic there's no signal to judge.

### A/B testing

Strictly, A/B testing is an experiment, not a deployment strategy. Two versions of a feature run at once so you can compare how users respond. It needs user segmentation, a metric you trust, and enough traffic to reach a conclusion, and it only suits user-facing features. It's useful for deciding what to build, and it won't help you ship safely.

CICD-105 compares blue/green and canary against what this site needs, and why the answer for a small static site is usually "not yet".

## Related practices

Automated tests are what make a pipeline trustworthy. They catch problems early, give you confidence that each release is stable, and decide whether a change may merge. The costs are the time to write them and the upkeep as the code changes, and a flaky test does harm by teaching people to ignore red builds.

Infrastructure as code makes the environments themselves part of the pipeline. Changes to infrastructure are versioned, reviewed and applied the same way as application code, and a new environment is a directory and a pull request. The cost is a learning curve and the effort of organizing it well at scale. The Terraform tracks cover that side, and these labs show how a pipeline applies it safely.

## Further reading

- [GitHub's special files and paths](https://github.com/joelparkerhenderson/github-special-files-and-paths) lists the files GitHub treats specially in a repository
- [GitHub Action for pylint](https://github.com/marketplace/actions/github-action-for-pylint) is an example of a linting action from the Marketplace
- [Automating Dependabot with GitHub Actions](https://docs.github.com/en/code-security/dependabot/working-with-dependabot/automating-dependabot-with-github-actions)
- [Platform comparison](./devops/CICDplatforms.md) of GitHub Actions, Jenkins, GitLab CI/CD and CircleCI
