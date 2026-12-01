using Microsoft.AspNetCore.HttpOverrides;
using Microsoft.Extensions.Configuration;

namespace EntitleX.Api.Infrastructure;

/// <summary>
/// Trust <c>X-Forwarded-For</c> / <c>X-Forwarded-Proto</c> from the load balancer (AWS ALB terminates TLS
/// and forwards plain HTTP). Without this, <c>UseHttpsRedirection</c> sees every request as HTTP and
/// redirect-loops, and logs/rate limiting see the ALB node IP instead of the client.
/// </summary>
public static class ForwardedHeadersExtensions
{
    public const string SectionName = "ForwardedHeaders";

    public static IServiceCollection AddEntitleXForwardedHeaders(
        this IServiceCollection services,
        IConfiguration configuration)
    {
        var section = configuration.GetSection(SectionName);
        var knownNetworks = section.GetSection("KnownNetworks").Get<string[]>() ?? [];

        services.Configure<ForwardedHeadersOptions>(options =>
        {
            options.ForwardedHeaders = ForwardedHeaders.XForwardedFor | ForwardedHeaders.XForwardedProto;
            options.ForwardLimit = section.GetValue<int?>("ForwardLimit") ?? 1;

            // Only proxies inside the configured CIDRs (e.g. the VPC) are trusted. Loopback stays trusted
            // by default so local reverse proxies (nginx in Compose) keep working.
            foreach (var cidr in knownNetworks.Where(c => !string.IsNullOrWhiteSpace(c)))
            {
                options.KnownIPNetworks.Add(System.Net.IPNetwork.Parse(cidr.Trim()));
            }
        });

        return services;
    }
}
