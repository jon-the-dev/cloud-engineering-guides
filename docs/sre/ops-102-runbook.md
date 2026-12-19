# OPS-102: Write a runbook

An alarm tells someone that something is wrong. A runbook tells them what to do about it. You write one for the 5xx alarm from OPS-101, test every command in it, and link it from the alarm so it arrives in the same email as the alert.

## Objectives

- Write a runbook from a template that someone half awake can follow
- Test a runbook's commands against the live system
- Keep the runbook in version control and link it from the alarm with Terraform

## Prerequisites

- [OPS-101](./ops-101-dashboard-alarm.md), with the site and the monitoring stack still running
- A git repository you can push to on GitHub, for example your fork of this repo
- Code: [`labs/ops/ops-102-runbook`](https://github.com/jon-the-dev/cloud-engineering-guides/tree/main/labs/ops/ops-102-runbook)

[On-call practices](./oncall-practices.md) and [Incident response](./incident-response.md) cover the wider process a runbook sits inside.

## Cost

$0.00. You change one alarm's description and create nothing new.

## What makes a runbook usable at 3am

Picture the reader: woken by a phone, on a laptop in the dark, possibly new to this system, certainly not at their sharpest. Everything below follows from that.

1. It's one click from the alert. If the reader has to search a wiki, the runbook might as well not exist.
2. It opens by saying what users are experiencing, in a sentence, so the reader knows how much to hurry.
3. The first steps are commands to copy and paste, complete, with the expected output beside them. No "check the logs". Which logs, with which command, looking for what?
4. Steps come before explanations. Background on how the system works belongs in a design doc, linked at the bottom.
5. It tells the reader when to stop and call someone, and who. People hesitate to escalate, so a written threshold ("20 minutes without progress") makes the decision for them.
6. It's been run. A runbook nobody has followed end to end has bugs in it, the same as untested code. Give it a "last tested" date and treat an old date as a warning.
7. It lives in git next to the code it describes, so a change to the system and the change to its runbook can go in the same pull request.

A runbook is also a to-do list for automation. A step that's always the same command with no decision in it is a script waiting to be written. [Toil and automation](./toil-automation.md) covers how to choose which to automate first.

## Steps

### 1. Copy the template

In your repository, create `runbooks/cloudfront-5xx.md` and paste in the template:

````markdown
# Runbook: ALARM NAME

| | |
| --- | --- |
| Alarm | Exact alarm name as it appears in the notification |
| Service | What the alarm watches, and its address |
| Severity | Page now, or handle in working hours |
| Owner | Team or rota that maintains this runbook |
| Last tested | Date someone last followed these steps end to end |

## What this alarm means

One or two sentences in plain words. What are users experiencing while this alarm is firing?

## First five minutes

Numbered steps, one action each, with the exact command to copy. The first step confirms the problem is real. Nothing here should need a decision.

1.  Step

    ```bash
    command
    ```

    What you expect to see, and what it means if you see something else.

## Find the cause

A short list of the causes that have happened or are likely, most likely first. For each: how to check for it, and which fix applies.

| Check | Command | If true |
| --- | --- | --- |
| What to look for | `command` | Go to fix A |

## Fixes

### Fix A: short name

Exact commands. Say how long it takes to work and how to tell it worked.

## Confirm recovery

The command and the result that mean users are fine again, and how long to keep watching before you stand down.

## Escalate

Who to contact, how, and after how long without progress. Include what to tell them.

## After the incident

What to record and where, and who writes the review.
````

### 2. Fill in the top and the meaning

Take the alarm name from the monitoring stack, exactly as it will appear in the email:

```bash
cd ~/ops-lab/monitoring
terraform output -raw alarm_name
```

Then write "What this alarm means" from the alarm's own settings. Open `main.tf` and turn the threshold, period and datapoints into one sentence about what a visitor sees. Say what the alarm does not cover as well. This one counts 5xx responses only, so a site returning 403 to everyone won't trip it. The person on call should know that before they trust a quiet inbox.

### 3. Write the first five minutes

Work out the steps by doing them. With the site healthy, run each command you think a responder needs and keep the ones whose output would tell you something during an outage:

```bash
export AWS_REGION=us-east-1
DIST_ID="$TF_VAR_distribution_id"   # exported in OPS-101
SITE_URL="https://$(aws cloudfront get-distribution --id "$DIST_ID" \
  --query 'Distribution.DomainName' --output text)"

curl --silent --output /dev/null --write-out '%{http_code}\n' "$SITE_URL"
curl --silent --include "$SITE_URL" | head -n 20
aws cloudfront get-distribution --id "$DIST_ID" \
  --query 'Distribution.{status:Status,lastModified:LastModifiedTime}'
```

Put the commands in the runbook with the real values written in. A responder shouldn't have to find a distribution ID before they can start. For each step, write what a healthy answer looks like, since you can see one right now, and what a bad one would mean.

Order the steps so the first one confirms the problem is real and the next ones narrow down where it is. Put "tell people you're on it" in the first five minutes too. It takes ten seconds and stops three other people from starting the same investigation.

### 4. Write the causes and fixes

List the ways this site could return 5xx, most likely first, with a command that checks each. For a static site behind CloudFront the list is short: something attached to the distribution is failing, the origin setting is wrong, somebody changed something outside Terraform, or AWS has a problem.

For each cause, write the fix as commands. This site is built with Terraform, so the honest fix for almost everything is "apply the last good configuration", and the runbook should say that plainly and warn against console edits that the next apply will undo.

### 5. Finish the remaining sections

Fill in "Confirm recovery" with the command that proves visitors are fine and the one that shows the alarm back in `OK`. Fill in "Escalate" with a real name or rota and a time limit. If you're working alone, write who you'd call at a real job (a team lead, the AWS support plan) so the habit is there.

### 6. Test it cold

Close this page. Open only your runbook and follow it from the top against the healthy site, copying each command exactly. Fix every command that fails, every step that assumed something you didn't write down, and every place you had to think. Then set the "Last tested" date.

A better test is to hand it to someone who hasn't seen the system and watch them follow it without helping.

### 7. Commit and link it from the alarm

```bash
git add runbooks/cloudfront-5xx.md
git commit -m "Add runbook for CloudFront 5xx alarm"
git push
```

Open the file on GitHub and copy its address. Then point the alarm at it. The monitoring stack already takes the link as a variable:

```bash
cd ~/ops-lab/monitoring
export TF_VAR_runbook_url="https://github.com/YOUR-USER/YOUR-REPO/blob/main/runbooks/cloudfront-5xx.md"
terraform apply
```

You need `TF_VAR_distribution_id` and `TF_VAR_alert_email` set as they were in OPS-101. The plan should show one change, an in-place update to the alarm's description.

A private repository is fine as long as everyone on call can sign in to it from wherever they'll be when the alarm fires.

## Verify

The alarm's description carries your link:

```bash
aws cloudwatch describe-alarms \
  --region us-east-1 \
  --alarm-names "$(terraform output -raw alarm_name)" \
  --query 'MetricAlarms[0].AlarmDescription' --output text
```

Then test the whole path the way a responder would meet it. Fire the alarm by hand:

```bash
aws cloudwatch set-alarm-state \
  --region us-east-1 \
  --alarm-name "$(terraform output -raw alarm_name)" \
  --state-value ALARM \
  --state-reason "Testing the runbook link"
```

Open the email on your phone, follow the link, and check that you land on your runbook and can read it on that screen. If the link needs a sign-in you don't have on that device, you've found a problem worth fixing today.

## A worked example

Compare yours with the filled-in runbook in the lab directory. Yours doesn't need to match. Check that yours answers the same questions.

````markdown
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
````

## Cleanup

Nothing new to remove. Keep the site and the monitoring stack for OPS-103, which ends with the cleanup for all three labs.

## Going further

- Take the first step that is always the same command and turn it into a script in the same directory as the runbook. Link the script from the step.
- Add a runbook for a different failure, such as the site serving stale content after a deploy, and notice which sections you can reuse.
- Add a check to your pull request pipeline that fails when an alarm in Terraform has no `Runbook:` link in its description.
