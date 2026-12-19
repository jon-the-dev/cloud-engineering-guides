# Runbook: static-site-dev-cloudfront-5xx

| | |
| --- | --- |
| Alarm | `static-site-dev-cloudfront-5xx` (CloudWatch, us-east-1) |
| Service | Static website on S3 behind CloudFront. Address: `terraform output -raw site_url` in the site's stack |
| Severity | Page. Visitors are getting error pages. |
| Owner | Whoever deployed the lab. Replace with your team's rota. |
| Last tested | Fill in the date you last ran OPS-103 |

## What this alarm means

In at least two of the last three minutes, more than 5% of requests to the site came back with a 5xx status. Visitors are seeing an error page where the site should be. A 5xx from CloudFront means CloudFront itself, a function attached to it, or the origin failed. It does not mean a page is missing (that's a 404) or that access is denied (that's a 403).

## First five minutes

Set these once. Every command below uses them.

```bash
export AWS_REGION=us-east-1
DIST_ID=E1ABCDEF2GHIJK          # your distribution ID
SITE_URL=https://dxxxxxxxxxxxxx.cloudfront.net
```

1.  Confirm it's real and see the status code.

    ```bash
    curl --silent --output /dev/null --write-out '%{http_code}\n' "$SITE_URL"
    ```

    `200` means the site is answering now. Go to step 2 anyway, then to "Confirm recovery". Any `5xx` means the incident is live. Write the code down.

2.  Read the error itself. CloudFront says which part failed.

    ```bash
    curl --silent --include "$SITE_URL" | head -n 20
    ```

    Look at the `x-cache` header. `Error from cloudfront` means the origin or the edge failed. `FunctionGeneratedResponse from cloudfront` means a CloudFront Function produced the response.

3.  Say so. Post in your team channel: "Investigating 5xx on the static site, started HH:MM UTC, I'm on it." Note the time. You'll need it for the review.

4.  Ask what changed. Most incidents follow a change.

    ```bash
    aws cloudfront get-distribution --id "$DIST_ID" \
      --query 'Distribution.{status:Status,lastModified:LastModifiedTime}'
    ```

    A `lastModified` within the last hour makes a recent deploy the first suspect. Check the site repo's latest merges and pipeline runs.

## Find the cause

| Check | Command | If true |
| --- | --- | --- |
| A function is attached to the distribution that shouldn't be, or was changed recently | `aws cloudfront get-distribution-config --id "$DIST_ID" --query 'DistributionConfig.DefaultCacheBehavior.FunctionAssociations'` | Fix A |
| Terraform's view of the site differs from what's deployed, or a bad change was applied | In the site's stack: `terraform plan` | Fix A |
| The origin points at the wrong bucket or a bucket that's gone | `aws cloudfront get-distribution-config --id "$DIST_ID" --query 'DistributionConfig.Origins.Items[].DomainName'` then `aws s3api head-bucket --bucket NAME` | Fix A |
| AWS is having a problem | <https://health.aws.amazon.com/health/status> for CloudFront and for S3 in the bucket's region | Fix B |

## Fixes

### Fix A: put the last good configuration back

The site is defined in Terraform, so the fix is to apply the last configuration that worked. Don't edit the distribution in the console. A console change fixes it until the next apply undoes it.

If a bad change was merged, revert the commit and let the pipeline deploy, or apply by hand from the reverted code:

```bash
git revert --no-edit BAD_COMMIT
terraform apply
```

If the code is right and the deployed state is wrong (someone changed it outside Terraform, or a variable was set wrongly at apply time), apply the code as it stands:

```bash
terraform plan    # read it: it should show only the change that undoes the fault
terraform apply
```

A CloudFront change takes about five minutes to reach every edge location. The status moves from `InProgress` to `Deployed` when it's done.

### Fix B: AWS incident

You can't fix this one. Post the AWS status link in the channel, keep watching, and update every 30 minutes. Don't make changes to the site while AWS is degraded.

## Confirm recovery

```bash
for i in 1 2 3 4 5; do
  curl --silent --output /dev/null --write-out '%{http_code}\n' "$SITE_URL"
  sleep 5
done
```

Five `200`s in a row, then watch the alarm return to `OK`:

```bash
aws cloudwatch describe-alarms --alarm-names static-site-dev-cloudfront-5xx \
  --query 'MetricAlarms[0].StateValue' --output text
```

The alarm needs two or three clean minutes of traffic to clear. Stand down once it reads `OK` and you've posted "Resolved at HH:MM UTC" in the channel.

## Escalate

If you've made no progress in 20 minutes, or the fix needs access you don't have, contact the next person on the rota. Tell them the status code, what the `x-cache` header says, what changed recently, and what you've already tried.

## After the incident

Write a blameless review within two working days using the review template in OPS-103. If any step in this runbook was wrong, missing or slow, fix the runbook in the same pull request as the review.
