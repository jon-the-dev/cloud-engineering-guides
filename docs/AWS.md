# AWS track

These labs teach the AWS building blocks you'll touch on almost every project: identity, networking, compute, secrets and DNS. Terraform is the tool throughout, but the Terraform itself is taught in the Terraform fundamentals labs (tf-1xx); here the focus is on what the AWS resources do and how to set them up safely.

Do the labs in order. Each one builds on the last, and AWS-104 runs inside the VPC from AWS-103.

| Lab | What you build | What it costs |
| --- | --- | --- |
| [AWS-101: Account setup and guardrails](./AWS/aws-101-account-guardrails.md) | Root MFA, IAM Identity Center sign-in, CLI SSO profile, a budget alert and a CloudTrail trail | Free |
| [AWS-102: IAM roles and least privilege](./AWS/aws-102-iam-roles.md) | A role with a scoped policy; you assume it, get denied, fix it, and validate with Access Analyzer | Free |
| [AWS-103: VPC networking](./AWS/aws-103-vpc.md) | A two-AZ VPC with public and private subnets, security groups that reference each other, an S3 endpoint and an optional NAT gateway | Free with NAT off |
| [AWS-104: Compute with user data](./AWS/aws-104-compute-user-data.md) | An Auto Scaling group on Amazon Linux 2023 configured by user data, reached through Session Manager, updated by instance refresh | About $0.02 an hour |
| [AWS-105: Secrets and configuration](./AWS/aws-105-secrets-config.md) | A SecureString parameter created outside Terraform and a Lambda function allowed to read only that parameter | Free |
| [AWS-106: DNS and TLS](./AWS/aws-106-dns-tls.md) | A Route 53 zone, a DNS-validated ACM certificate and a custom domain on CloudFront | $0.50 for the hosted zone; needs a domain |

After the labs, try the practice tickets. They're exercises written the way a team would hand you work, with no solutions:

- [AWS 100 practice tickets](./AWS/AWS100.md)
- [AWS 200 practice tickets](./AWS/AWS200.md)

## Before you start

You need the [prerequisites](./getting-started/prerequisites.md) and the Terraform fundamentals labs (tf-1xx), at least through remote state. Every lab in this track stores its state in your S3 state bucket, with a key under `aws-labs/`. The `backend` block in each lab leaves out the bucket name, so set it once per shell and pass it at `init`:

```bash
export AWS_PROFILE=labs
export TF_STATE_BUCKET=your-state-bucket-name

terraform init \
  -backend-config="bucket=${TF_STATE_BUCKET}" \
  -backend-config="region=us-east-1"
```

The `labs` profile is the IAM Identity Center sign-in you set up in AWS-101. If your state bucket is in another Region, change the `region` value to match it.

Every lab ends with a Cleanup section. Run it, or at least check the Cost section to see what keeps billing.

## Tools

- [coldsnap](https://github.com/awslabs/coldsnap) uploads and downloads EBS snapshots without launching an instance, handy for moving disk images in and out of AWS.
