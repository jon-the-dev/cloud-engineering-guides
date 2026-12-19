# CI/CD Platforms

## GitHub Actions

### Pros

- Integration: Built into GitHub, so pull requests, checks, environments and deployment approvals work without extra setup.
- Community: Access to a marketplace of actions created by the community for common tasks.
- Cost: Free on standard runners for public repositories. Private repositories get a monthly allowance of minutes, then pay per minute.

### Cons

- Limited to GitHub: Tightly coupled with GitHub, not suitable for projects hosted elsewhere.
- Complexity: Complex workflows can become difficult to manage, especially for larger projects.
- Resource Limits: Minutes, artifact storage and concurrent jobs are capped by plan, and macOS and Windows runners use minutes faster than Linux. Self-hosted runners remove the minute cost but add maintenance.
<!-- Resources: GitHub Actions Documentation -->

## Jenkins

### Pros

- Flexibility: Highly configurable with a vast plugin ecosystem to extend functionality.
- Community Support: Large community and extensive documentation.
- Platform Agnostic: Can be used with any technology and cloud platform.

### Cons

- Complexity: Can be complex to set up and manage, especially at scale.
- UI/UX: The user interface is not as modern or intuitive as some newer tools.
- Maintenance: Self-hosted instances require regular maintenance.
- Security: You own the patching of the controller and every plugin, and Jenkins publishes security advisories regularly.
<!-- Resources: Jenkins Official Website -->

## GitLab CI/CD

### Pros

- Integrated Solution: Source hosting, issue tracking, container registry and CI/CD in one product, which reduces the number of tools to run.
- Ease of Use: Intuitive YAML-based configuration for pipelines.
- Scalability: Scales well with the GitLab infrastructure, supporting high availability.

### Cons

- Resource Intensive: Can be resource-heavy, especially for self-hosted instances.
- Learning Curve: While GitLab CI/CD is user-friendly, mastering its full suite of features can take time.
- Integration: It works best inside the GitLab ecosystem, and connecting external tools takes more effort.
<!-- Resources: GitLab CI/CD Documentation -->

## Travis CI

| Pros    | Cons |
| -------- | ------- |
| Ease of Setup: Simple YAML configuration that lives in the repository, with little to set up for GitHub projects.  | Pricing: The unlimited free tier for open-source projects ended in 2020. Plans are credit-based now.    |
| Configuration: Builds are configured using YAML files, allowing for version-controlled configuration.    | Adoption: Far fewer projects use it than GitHub Actions, so there are fewer examples and shared actions.    |
|     | Customization: Less flexible compared to tools like Jenkins in terms of customization and extensibility.    |

## CircleCI

### Pros

- Performance: Fast build times and efficient handling of parallel jobs.
- Configuration: Uses YAML for pipeline definitions, supporting complex workflows.
- Integration: Strong integration with GitHub and Bitbucket.

### Cons

- Pricing: Can become expensive for teams with high usage.
- Limited Customization: While flexible, it may not offer the same level of customization as Jenkins.
- Complexity: Complex workflows lead to long, hard-to-read configuration files.
<!-- Resources: CircleCI Official Website -->
