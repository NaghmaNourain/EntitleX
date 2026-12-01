namespace EntitleX.Messaging.Options;

public sealed class MessagingOptions
{
    public const string SectionName = "Messaging";

    public SqsOptions Sqs { get; set; } = new();

    public KafkaOptions Kafka { get; set; } = new();

    public OutboxOptions Outbox { get; set; } = new();

    public FulfillmentOptions Fulfillment { get; set; } = new();
}

public sealed class SqsOptions
{
    /// <summary>Empty = real AWS (default credential chain). LocalStack URL in Development only.</summary>
    public string ServiceUrl { get; set; } = string.Empty;

    public string Region { get; set; } = "us-east-1";

    public string AccessKey { get; set; } = string.Empty;

    public string SecretKey { get; set; } = string.Empty;

    public string FulfillmentQueueName { get; set; } = "entitlex-fulfillment";

    public string FulfillmentDlqName { get; set; } = "entitlex-fulfillment-dlq";

    /// <summary>SQS visibility timeout in seconds for in-flight messages.</summary>
    public int VisibilityTimeoutSeconds { get; set; } = 30;

    public int WaitTimeSeconds { get; set; } = 10;

    public int MaxNumberOfMessages { get; set; } = 5;
}

public sealed class KafkaOptions
{
    public string BootstrapServers { get; set; } = "localhost:9092";

    public string ClientId { get; set; } = "entitlex";

    /// <summary>
    /// Kafka <c>security.protocol</c>: <c>Plaintext</c> (local Compose), <c>Ssl</c>, <c>SaslPlaintext</c>
    /// or <c>SaslSsl</c> (Amazon MSK with SCRAM). Case-insensitive.
    /// </summary>
    public string SecurityProtocol { get; set; } = "Plaintext";

    /// <summary>SASL mechanism when <see cref="SecurityProtocol"/> is SASL: <c>ScramSha512</c> (MSK), <c>ScramSha256</c> or <c>Plain</c>.</summary>
    public string? SaslMechanism { get; set; }

    /// <summary>SASL username. Supply via Secrets Manager / env (<c>Messaging__Kafka__SaslUsername</c>), never appsettings.</summary>
    public string? SaslUsername { get; set; }

    /// <summary>SASL password. Supply via Secrets Manager / env (<c>Messaging__Kafka__SaslPassword</c>), never appsettings.</summary>
    public string? SaslPassword { get; set; }

    /// <summary>Optional CA bundle path for TLS. Leave empty to use the system trust store (sufficient for MSK).</summary>
    public string? SslCaLocation { get; set; }

    public string CloudShieldCommandsTopic { get; set; } = "cloudshield.license-extension.commands";

    public string NetworkGuardCommandsTopic { get; set; } = "networkguard.license-extension.commands";

    public string ProviderResultsTopic { get; set; } = "entitlex.provider.results";

    /// <summary>Dead-letter topic for poison provider-result messages after MaxProcessAttempts.</summary>
    public string ProviderResultsDlqTopic { get; set; } = "entitlex.provider.results.dlq";

    public string FulfillmentConsumerGroup { get; set; } = "entitlex-fulfillment";

    public string ProviderResultsConsumerGroup { get; set; } = "entitlex-orchestrator-results";

    public string CloudShieldConsumerGroup { get; set; } = "cloudshield-commands";

    public string NetworkGuardConsumerGroup { get; set; } = "networkguard-commands";

    /// <summary>After this many consecutive handle failures for one offset, publish to DLQ and commit.</summary>
    public int ProviderResultsMaxProcessAttempts { get; set; } = 5;
}

public sealed class OutboxOptions
{
    public int BatchSize { get; set; } = 20;

    public int PollIntervalMilliseconds { get; set; } = 1000;

    public int LockDurationSeconds { get; set; } = 30;

    public int MaxAttempts { get; set; } = 8;

    public int BaseRetryDelaySeconds { get; set; } = 2;

    public int MaxRetryDelaySeconds { get; set; } = 300;
}

public sealed class FulfillmentOptions
{
    public int IdleDelayMilliseconds { get; set; } = 500;

    /// <summary>
    /// When true, run the legacy SQS→Kafka fulfillment dispatcher (for in-flight
    /// backlog). Prefer Messaging:Fulfillment:PreferDirectKafka=true instead.
    /// </summary>
    public bool EnableSqsDispatcher { get; set; }

    /// <summary>How often to extend SQS visibility while processing a message.</summary>
    public int VisibilityHeartbeatSeconds { get; set; } = 10;
}
