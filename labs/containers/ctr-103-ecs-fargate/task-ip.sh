#!/usr/bin/env bash
# Print the public IP of the service's running task.
set -euo pipefail

cluster=$(terraform output -raw cluster_name)
service=$(terraform output -raw service_name)

task_arn=$(aws ecs list-tasks --cluster "$cluster" --service-name "$service" \
  --desired-status RUNNING --query 'taskArns[0]' --output text)

eni_id=$(aws ecs describe-tasks --cluster "$cluster" --tasks "$task_arn" \
  --query "tasks[0].attachments[0].details[?name=='networkInterfaceId'].value" \
  --output text)

aws ec2 describe-network-interfaces --network-interface-ids "$eni_id" \
  --query 'NetworkInterfaces[0].Association.PublicIp' --output text
