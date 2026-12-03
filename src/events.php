<?php
// Application events (SNS topic EVENTS_TOPIC_ARN).
//
// Instead of doing slow work inside the web request, the server publishes an event and
// answers the user at once. Subscribers do the work in the background: the
// timecapsule-dev-mail queue and the timecapsule-dev-mailer Lambda function write the
// "capsule sealed" notification. The event format is described in docs/events.md.

function events_enabled(): bool
{
    return config('EVENTS_TOPIC_ARN') !== null;
}

function events_client(): Aws\Sns\SnsClient
{
    static $client = null;
    if ($client === null) {
        // Credentials come from the EC2 instance role, like in storage.php.
        $client = new Aws\Sns\SnsClient([
            'version' => '2010-03-31',
            'region' => config('AWS_REGION', 'eu-central-1'),
        ]);
    }
    return $client;
}

// Publish one event. The "type" is also sent as a message attribute, so subscriptions
// can filter on it without reading the body.
function event_publish(string $type, array $data): string
{
    $eventId = bin2hex(random_bytes(16));
    $event = [
        'type' => $type,
        'event_id' => $eventId,
        'occurred_at' => gmdate('Y-m-d\TH:i:s\Z'),
        'version' => 1,
    ] + $data;

    events_client()->publish([
        'TopicArn' => config('EVENTS_TOPIC_ARN'),
        'Message' => json_encode($event, JSON_UNESCAPED_SLASHES | JSON_THROW_ON_ERROR),
        'MessageAttributes' => [
            'type' => ['DataType' => 'String', 'StringValue' => $type],
        ],
    ]);

    return $eventId;
}

// capsule.sealed carries only ids. The mailer reads the title, open time and recipient
// from the database, so no e-mail addresses or capsule contents travel through SNS/SQS.
function event_capsule_sealed(array $capsule): string
{
    return event_publish('capsule.sealed', [
        'capsule_id' => (int) $capsule['id'],
        'user_id' => (int) $capsule['user_id'],
    ]);
}
