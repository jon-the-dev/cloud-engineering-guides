locals {
  repo         = var.github_repo
  oidc_host    = "token.actions.githubusercontent.com"
  environments = toset(["dev", "prod"])
  state_arn    = "arn:aws:s3:::${var.state_bucket}"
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

data "aws_iam_policy_document" "plan_trust" {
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
      values = [
        "repo:${local.repo}:pull_request",
        "repo:${local.repo}:ref:refs/heads/main",
      ]
    }
  }
}

data "aws_iam_policy_document" "plan" {
  statement {
    sid     = "ReadLabBuckets"
    actions = ["s3:Get*", "s3:List*"]
    resources = flatten([
      for env in local.environments : ["arn:aws:s3:::cicd-lab-${env}-*", "arn:aws:s3:::cicd-lab-${env}-*/*"]
    ])
  }

  statement {
    sid       = "ReadCloudFront"
    actions   = ["cloudfront:Get*", "cloudfront:List*"]
    resources = ["*"]
  }

  statement {
    sid       = "ReadState"
    actions   = ["s3:GetObject"]
    resources = [for env in local.environments : "${local.state_arn}/cicd-lab/${env}/*"]
  }

  statement {
    sid       = "ListStateBucket"
    actions   = ["s3:ListBucket"]
    resources = [local.state_arn]
  }
}

resource "aws_iam_role" "plan" {
  name               = "cicd-lab-plan"
  description        = "Read-only. Assumed by pull request and main branch plan jobs."
  assume_role_policy = data.aws_iam_policy_document.plan_trust.json
}

resource "aws_iam_role_policy" "plan" {
  name   = "plan"
  role   = aws_iam_role.plan.id
  policy = data.aws_iam_policy_document.plan.json
}

data "aws_iam_policy_document" "apply_trust" {
  for_each = local.environments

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
      values   = ["repo:${local.repo}:environment:${each.key}"]
    }
  }
}

data "aws_iam_policy_document" "apply" {
  for_each = local.environments

  statement {
    sid       = "ManageEnvironmentBucket"
    actions   = ["s3:*"]
    resources = ["arn:aws:s3:::cicd-lab-${each.key}-*", "arn:aws:s3:::cicd-lab-${each.key}-*/*"]
  }

  statement {
    sid       = "ManageCloudFront"
    actions   = ["cloudfront:*"]
    resources = ["*"]
  }

  statement {
    sid       = "ReadWriteEnvironmentState"
    actions   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
    resources = ["${local.state_arn}/cicd-lab/${each.key}/*"]
  }

  statement {
    sid       = "ListStateBucket"
    actions   = ["s3:ListBucket"]
    resources = [local.state_arn]
  }
}

resource "aws_iam_role" "apply" {
  for_each = local.environments

  name               = "cicd-lab-${each.key}-apply"
  description        = "Applies the ${each.key} environment. Assumed only by jobs that target the ${each.key} GitHub environment."
  assume_role_policy = data.aws_iam_policy_document.apply_trust[each.key].json
}

resource "aws_iam_role_policy" "apply" {
  for_each = local.environments

  name   = "apply"
  role   = aws_iam_role.apply[each.key].id
  policy = data.aws_iam_policy_document.apply[each.key].json
}
