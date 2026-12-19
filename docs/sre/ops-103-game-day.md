# OPS-103: Game day

A game day is a rehearsal: you break something on purpose, in a controlled way, and find out whether your alarm, your runbook and you do what you expect. You run two rounds against the static site. The first checks that the alarm from OPS-101 and the runbook from OPS-102 work on a real failure. The second shows you a failure they miss. Then you write it up as a blameless review.

## Objectives

- Plan a fault-injection exercise with a hypothesis, a scope and an abort step
- Detect a real failure with an alarm and resolve it by following a runbook
- Measure time to detect and time to mitigate
- Find a gap in your monitoring before a real incident finds it for you
- Write a short blameless review with owned actions

## Prerequisites

- [OPS-101](./ops-101-dashboard-alarm.md) and [OPS-102](./ops-102-runbook.md), with the monitoring stack running, the email subscription confirmed, and your runbook linked from the alarm
- The site deployed from this lab's directory, as in OPS-101 step 1. The faults are built into that copy of the site, so the monitoring stack must be watching its distribution. If you pointed OPS-101 at a different distribution, deploy this one and re-apply the monitoring stack with the new `distribution_id`.
- Code: [`labs/ops/ops-103-game-day`](https://github.com/jon-the-dev/cloud-engineering-guides/tree/main/labs/ops/ops-103-game-day)

[Incident response](./incident-response.md) describes the roles and the review process this lab practises at small scale.

## Cost

$0.00 on top of OPS-101. The exercise sends about 30 requests a minute to CloudFront for under an hour, and the fault uses a CloudFront Function, which has a free allowance of two million invocations a month. Nothing bills by the hour.

## How the faults work

The site in this lab's directory is an ordinary private S3 bucket behind CloudFront with Origin Access Control, the same design the Terraform track builds. It has one extra variable, `fault`, with three values.

`none` is the healthy site.

`edge-5xx` attaches a CloudFront Function to the distribution that answers every request with a 503. It stands in for any change at the edge that goes wrong: a bad function deploy, a broken redirect rule.

`origin-denied` removes the bucket policy that lets CloudFront read the bucket. This one happens for real, usually when someone tidies up a policy they don't recognise.

Here's the part of `main.tf` that does it:

```hcl
resource "aws_cloudfront_distribution" "site" {
  # ...

  default_cache_behavior {
    # ...

    dynamic "function_association" {
      for_each = var.fault == "edge-5xx" ? [1] : []

      content {
        event_type   = "viewer-request"
        function_arn = aws_cloudfront_function.fault.arn
      }
    }
  }
}

resource "aws_s3_bucket_policy" "site" {
  count = var.fault == "origin-denied" ? 0 : 1

  bucket = aws_s3_bucket.site.id
  policy = data.aws_iam_policy_document.cloudfront_read.json
}
```

The fault is a Terraform variable so that the way out is always the same command, `terraform apply -var fault=none`, and so the exercise leaves nothing behind that isn't in code. Caching is switched off on this distribution so a fault shows on the next request. A cached site would keep serving good pages for a while and hide the fault from you.

## Steps

### 1. Write the plan

A game day without a plan is just an outage. Write these five lines down before you touch anything, in a file called `game-day-plan.md` next to your runbook:

1. Hypothesis: "When the site returns 5xx to every request, the alarm emails me within 5 minutes, and the runbook gets me to a fix within 15 minutes of that."
2. Scope: this lab's distribution and bucket only. Nothing else in the account is touched.
3. Abort: if anything unexpected happens, or 30 minutes pass without recovery, run `terraform apply -var fault=none` in the site's directory.
4. Time box: one hour for both rounds.
5. Roles: who injects the fault and who responds.

If you can find a partner, have them inject the fault while you respond, and don't let them tell you which fault they picked or when. Working alone still gives you the measurements and the practice. Follow the runbook as written even though you know the answer. You're testing the runbook, not yourself.

### 2. Open three terminals

In the first, go to the site's directory in your clone and check it's healthy:

```bash
cd path/to/cloud-engineering-guides/labs/ops/ops-103-game-day
terraform apply -var fault=none
SITE_URL=$(terraform output -raw site_url)
```

The plan should show no changes.

In the second, start steady traffic. CloudFront only reports an error rate for minutes that had requests, so with no traffic there's no metric and no alarm. The lab directory has a script for it, `traffic.sh`:

```bash
#!/usr/bin/env bash
# Request the site every two seconds and print the status code. Ctrl-C to stop.
set -euo pipefail

url=${1:?usage: traffic.sh https://dxxxxxxxxxxxxx.cloudfront.net}

while true; do
  code=$(curl --silent --output /dev/null --write-out '%{http_code}' "$url" || true)
  printf '%s %s\n' "$(date -u +%H:%M:%S)" "$code"
  sleep 2
done
```

Run it from the lab directory:

```bash
./traffic.sh "$(terraform output -raw site_url)"
```

You should see a line every two seconds with the time and `200`. Leave it running.

Keep the third terminal for the responder, with your runbook open beside it.

### 3. Round one: inject

In the first terminal, note the time and break the site:

```bash
date -u +%H:%M:%S
terraform apply -var fault=edge-5xx
```

The plan should show one change, an in-place update to the distribution. The apply takes a few minutes while CloudFront rolls the change out. Somewhere in that time the traffic terminal flips from `200` to `503`. Write down the time of the first `503`. That's when the incident started.

### 4. Round one: detect

Now wait for the email, and don't act until it arrives. The wait is the measurement. The alarm needs two bad minutes out of three, and CloudFront's metrics reach CloudWatch a minute or more behind, so expect several minutes.

Write down the time the email arrives. The gap between the first `503` and the email is your time to detect. Compare it with the 5 minutes in your hypothesis.

If 15 minutes pass with no email, look at the dashboard. A 5xx line well above the threshold with no email means the notification path is broken, so check the subscription as in OPS-101 step 5. A flat 5xx line while the terminal shows `503` means the alarm is watching a different distribution. Either one is a finding for the review.

### 5. Round one: respond

Open the runbook from the link in the email and follow it in the third terminal, exactly as written. Keep a note of the time at each step, and of every place where:

- a command failed or needed editing before it ran
- the expected output didn't match what you saw
- you had to use knowledge that isn't on the page

When the runbook leads you to the cause and its fix, apply the fix it gives. If it's the one from the worked example, that's applying the site's code as it stands, in the first terminal:

```bash
terraform plan
terraform apply
```

With no `-var`, `fault` goes back to its default of `none`. Read the plan before you apply it, as the runbook says. It should show only the function association being removed.

If the runbook doesn't get you there within the abort time in your plan, stop, run the abort command, and record that. A runbook that fails in a game day has done its job by failing here.

### 6. Round one: confirm

Watch the traffic terminal return to `200` and write down the time. Then wait for the alarm to clear:

```bash
aws cloudwatch describe-alarms \
  --region us-east-1 \
  --alarm-name-prefix static-site \
  --query 'MetricAlarms[].{name:AlarmName,state:StateValue}'
```

It reads `OK` after two or three clean minutes, and the recovery email arrives. Don't start round two until it does.

### 7. Round two: a failure the alarm doesn't see

Note the time and inject the second fault:

```bash
date -u +%H:%M:%S
terraform apply -var fault=origin-denied
```

The plan shows the bucket policy being destroyed. Within seconds the traffic terminal shows `403` on every request. The site is completely down. Every visitor gets an Access Denied error.

Wait ten minutes for the email.

It won't come. S3 answers CloudFront with 403, CloudFront passes that to the visitor, and 403 is a 4xx. Your alarm counts 5xx. Open the dashboard (`terraform output -raw dashboard_url` in the monitoring stack) and look at the error rate graph: the 4xx line is at 100% and the 5xx line is flat at zero, well under the threshold drawn across it.

So the site was down for everyone, the alarm stayed quiet, and you only know because you were watching a terminal. In production, the first report would have come from a customer. Finding gaps like this is the main thing a game day is for, and the first round, where everything worked, gave no hint of it.

Fix the site:

```bash
terraform apply -var fault=none
```

The traffic terminal returns to `200` as soon as the policy is back. Stop the traffic script with Ctrl-C.

### 8. Write the review

Write the review while the times are fresh. Copy the template into your repository as `reviews/YYYY-MM-DD-game-day.md` and fill it in for both rounds.

````markdown
# Incident review: SHORT TITLE

| | |
| --- | --- |
| Date | YYYY-MM-DD |
| Author | Who wrote this review |
| Duration | From first user impact to recovery, in minutes |
| Impact | Who was affected and how, with a number if you have one |
| Detected by | Alarm, customer report, someone noticing |

This review is blameless. It describes what happened and what the system made easy or hard. It does not name who made a mistake. Where a person's action matters, describe the action and what they knew at the time.

## Summary

Three or four sentences a colleague from another team could follow. What broke, for how long, what fixed it.

## Timeline

All times in UTC. Include when the fault started, when it was detected, each thing the responder tried, and when users were fine again.

| Time | Event |
| --- | --- |
| HH:MM | Fault introduced |
| HH:MM | Alarm changed to ALARM, email received |
| HH:MM | Responder started on the runbook |
| HH:MM | Cause identified |
| HH:MM | Fix applied |
| HH:MM | Site returned 200 |
| HH:MM | Alarm returned to OK |

## The numbers

| Measure | Value |
| --- | --- |
| Time to detect (fault start to alarm) | |
| Time to acknowledge (alarm to responder starting) | |
| Time to mitigate (responder starting to users fine) | |

## What happened

The technical story in a few paragraphs. What changed, why that produced the symptom users saw, and why the fix worked.

## What went well

Things to keep doing. Be specific: "the runbook's step 2 pointed straight at the cause" is useful, "good teamwork" is not.

## What was hard

Where time was lost. Steps in the runbook that were wrong or unclear, information that was hard to find, alarms that fired late or not at all.

## Where we got lucky

Things that could have made this worse and didn't, for reasons you can't count on next time.

## Actions

Each action has one owner and a date. An action nobody owns won't happen.

| Action | Owner | Due |
| --- | --- | --- |
| | | |
````

Some guidance on filling it in:

Write it blameless even though you were both the cause and the responder. "The operator removed the bucket policy" is a fact. The useful question is what let that change go out and stay unnoticed: nothing reviewed it, and no alarm watches for 4xx.

Round two gives you at least one action for certain: an alarm that would have caught it. Decide what it should watch (`4xxErrorRate`, `TotalErrorRate`, or a synthetic check that fetches the home page and expects 200) and what threshold separates "the site is down" from "someone mistyped a URL". Then give it an owner and a date, even if both are you and tomorrow.

Every note you made in step 5 about the runbook becomes either an edit you make now or a row in the actions table. Update the runbook's "Last tested" date.

Compare your measured times with the hypothesis from step 1, and say plainly whether it held.

Commit the plan, the review and the runbook changes together.

## Verify

The site is healthy and Terraform agrees there's nothing left of the faults:

```bash
curl --silent --output /dev/null --write-out '%{http_code}\n' "$SITE_URL"
terraform plan -var fault=none
```

You want `200` and a plan with no changes.

The alarm's history shows round one as a real detection. Unlike the manual test in OPS-101, the reason given is datapoints crossing the threshold:

```bash
aws cloudwatch describe-alarm-history \
  --region us-east-1 \
  --alarm-name "$(cd ~/ops-lab/monitoring && terraform output -raw alarm_name)" \
  --history-item-type StateUpdate \
  --query 'AlarmHistoryItems[].[Timestamp,HistorySummary]' --output text
```

There should be an `OK to ALARM` and an `ALARM to OK` entry for round one, and nothing at all during round two.

And your repository has a review with a filled-in timeline, three measured times, and at least one action with an owner and a date.

## Cleanup

This removes everything from OPS-101, OPS-102 and OPS-103. Destroy the monitoring first, then the site.

```bash
cd ~/ops-lab/monitoring
terraform destroy

cd path/to/cloud-engineering-guides/labs/ops/ops-103-game-day
terraform destroy
```

The monitoring destroy needs `TF_VAR_distribution_id` and `TF_VAR_alert_email` set, to any value. The site's destroy takes several minutes while CloudFront disables the distribution.

Check nothing is left:

```bash
aws cloudwatch describe-alarms --region us-east-1 \
  --alarm-name-prefix static-site --query 'MetricAlarms[].AlarmName'
aws cloudfront list-distributions \
  --query 'DistributionList.Items[?Comment==`game-day-dev`].Id'
```

Both should print an empty list (the second may print `null`).

## Fault injection on real systems

Flipping a Terraform variable works for a static site because there's so little to break. For systems with compute, AWS Fault Injection Service (FIS) is the tool. It runs experiments from templates: stop a share of the instances in an Auto Scaling group, stop ECS tasks, add latency or packet loss to a subnet, throttle an API. Each template has stop conditions tied to CloudWatch alarms, so the experiment ends itself if the damage goes past what you planned, and FIS bills per action-minute. This lab doesn't build one. The structure you used here carries over unchanged: a hypothesis, a scope, an abort, a measurement, a review.

## Going further

- Do the action from your review: add the alarm that catches round two, then rerun round two and measure time to detect.
- Rerun round one with a partner who hasn't seen your runbook as the responder. Their time to mitigate is a truer number than yours.
- Add a third fault of your own to the Terraform (for example, upload an empty `index.html`) and predict, before running it, whether either alarm will notice. A site that returns 200 with the wrong content is the hardest failure to detect.
- Read the [incident response](./incident-response.md) page's section on severity levels and decide what severity each round would have been at a real company.
- Deploy CTR-103 and design an FIS experiment that stops its one task. Write the hypothesis and stop condition before you look at how to build it.
