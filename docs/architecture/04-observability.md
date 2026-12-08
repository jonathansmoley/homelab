# Observability Data Flow

## Metrics Path

```mermaid
flowchart LR
    HostMetrics[Debian host metrics]
    ServiceMetrics[Core systemd service metrics]
    AppMetrics[Host application metrics]
    CaddyMetrics[Caddy metrics]

    Prom[Host systemd<br/>Prometheus]
    Grafana[Host systemd<br/>Grafana]

    HostMetrics --> Prom
    ServiceMetrics --> Prom
    AppMetrics --> Prom
    CaddyMetrics --> Prom
    Prom --> Grafana
```

## Logging Path

```mermaid
flowchart LR
    HostLogs[Debian host / systemd]
    CoreLogs[Core host service journals]
    AppLogs[Host application logs]

    Agent[Log shipping agent]
    Loki[Host systemd<br/>Loki]
    Grafana[Host systemd<br/>Grafana]

    HostLogs --> Agent
    CoreLogs --> Agent
    AppLogs --> Agent
    Agent --> Loki
    Loki --> Grafana
```

## End-to-End Observability View

```mermaid
flowchart TB
    Exporters[Host service and application metrics]
    Agents[Host log agents]
    Prom[Prometheus]
    Loki[Loki]
    Grafana[Grafana]

    Exporters --> Prom
    Agents --> Loki
    Prom --> Grafana
    Loki --> Grafana
```

## Required Dashboards (MVP)

1. **Infrastructure Health** – Debian host and core-service health
2. **Application** – portfolio request rate, latency, errors, and saturation

## Notes

- Prometheus, Grafana, and Loki are planned as systemd-managed host services.
- Collect metrics and logs from the host, core services, Caddy, Ollama, and
  application workloads.
- Grafana is the single pane of glass for metrics and logs.
- Avoid collecting secrets or sensitive payloads in logs.
