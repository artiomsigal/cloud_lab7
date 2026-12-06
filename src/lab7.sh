#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
export AWS_REGION=eu-north-1 AWS_DEFAULT_REGION=eu-north-1 AWS_PAGER=""
topic_name=lab7-reviews
queue_name=lab7-reviews-queue
dlq_name=lab7-reviews-dlq
fn=lab7-review-worker
role=lab7-review-worker-role
log="/aws/lambda/$fn"

account=$(aws sts get-caller-identity --query Account --output text)
topic="arn:aws:sns:$AWS_REGION:$account:$topic_name"
queue_arn="arn:aws:sqs:$AWS_REGION:$account:$queue_name"
dlq_arn="arn:aws:sqs:$AWS_REGION:$account:$dlq_name"
queue="https://sqs.$AWS_REGION.amazonaws.com/$account/$queue_name"
dlq="https://sqs.$AWS_REGION.amazonaws.com/$account/$dlq_name"

preflight() {
    printf 'Region: %s\n' "$AWS_REGION"
    aws lambda get-account-settings --query '{Limits:AccountLimit,Usage:AccountUsage}'
    aws service-quotas list-service-quotas --service-code sns \
        --query 'Quotas[?contains(QuotaName, `Topics`) || contains(QuotaName, `Subscriptions`)].[QuotaName,Value]' --output table
    printf 'SNS topics currently in the region: '
    aws sns list-topics --query 'length(Topics)' --output text
    aws sqs list-queues --queue-name-prefix lab7- --query 'QueueUrls || `[]`' --output json |
        jq 'map(split("/")[-1])'
    aws sns list-topics --query 'Topics[].TopicArn' --output json |
        jq '[.[] | split(":")[-1] | select(startswith("lab7-"))]'
    aws lambda list-functions --query 'Functions[?starts_with(FunctionName, `lab7-`)].FunctionName'
    aws logs describe-log-groups --log-group-name-prefix /aws/lambda/lab7- \
        --query 'logGroups[].logGroupName'
    aws iam list-roles --query 'Roles[?starts_with(RoleName, `lab7-`)].RoleName'
}

publish() {
    local id=$1 rating=$2 text=${3-}
    local body args=()
    if [[ "${3+x}" == x ]]; then
        body=$(jq -nc --arg id "$id" --argjson rating "$rating" --arg text "$text" \
            '{id:$id,rating:$rating,text:$text}')
    else
        body=$(jq -nc --arg id "$id" --argjson rating "$rating" '{id:$id,rating:$rating}')
    fi
    if [[ "${4-}" != no-attribute ]]; then
        args+=(--message-attributes "$(jq -nc --arg rating "$rating" \
            '{rating:{DataType:"Number",StringValue:$rating}}')")
    fi
    printf '%s ' "$id"
    aws sns publish --topic-arn "$topic" --message "$body" "${args[@]}" \
        --subject "Lab 7 review $id" --query MessageId --output text
}

task1() {
    aws sns create-topic --name "$topic_name" --tags Key=Lab,Value=lab7 >/dev/null
    aws sqs create-queue --queue-name "$dlq_name" --tags Lab=lab7 \
        --attributes MessageRetentionPeriod=604800,SqsManagedSseEnabled=true >/dev/null
    local attrs
    attrs=$(jq -nc --arg source "$topic" --arg dlq "$dlq_arn" --arg queue "$queue_arn" '{
        VisibilityTimeout:"30",MessageRetentionPeriod:"345600",ReceiveMessageWaitTimeSeconds:"10",
        SqsManagedSseEnabled:"true",
        RedrivePolicy:({deadLetterTargetArn:$dlq,maxReceiveCount:5}|tojson),
        Policy:({Version:"2012-10-17",Statement:[{
            Effect:"Allow",Principal:{Service:"sns.amazonaws.com"},Action:"sqs:SendMessage",
            Resource:$queue,Condition:{ArnEquals:{"aws:SourceArn":$source}}
        }]}|tojson)
    }')
    aws sqs create-queue --queue-name "$queue_name" --tags Lab=lab7 --attributes "$attrs" >/dev/null
    aws sqs set-queue-attributes --queue-url "$dlq" --attributes "$(jq -nc --arg source "$queue_arn" \
        '{RedriveAllowPolicy:({redrivePermission:"byQueue",sourceQueueArns:[$source]}|tojson)}')"
    aws sns subscribe --topic-arn "$topic" --protocol sqs --notification-endpoint "$queue_arn" \
        --attributes RawMessageDelivery=true >/dev/null
}

