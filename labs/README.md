# Labs

Runnable code for the lessons at <https://jon-the-dev.github.io/cloud-engineering-guides/>.

Each lab lives in `labs/<track>/<lab-id>-<slug>/` and is a complete working solution for the lesson with the same ID. `website/` holds the static website that most labs deploy.

Run `make validate-labs` from the repo root to format-check, validate and lint every Terraform and Packer directory here, and to run `shellcheck` on every script. It needs `terraform`, `tflint`, `packer` and `shellcheck` on your `PATH`.
