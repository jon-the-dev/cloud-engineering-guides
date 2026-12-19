# Cloud Engineering Labs

Hands-on labs for learning to deliver cloud solutions the way a DevOps team does: Terraform for infrastructure, pull requests for changes, and the same code promoted from dev to prod.

Read the lessons at <https://jon-the-dev.github.io/cloud-engineering-guides/>.

## Layout

- `docs/` holds the lesson pages (MkDocs).
- `labs/` holds the runnable code for each lesson.

## Working on the site

```bash
pipenv sync
make serve   # preview at http://127.0.0.1:8000
make check   # strict build, markdown lint, Terraform validation
```

New labs follow the template in [How labs work](docs/getting-started/lab-format.md).
