#!/usr/bin/env bash
# invoke.sh frame1.jpg frame2.jpg ... : build payload, call the function, print the table
source "$(dirname "$0")/env.sh"
mkdir -p tmp; rm -f tmp/out.json
python3 scripts/make_payload.py tmp/payload.json "$@"
aws lambda invoke --function-name $FN --cli-binary-format raw-in-base64-out \
  --payload fileb://tmp/payload.json tmp/out.json --query '[StatusCode,FunctionError]' --output text || exit 1
python3 scripts/show.py tmp/out.json
