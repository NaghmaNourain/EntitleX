using Confluent.Kafka;
using EntitleX.Messaging.Options;

namespace EntitleX.Messaging.Kafka;

/// <summary>Applies TLS / SASL settings from <see cref="KafkaOptions"/> to any Kafka client config.</summary>
public static class KafkaClientSecurity
{
    public static TConfig ApplySecurity<TConfig>(this TConfig config, KafkaOptions kafka)
        where TConfig : ClientConfig
    {
        ArgumentNullException.ThrowIfNull(config);
        ArgumentNullException.ThrowIfNull(kafka);

        var protocol = ParseEnum<SecurityProtocol>(kafka.SecurityProtocol, nameof(kafka.SecurityProtocol))
            ?? Confluent.Kafka.SecurityProtocol.Plaintext;
        config.SecurityProtocol = protocol;

        if (!string.IsNullOrWhiteSpace(kafka.SslCaLocation))
        {
            config.SslCaLocation = kafka.SslCaLocation;
        }

        var usesSasl = protocol is Confluent.Kafka.SecurityProtocol.SaslSsl or Confluent.Kafka.SecurityProtocol.SaslPlaintext;
        if (!usesSasl)
        {
            return config;
        }

        config.SaslMechanism = ParseEnum<SaslMechanism>(kafka.SaslMechanism, nameof(kafka.SaslMechanism))
            ?? throw new InvalidOperationException(
                $"Messaging:Kafka:SaslMechanism is required when SecurityProtocol is {protocol}.");

        if (string.IsNullOrWhiteSpace(kafka.SaslUsername) || string.IsNullOrWhiteSpace(kafka.SaslPassword))
        {
            throw new InvalidOperationException(
                $"Messaging:Kafka:SaslUsername and SaslPassword are required when SecurityProtocol is {protocol}.");
        }

        config.SaslUsername = kafka.SaslUsername;
        config.SaslPassword = kafka.SaslPassword;
        return config;
    }

    private static TEnum? ParseEnum<TEnum>(string? value, string settingName)
        where TEnum : struct, Enum
    {
        if (string.IsNullOrWhiteSpace(value))
        {
            return null;
        }

        var normalized = value.Replace("_", string.Empty, StringComparison.Ordinal)
            .Replace("-", string.Empty, StringComparison.Ordinal);
        if (Enum.TryParse<TEnum>(normalized, ignoreCase: true, out var parsed))
        {
            return parsed;
        }

        throw new InvalidOperationException(
            $"Messaging:Kafka:{settingName} '{value}' is not valid. Allowed: {string.Join(", ", Enum.GetNames<TEnum>())}.");
    }
}
