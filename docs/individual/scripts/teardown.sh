#!/usr/bin/env bash
# Deletes everything setup.sh created. Safe to re-run: missing items are skipped.
source scripts/env.sh
ACC=$(aws sts get-caller-identity --query Account --output text) || exit 1
aws lambda delete-function --function-name $FN 2>&1 | head -1
aws logs delete-log-group --log-group-name $LOGGRP 2>&1 | head -1
aws iam detach-role-policy --role-name $ROLE --policy-arn arn:aws:iam::$ACC:policy/$POLICY 2>&1 | head -1
aws iam detach-role-policy --role-name $ROLE --policy-arn arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole 2>&1 | head -1
aws iam delete-role --role-name $ROLE 2>&1 | head -1
aws iam delete-policy --policy-arn arn:aws:iam::$ACC:policy/$POLICY 2>&1 | head -1
echo "teardown done"