queue_settings() {
    aws sqs get-queue-attributes --queue-url "$queue" --attribute-names \
        VisibilityTimeout MessageRetentionPeriod RedrivePolicy ReceiveMessageWaitTimeSeconds SqsManagedSseEnabled |
        jq '.Attributes | .RedrivePolicy |= (fromjson | .deadLetterTargetArn |= split(":")[-1])'
    aws sqs get-queue-attributes --queue-url "$dlq" --attribute-names MessageRetentionPeriod
}

package_worker() {
    local version=$1 dir
    dir=$(mktemp -d)
    if [[ "$version" == strict ]]; then
        sed 's/review.get("text", "")/review["text"]/' worker.py > "$dir/worker.py"
    else
        cp worker.py "$dir/"
    fi
    rm -f worker.zip
    (cd "$dir" && zip -q "$OLDPWD/worker.zip" worker.py)
    rm -f "$dir/worker.py"
    rmdir "$dir"
}

task2() {
    aws logs create-log-group --log-group-name "$log" --tags Lab=lab7
    aws logs put-retention-policy --log-group-name "$log" --retention-in-days 7
    local role_arn
    role_arn=$(aws iam create-role --role-name "$role" --tags Key=Lab,Value=lab7 \
        --assume-role-policy-document '{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Principal":{"Service":"lambda.amazonaws.com"},"Action":"sts:AssumeRole"}]}' \
        --query Role.Arn --output text)
    aws iam put-role-policy --role-name "$role" --policy-name lab7-worker-access \
        --policy-document "$(jq -nc --arg queue "$queue_arn" \
        --arg logs "arn:aws:logs:$AWS_REGION:$account:log-group:$log:log-stream:*" '{
            Version:"2012-10-17",Statement:[
                {Effect:"Allow",Action:["sqs:ReceiveMessage","sqs:DeleteMessage","sqs:GetQueueAttributes"],Resource:$queue},
                {Effect:"Allow",Action:["logs:CreateLogStream","logs:PutLogEvents"],Resource:$logs}
            ]}')"
    package_worker strict
    local error
    for attempt in {1..12}; do
        if error=$(aws lambda create-function --function-name "$fn" --runtime python3.13 \
            --handler worker.lambda_handler --role "$role_arn" --zip-file fileb://worker.zip \
            --timeout 5 --memory-size 128 --tags Lab=lab7 --query State --output text 2>&1); then
            break
        fi
        if [[ "$error" != *"cannot be assumed"* || "$attempt" == 12 ]]; then
            printf '%s\n' "$error" >&2
            return 1
        fi
        sleep 5
    done
    aws lambda wait function-active-v2 --function-name "$fn"
    aws lambda create-event-source-mapping --function-name "$fn" --event-source-arn "$queue_arn" \
        --batch-size 3 --maximum-batching-window-in-seconds 0 --tags Lab=lab7 \
        --query '[UUID,State,BatchSize,MaximumBatchingWindowInSeconds]' --output text
}

update_worker() {
    package_worker fixed
    aws lambda update-function-code --function-name "$fn" --zip-file fileb://worker.zip \
        --query LastUpdateStatus --output text
    aws lambda wait function-updated-v2 --function-name "$fn"
}

logs() {
    aws logs filter-log-events --log-group-name "$log" --query 'events[].message' --output json |
        jq -r '.[] | rtrimstr("\n") | select(test("^received |^r-[0-9]+:|KeyError"))'
}

subscribe_email() {
    aws sns subscribe --topic-arn "$topic" --protocol email --notification-endpoint "$1" \
        --attributes '{"FilterPolicy":"{\"rating\":[{\"numeric\":[\"=\",1]},{\"numeric\":[\"=\",2]}]}","FilterPolicyScope":"MessageAttributes"}' \
        --query 'SubscriptionArn' --output text
}

case "${1:-}" in
    preflight|task1|queue_settings|task2|update_worker|logs) "$1" ;;
    publish|subscribe_email) action=$1; shift; "$action" "$@" ;;
    *) printf 'Usage: %s {preflight|task1|queue_settings|task2|publish|logs|update_worker|subscribe_email}\n' "$0" >&2; exit 2 ;;
esac
