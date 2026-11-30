<?php
// Capsule events (LR7). The web app only publishes an event to the SNS topic and answers the
// user at once. Lambda functions do the rest: timecapsule-dev-mailer writes the notification rows,
// timecapsule-dev-opener opens capsules on time. Event formats: docs/events.md.

function sns_client(): Aws\Sns\SnsClient
{
    static $client = null;
    return $client ??= new Aws\Sns\SnsClient([
        'version' => 'latest',
        'region'  => config('AWS_REGION', 'eu-central-1'),
    ]);
}

// Publish capsule.sealed. The body has ids and the open time only: no e-mail address and no text.
// The mailer reads the rest from the database.
function events_publish_capsule_sealed(array $capsule): void
{
    $body = json_encode([
        'type' => 'capsule.sealed',
        'capsuleId' => (int) $capsule['id'],
        'userId' => (int) $capsule['user_id'],
        'openAt' => $capsule['open_at'], // UTC, e.g. "2027-01-01 09:30:00"
    ], JSON_UNESCAPED_SLASHES);

    sns_client()->publish([
        'TopicArn' => config('EVENTS_TOPIC_ARN'),
        'Message' => $body,
    ]);
}
