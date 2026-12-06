import json


def lambda_handler(event, context):
    for record in event["Records"]:
        review = json.loads(record["body"])
        review_id = review["id"]
        receive_count = record["attributes"]["ApproximateReceiveCount"]
        print(f"received {review_id} attempt={receive_count} request={context.aws_request_id}")
        text = review.get("text", "")
        print(f"{review_id}: {review['rating']}/5 {text[:20]}")
