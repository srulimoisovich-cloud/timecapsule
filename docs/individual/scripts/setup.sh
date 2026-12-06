#!/usr/bin/env bash
# Creates everything for the cover-pick practice. Run from the repo root.
set -euo pipefail
source scripts/env.sh
aws sts get-caller-identity --query Arn --output text >/dev/null
ACC=$(aws sts get-caller-identity --query Account --output text)
TAGS_IAM='Key=Lab,Value=individual Key=Name,Value=ind-cover-pick'

cat > /tmp/ind-trust.json <<'J'
{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Principal":{"Service":"lambda.amazonaws.com"},"Action":"sts:AssumeRole"}]}
J
cat > /tmp/ind-policy.json <<'J'
{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Action":"rekognition:DetectFaces","Resource":"*"}]}
J

aws iam create-role --role-name $ROLE --assume-role-policy-document file:///tmp/ind-trust.json \
  --description "ind-cover-pick: DetectFaces only, no S3" --tags $TAGS_IAM >/dev/null
aws iam create-policy --policy-name $POLICY --policy-document file:///tmp/ind-policy.json \
  --tags $TAGS_IAM >/dev/null
aws iam attach-role-policy --role-name $ROLE --policy-arn arn:aws:iam::$ACC:policy/$POLICY
aws iam attach-role-policy --role-name $ROLE --policy-arn arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole

aws logs create-log-group --log-group-name $LOGGRP --tags Lab=individual,Name=ind-cover-pick
aws logs put-retention-policy --log-group-name $LOGGRP --retention-in-days 7

(cd lambda && zip -q -j /tmp/ind-cover-pick.zip handler.py)
sleep 10   # new role needs a few seconds to propagate
aws lambda create-function --function-name $FN --runtime python3.12 \
  --role arn:aws:iam::$ACC:role/$ROLE --handler handler.handler \
  --zip-file fileb:///tmp/ind-cover-pick.zip --timeout 30 --memory-size 256 \
  --tags Lab=individual,Name=ind-cover-pick >/dev/null
aws lambda wait function-active-v2 --function-name $FN
echo "ready: $FN"
