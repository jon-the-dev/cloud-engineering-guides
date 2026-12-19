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
