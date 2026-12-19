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
