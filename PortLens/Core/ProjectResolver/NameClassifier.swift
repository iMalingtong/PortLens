import Foundation

/// P2 seed classifier: executable/command-name evidence only.
/// P3 extends this with command line, working directory and build metadata.
/// Category is display information, never an authorization for signals.
enum NameClassifier {
    private static let developmentNames: Set<String> = [
        "java", "node", "npm", "yarn", "pnpm", "bun", "deno",
        "python", "python3", "ruby", "rails", "puma", "go", "air",
        "php", "artisan", "dotnet", "cargo", "vite", "next", "nuxt",
        "webpack", "esbuild", "tsx", "ts-node", "nodemon", "flask",
        "uvicorn", "gunicorn", "hypercorn", "django", "manage.py",
    ]

    private static let infrastructureNames: Set<String> = [
        "mysqld", "mariadbd", "redis-server", "redis-sentinel",
        "postgres", "postmaster", "mongod", "memcached", "nginx",
        "httpd", "apache2", "caddy", "traefik", "rabbitmq-server",
        "beam.smp", "nacos", "minio", "etcd", "consul", "clickhouse",
        "elasticsearch", "opensearch", "zookeeper", "kafka",
        "prometheus", "grafana", "influxd", "mosquitto", "named",
        "dnsmasq", "squid", "haproxy", "vault",
    ]

    private static let containerPrefixes: [String] = [
        "com.docker", "docker-proxy", "dockerd", "containerd",
        "vpnkit", "podman", "vfkit", "qemu-system",
    ]

    static func category(forCommand command: String) -> ServiceCategory {
        let base = baseName(command).lowercased()
        if containerPrefixes.contains(where: { base.hasPrefix($0) }) {
            return .container
        }
        if developmentNames.contains(base) {
            return .development
        }
        if infrastructureNames.contains(base) {
            return .infrastructure
        }
        return .other
    }

    private static func baseName(_ command: String) -> String {
        let trimmed = command.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return command }
        if trimmed.hasPrefix("/") || trimmed.contains("/") {
            return (trimmed as NSString).lastPathComponent
        }
        return trimmed
    }
}