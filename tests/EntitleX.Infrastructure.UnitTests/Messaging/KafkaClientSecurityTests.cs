using Confluent.Kafka;
using EntitleX.Messaging.Kafka;
using EntitleX.Messaging.Options;

namespace EntitleX.Infrastructure.UnitTests.Messaging;

public sealed class KafkaClientSecurityTests
{
    [Fact]
    public void Defaults_to_plaintext_without_sasl()
    {
        var config = new ProducerConfig().ApplySecurity(new KafkaOptions());

        Assert.Equal(SecurityProtocol.Plaintext, config.SecurityProtocol);
        Assert.Null(config.SaslMechanism);
    }

    [Fact]
    public void Msk_scram_settings_are_applied()
    {
        var config = new ConsumerConfig().ApplySecurity(new KafkaOptions
        {
            SecurityProtocol = "SASL_SSL",
            SaslMechanism = "SCRAM-SHA-512",
            SaslUsername = "entitlex",
            SaslPassword = "pw"
        });

        Assert.Equal(SecurityProtocol.SaslSsl, config.SecurityProtocol);
        Assert.Equal(SaslMechanism.ScramSha512, config.SaslMechanism);
        Assert.Equal("entitlex", config.SaslUsername);
        Assert.Equal("pw", config.SaslPassword);
    }

    [Fact]
    public void Sasl_without_credentials_fails_fast()
    {
        var ex = Assert.Throws<InvalidOperationException>(() => new ProducerConfig().ApplySecurity(new KafkaOptions
        {
            SecurityProtocol = "SaslSsl",
            SaslMechanism = "ScramSha512"
        }));

        Assert.Contains("SaslUsername", ex.Message, StringComparison.Ordinal);
    }

    [Fact]
    public void Unknown_protocol_is_rejected()
    {
        Assert.Throws<InvalidOperationException>(() =>
            new ProducerConfig().ApplySecurity(new KafkaOptions { SecurityProtocol = "tls-please" }));
    }
}
