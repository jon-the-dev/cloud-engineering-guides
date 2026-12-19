# AWS-106: DNS and TLS

You give a CloudFront site a real name and a real certificate: a Route 53 hosted zone for a subdomain you own, an ACM certificate validated through DNS records Terraform creates, and alias records that point the name at the distribution. The S3 bucket behind it stays private, reachable only through CloudFront's Origin Access Control.

!!! warning "You need a domain to apply this lab"
    Applying this lab requires a domain name you control, where you can add NS records for a subdomain. If you don't have one, read it as a walkthrough: every file and command is here, and the Verify section shows what you'd check. Registering a domain costs roughly $10 to $15 a year.

## Objectives

- Create a Route 53 hosted zone for a subdomain and delegate it from the parent domain
- Request an ACM certificate in us-east-1 and validate it with DNS records managed by Terraform
- Serve a private S3 bucket through CloudFront with Origin Access Control
- Attach a custom domain to the distribution with alias records
- Check the result with `dig`, `curl` and `openssl`

## Prerequisites

- [AWS-101: Account setup and guardrails](./aws-101-account-guardrails.md)
- A domain you own, at any registrar or DNS provider, and `dig` (part of `bind` or `dnsutils`)
- The private bucket behind CloudFront is the same pattern other labs in this repo use to deploy `labs/website/`; this lab keeps its own copy of the code and the pages so it stands alone
- `TF_STATE_BUCKET` set as described in [Before you start](../AWS.md#before-you-start)
- Code: [`labs/aws/aws-106-dns-tls`](https://github.com/jon-the-dev/cloud-engineering-guides/tree/main/labs/aws/aws-106-dns-tls)

## Cost

| Item | Price |
| --- | --- |
| Route 53 hosted zone | $0.50 a month, not prorated; free if you delete it within 12 hours of creating it |
| DNS queries | $0.40 per million |
| ACM public certificate | Free |
| CloudFront | Free tier covers 1 TB out and 10 million requests a month |
| S3 | A few cents for two small files |

Nothing bills by the hour. The hosted zone is the one charge you'll see, so destroy the lab the same day if you only want to try it.

## Steps

### 1. Decide on names

Use a subdomain of a domain you own, so this lab can't break your main site or email. The examples use `labs.example.com` as the zone and `www.labs.example.com` as the site. Replace `example.com` with your domain throughout.

Delegating a subdomain works the same whether the parent domain's DNS is at Route 53, Cloudflare, your registrar or anywhere else: you add NS records for `labs` in the parent zone that point at the four name servers Route 53 gives your new zone.

### 2. Write the Terraform

```bash
mkdir -p aws-106-dns-tls/website && cd aws-106-dns-tls
```

Create `versions.tf`. There are two `aws` provider blocks. CloudFront only accepts certificates from ACM in us-east-1, whatever Region the rest of your stack is in, so the certificate resources use the aliased `aws.us_east_1` provider:

```hcl
terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.75"
    }
  }

  backend "s3" {
    key          = "aws-labs/aws-106/terraform.tfstate"
    use_lockfile = true
  }
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project     = var.project
      Environment = var.environment
      Lab         = "aws-106"
    }
  }
}

provider "aws" {
  alias  = "us_east_1"
  region = "us-east-1"

  default_tags {
    tags = {
      Project     = var.project
      Environment = var.environment
      Lab         = "aws-106"
    }
  }
}
```

Create `variables.tf`:

```hcl
variable "region" {
  description = "Region for the S3 bucket. The certificate always goes in us-east-1."
  type        = string
  default     = "us-east-1"
}

variable "project" {
  description = "Value of the Project tag."
  type        = string
  default     = "aws-labs"
}

variable "environment" {
  description = "Value of the Environment tag."
  type        = string
  default     = "lab"
}

variable "zone_name" {
  description = "Subdomain you own and will delegate to Route 53, such as labs.example.com."
  type        = string
}

variable "site_label" {
  description = "Host label for the site inside the zone. The site answers at <site_label>.<zone_name>."
  type        = string
  default     = "www"
}
```

Create `dns.tf`:

```hcl
locals {
  site_domain = "${var.site_label}.${var.zone_name}"
}

resource "aws_route53_zone" "lab" {
  name          = var.zone_name
  force_destroy = true
}

resource "aws_acm_certificate" "site" {
  provider = aws.us_east_1

  domain_name       = local.site_domain
  validation_method = "DNS"

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_route53_record" "cert_validation" {
  for_each = {
    for option in aws_acm_certificate.site.domain_validation_options : option.domain_name => {
      name   = option.resource_record_name
      type   = option.resource_record_type
      record = option.resource_record_value
    }
  }

  zone_id         = aws_route53_zone.lab.zone_id
  name            = each.value.name
  type            = each.value.type
  records         = [each.value.record]
  ttl             = 300
  allow_overwrite = true
}

resource "aws_acm_certificate_validation" "site" {
  provider = aws.us_east_1

  certificate_arn         = aws_acm_certificate.site.arn
  validation_record_fqdns = [for record in aws_route53_record.cert_validation : record.fqdn]
}

resource "aws_route53_record" "site" {
  for_each = toset(["A", "AAAA"])

  zone_id = aws_route53_zone.lab.zone_id
  name    = local.site_domain
  type    = each.key

  alias {
    name                   = aws_cloudfront_distribution.site.domain_name
    zone_id                = aws_cloudfront_distribution.site.hosted_zone_id
    evaluate_target_health = false
  }
}
```

DNS validation works like this. ACM gives you a CNAME record with a random name under your domain; if that record resolves, you've proved you control the domain. Terraform reads the record from `domain_validation_options`, creates it in your zone, and `aws_acm_certificate_validation` waits until ACM sees it and issues the certificate. Because the record stays in place, ACM renews the certificate automatically before it expires. Email validation, the old alternative, needs a person to click a link every renewal.

`create_before_destroy` on the certificate matters later: if you change the domain name, Terraform requests the new certificate and moves CloudFront to it before deleting the old one, instead of failing because the old one is still in use.

The site records are aliases, not CNAMEs. An alias answers with CloudFront's addresses directly, works at a zone apex (a CNAME can't), and Route 53 doesn't charge for queries to alias records that point at CloudFront. There's one `A` record for IPv4 and one `AAAA` for IPv6.

Create `cdn.tf`:

```hcl
data "aws_caller_identity" "current" {}

data "aws_cloudfront_cache_policy" "optimized" {
  name = "Managed-CachingOptimized"
}

resource "aws_s3_bucket" "site" {
  bucket        = "${var.project}-aws-106-${data.aws_caller_identity.current.account_id}"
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
  key          = each.key
  source       = "${path.module}/website/${each.key}"
  etag         = filemd5("${path.module}/website/${each.key}")
  content_type = "text/html"
}

resource "aws_cloudfront_origin_access_control" "site" {
  name                              = "${var.project}-aws-106"
  origin_access_control_origin_type = "s3"
  signing_behavior                  = "always"
  signing_protocol                  = "sigv4"
}

resource "aws_cloudfront_distribution" "site" {
  enabled             = true
  is_ipv6_enabled     = true
  default_root_object = "index.html"
  aliases             = [local.site_domain]
  price_class         = "PriceClass_100"

  origin {
    origin_id                = "site-bucket"
    domain_name              = aws_s3_bucket.site.bucket_regional_domain_name
    origin_access_control_id = aws_cloudfront_origin_access_control.site.id
  }

  default_cache_behavior {
    target_origin_id       = "site-bucket"
    viewer_protocol_policy = "redirect-to-https"
    allowed_methods        = ["GET", "HEAD"]
    cached_methods         = ["GET", "HEAD"]
    cache_policy_id        = data.aws_cloudfront_cache_policy.optimized.id
    compress               = true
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
    acm_certificate_arn      = aws_acm_certificate_validation.site.certificate_arn
    ssl_support_method       = "sni-only"
    minimum_protocol_version = "TLSv1.2_2021"
  }
}

data "aws_iam_policy_document" "site_bucket" {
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
  bucket = aws_s3_bucket.site.id
  policy = data.aws_iam_policy_document.site_bucket.json

  depends_on = [aws_s3_bucket_public_access_block.site]
}
```

The bucket blocks all public access and has no website hosting enabled. CloudFront reaches it through Origin Access Control: it signs each request to S3 with SigV4, and the bucket policy allows `s3:GetObject` only to the CloudFront service and only when `AWS:SourceArn` is this distribution. Without OAC, people make the bucket public so CloudFront can read it, and then anyone can bypass CloudFront and read the bucket directly.

A missing object returns 403 from S3, because CloudFront isn't allowed to list the bucket. The `custom_error_response` turns that into a 404 with your error page. `aliases` tells CloudFront which hostname it answers for, and `viewer_certificate` gives it a certificate covering that name. `sni-only` is free; the dedicated-IP option costs $600 a month and almost nobody needs it.

Create `outputs.tf`:

```hcl
output "name_servers" {
  description = "Add these as NS records for zone_name at your parent domain's DNS provider."
  value       = aws_route53_zone.lab.name_servers
}

output "site_url" {
  description = "HTTPS URL of the site."
  value       = "https://${local.site_domain}"
}

output "certificate_arn" {
  description = "ARN of the ACM certificate in us-east-1."
  value       = aws_acm_certificate.site.arn
}

output "distribution_id" {
  description = "ID of the CloudFront distribution."
  value       = aws_cloudfront_distribution.site.id
}

output "bucket_domain_name" {
  description = "The bucket's own S3 endpoint, which should refuse direct requests."
  value       = aws_s3_bucket.site.bucket_regional_domain_name
}
```

Copy the two pages into `website/`. They're the same `index.html` and `error.html` as the repo's shared `labs/website/` directory. Set `REPO` to wherever you cloned the repo:

```bash
REPO=~/cloud-engineering-guides
cp "${REPO}/labs/website/index.html" "${REPO}/labs/website/error.html" website/
```

### 3. Create the zone first and delegate it

The certificate can't validate until the world can resolve names in your zone, and that needs the parent domain to delegate to it. So create the zone on its own first. `-target` is normally a smell, but bootstrapping DNS delegation is one of the few places it's the right tool:

```bash
export TF_VAR_zone_name=labs.example.com

terraform init \
  -backend-config="bucket=${TF_STATE_BUCKET}" \
  -backend-config="region=us-east-1"
terraform apply -target=aws_route53_zone.lab
terraform output name_servers
```

At your parent domain's DNS provider, create four NS records named `labs` (in the `example.com` zone), one for each name server in the output. Then wait until the delegation is visible:

```bash
dig +short NS labs.example.com
```

When that prints the four `awsdns` name servers, move on. It's often a few minutes, though it depends on the parent zone's TTLs.

### 4. Apply the rest

```bash
terraform apply
```

This creates the certificate, its validation record, the bucket, the distribution and the alias records. Expect it to take 5 to 15 minutes: certificate validation usually takes a few minutes once DNS resolves, and CloudFront takes several more to deploy the distribution to its edge locations. If the apply sits at `aws_acm_certificate_validation.site: Still creating...` for more than 20 minutes, the delegation isn't working; go back to the `dig` check.

## Verify

```bash
dig +short www.labs.example.com
curl -sI https://www.labs.example.com
curl -s -o /dev/null -w '%{http_code}\n' https://www.labs.example.com/missing.html
```

`dig` returns several IPv4 addresses (CloudFront's). The first `curl` returns `HTTP/2 200` with a `via` header ending in `(CloudFront)` and an `x-cache` header (`Miss from cloudfront` the first time, `Hit from cloudfront` after). The second prints `404`.

Check the certificate CloudFront serves:

```bash
openssl s_client -connect www.labs.example.com:443 -servername www.labs.example.com </dev/null 2>/dev/null \
  | openssl x509 -noout -subject -issuer -enddate
```

The subject is `CN=www.labs.example.com` and the issuer is an Amazon CA.

Finally, confirm the bucket isn't reachable directly:

```bash
curl -s -o /dev/null -w '%{http_code}\n' \
  "https://$(terraform output -raw bucket_domain_name)/index.html"
```

That prints `403`.

## Cleanup

```bash
terraform destroy
```

CloudFront has to disable the distribution before deleting it, so the destroy takes several minutes. Then delete the four NS records for `labs` at your parent domain's DNS provider. Leaving them pointing at name servers you no longer own is how subdomain takeovers happen: someone else could create a zone on those servers and serve content under your name.

## Going further

- Add the apex of your zone (`labs.example.com` itself) as a second name on the certificate and the distribution.
- Add a CloudFront function that sets security headers, or attach the managed `SecurityHeadersPolicy` response headers policy, and check the result with `curl -sI`.
- Look up how to turn on DNSSEC signing for the hosted zone, and what it costs (it needs a customer managed KMS key).
