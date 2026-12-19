data "aws_caller_identity" "current" {}

data "aws_cloudfront_cache_policy" "optimized" {
  name = "Managed-CachingOptimized"
}

data "aws_cloudfront_response_headers_policy" "security" {
  count = var.security_headers_enabled ? 1 : 0
  name  = "Managed-SecurityHeadersPolicy"
}

locals {
  bucket_name = "${var.name}-${data.aws_caller_identity.current.account_id}"

  content_types = {
    html = "text/html"
    css  = "text/css"
    js   = "application/javascript"
    json = "application/json"
    png  = "image/png"
    svg  = "image/svg+xml"
    txt  = "text/plain"
  }
}

# AVD-AWS-0089: access logs need a second bucket to receive them. The content is public and
# the source of truth is git. Revisit when real traffic needs auditing.
#trivy:ignore:AVD-AWS-0089
resource "aws_s3_bucket" "site" {
  bucket        = local.bucket_name
  force_destroy = var.force_destroy
}

# AVD-AWS-0132: a customer managed KMS key costs $1 a month per key and the site holds only
# public content. SSE-S3 is enough. Revisit if the bucket ever stores non-public data.
#trivy:ignore:AVD-AWS-0132
resource "aws_s3_bucket_server_side_encryption_configuration" "site" {
  bucket = aws_s3_bucket.site.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "site" {
  bucket = aws_s3_bucket.site.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "site" {
  count  = var.versioning_enabled ? 1 : 0
  bucket = aws_s3_bucket.site.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_cloudfront_origin_access_control" "site" {
  name                              = var.name
  origin_access_control_origin_type = "s3"
  signing_behavior                  = "always"
  signing_protocol                  = "sigv4"
}

# AVD-AWS-0011: AWS WAF bills per web ACL and per request, and this site has no users yet.
# Revisit before real traffic arrives.
# AVD-AWS-0010: distribution access logs need a log bucket. Revisit with the S3 logging
# decision above.
#trivy:ignore:AVD-AWS-0011
#trivy:ignore:AVD-AWS-0010
resource "aws_cloudfront_distribution" "site" {
  #checkov:skip=CKV_AWS_68:WAF costs money and the site has no users yet
  #checkov:skip=CKV_AWS_86:Access logging needs a log bucket, see the S3 logging decision
  #checkov:skip=CKV_AWS_174:The default CloudFront certificate cannot enforce TLS 1.2, a custom domain with an ACM certificate can
  #checkov:skip=CKV_AWS_310:A single S3 origin has nothing to fail over to
  #checkov:skip=CKV_AWS_374:Public site, no geo restriction wanted
  enabled             = true
  comment             = var.name
  default_root_object = "index.html"
  price_class         = var.price_class

  origin {
    domain_name              = aws_s3_bucket.site.bucket_regional_domain_name
    origin_id                = "s3"
    origin_access_control_id = aws_cloudfront_origin_access_control.site.id
  }

  default_cache_behavior {
    target_origin_id           = "s3"
    viewer_protocol_policy     = "redirect-to-https"
    allowed_methods            = ["GET", "HEAD"]
    cached_methods             = ["GET", "HEAD"]
    compress                   = true
    cache_policy_id            = data.aws_cloudfront_cache_policy.optimized.id
    response_headers_policy_id = one(data.aws_cloudfront_response_headers_policy.security[*].id)
  }

  custom_error_response {
    error_code         = 403
    response_code      = 404
    response_page_path = "/error.html"
  }

  restrictions {
    geo_restriction {
      restriction_type = "none"
    }
  }

  viewer_certificate {
    cloudfront_default_certificate = true
  }
}

data "aws_iam_policy_document" "site" {
  statement {
    sid       = "AllowCloudFrontRead"
    actions   = ["s3:GetObject"]
    resources = ["${aws_s3_bucket.site.arn}/*"]

    principals {
      type        = "Service"
      identifiers = ["cloudfront.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "AWS:SourceArn"
      values   = [aws_cloudfront_distribution.site.arn]
    }
  }
}

resource "aws_s3_bucket_policy" "site" {
  bucket     = aws_s3_bucket.site.id
  policy     = data.aws_iam_policy_document.site.json
  depends_on = [aws_s3_bucket_public_access_block.site]
}

resource "aws_s3_object" "site" {
  for_each = fileset(var.content_dir, "**")

  bucket       = aws_s3_bucket.site.id
  key          = each.value
  source       = "${var.content_dir}/${each.value}"
  etag         = filemd5("${var.content_dir}/${each.value}")
  content_type = lookup(local.content_types, try(regex("[^.]+$", each.value), ""), "application/octet-stream")
}
