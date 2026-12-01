<?php
// ЛР7: из веб-запроса уходит только сообщение в тему SNS. Строки notifications пишет
// timecapsule-dev-mailer, капсулы по времени открывает timecapsule-dev-opener (docs/events.md).

function events_client(): Aws\Sns\SnsClient
{
    static $client = null;
    return $client ??= new Aws\Sns\SnsClient([
        'version' => 'latest',
        'region'  => config('AWS_REGION', 'eu-central-1'),
    ]);
}

// В теле только номера капсулы и владельца и срок открытия; адрес и текст mailer берёт из базы.
function publish_sealed(array $capsule): void
{
    $body = json_encode([
        'type' => 'capsule.sealed',
        'capsuleId' => (int) $capsule['id'],
        'userId' => (int) $capsule['user_id'],
        'openAt' => $capsule['open_at'], // UTC, e.g. "2027-01-01 09:30:00"
    ], JSON_UNESCAPED_SLASHES);

    events_client()->publish([
        'TopicArn' => config('EVENTS_TOPIC_ARN'),
        'Message' => $body,
    ]);
}
