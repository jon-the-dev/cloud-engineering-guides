# Plan-mode tests with a mocked AWS provider: no credentials, no resources created.
# Run from this directory with: terraform init -backend=false && terraform test
mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = {
      account_id = "123456789012"
    }
  }

  mock_data "aws_iam_policy_document" {
    defaults = {
      json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}"
    }
  }
}

variables {
  name        = "demo-dev"
  content_dir = "../../website"
}

run "bucket_name_follows_convention" {
  command = plan

  assert {
    condition     = aws_s3_bucket.site.bucket == "demo-dev-123456789012"
    error_message = "Bucket name should be <name>-<account id>, got ${aws_s3_bucket.site.bucket}."
  }
}

run "bucket_is_fully_private" {
  command = plan

  assert {
    condition = alltrue([
      aws_s3_bucket_public_access_block.site.block_public_acls,
      aws_s3_bucket_public_access_block.site.block_public_policy,
      aws_s3_bucket_public_access_block.site.ignore_public_acls,
      aws_s3_bucket_public_access_block.site.restrict_public_buckets,
    ])
    error_message = "All four public access block settings must be true."
  }
}

run "bucket_is_encrypted" {
  command = plan

  assert {
    condition     = one(aws_s3_bucket_server_side_encryption_configuration.site.rule).apply_server_side_encryption_by_default[0].sse_algorithm == "AES256"
    error_message = "The bucket must have default server-side encryption."
  }
}

run "every_file_in_the_content_dir_is_uploaded" {
  command = plan

  assert {
    condition     = toset(keys(aws_s3_object.site)) == toset(["index.html", "error.html"])
    error_message = "Expected index.html and error.html to be uploaded."
  }
}

run "versioning_is_off_unless_asked_for" {
  command = plan

  assert {
    condition     = length(aws_s3_bucket_versioning.site) == 0
    error_message = "Versioning resource should not exist by default."
  }
}

run "versioning_turns_on" {
  command = plan

  variables {
    versioning_enabled = true
  }

  assert {
    condition     = length(aws_s3_bucket_versioning.site) == 1
    error_message = "Versioning resource should exist when versioning_enabled is true."
  }
}

run "rejects_unknown_price_class" {
  command = plan

  variables {
    price_class = "PriceClass_Free"
  }

  expect_failures = [var.price_class]
}
