locals {
  name        = "${var.project}-${var.environment}"
  website_dir = "${path.module}/../../website"
}

resource "aws_s3_bucket" "site" {
  bucket_prefix = "${local.name}-"
  force_destroy = true
}

resource "aws_s3_bucket_public_access_block" "site" {
  bucket = aws_s3_bucket.site.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_object" "page" {
  for_each = toset(["index.html", "error.html"])

  bucket       = aws_s3_bucket.site.id
  key          = each.value
  source       = "${local.website_dir}/${each.value}"
  etag         = filemd5("${local.website_dir}/${each.value}")
  content_type = "text/html"
}

resource "aws_cloudfront_origin_access_control" "site" {
  name                              = local.name
  origin_access_control_origin_type = "s3"
  signing_behavior                  = "always"
  signing_protocol                  = "sigv4"
}

# Caching is off so a fault shows up on the next request.
# A real site would use the Managed-CachingOptimized policy.
data "aws_cloudfront_cache_policy" "disabled" {
  name = "Managed-CachingDisabled"
}

# Fault "edge-5xx": a function that answers every request with a 503.
# It always exists. It only takes traffic when the fault is switched on.
resource "aws_cloudfront_function" "fault" {
  name    = "${local.name}-fault"
  runtime = "cloudfront-js-2.0"
  comment = "Game day fault injection. Returns 503 for every request."
  publish = true

  code = <<-EOT
    function handler(event) {
      return { statusCode: 503, statusDescription: "Service Unavailable" };
    }
  EOT
}

resource "aws_cloudfront_distribution" "site" {
  enabled             = true
  comment             = local.name
  default_root_object = "index.html"
  price_class         = "PriceClass_100"

  origin {
    origin_id                = "s3"
    domain_name              = aws_s3_bucket.site.bucket_regional_domain_name
    origin_access_control_id = aws_cloudfront_origin_access_control.site.id
  }

  default_cache_behavior {
    target_origin_id       = "s3"
    viewer_protocol_policy = "redirect-to-https"
    allowed_methods        = ["GET", "HEAD"]
    cached_methods         = ["GET", "HEAD"]
    cache_policy_id        = data.aws_cloudfront_cache_policy.disabled.id

    dynamic "function_association" {
      for_each = var.fault == "edge-5xx" ? [1] : []

      content {
        event_type   = "viewer-request"
        function_arn = aws_cloudfront_function.fault.arn
      }
    }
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

data "aws_iam_policy_document" "cloudfront_read" {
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

# Fault "origin-denied": the policy that lets CloudFront read the bucket goes away.
resource "aws_s3_bucket_policy" "site" {
  count = var.fault == "origin-denied" ? 0 : 1

  bucket = aws_s3_bucket.site.id
  policy = data.aws_iam_policy_document.cloudfront_read.json

  depends_on = [aws_s3_bucket_public_access_block.site]
}
