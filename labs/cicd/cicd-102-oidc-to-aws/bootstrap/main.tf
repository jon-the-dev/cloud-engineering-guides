locals {
  repo      = var.github_repo
  oidc_host = "token.actions.githubusercontent.com"
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project     = "cicd-lab"
      Environment = "shared"
      ManagedBy   = "terraform"
    }
  }
}

resource "aws_iam_openid_connect_provider" "github" {
  url            = "https://${local.oidc_host}"
  client_id_list = ["sts.amazonaws.com"]
}

data "aws_iam_policy_document" "apply_trust" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }

    condition {
      test     = "StringEquals"
      variable = "${local.oidc_host}:aud"
      values   = ["sts.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "${local.oidc_host}:sub"
      values   = ["repo:${local.repo}:ref:refs/heads/main"]
    }
  }
}

resource "aws_iam_role" "apply" {
  name               = "cicd-lab-apply"
  description        = "Assumed by GitHub Actions jobs running on main. Has no permissions yet."
  assume_role_policy = data.aws_iam_policy_document.apply_trust.json
}
