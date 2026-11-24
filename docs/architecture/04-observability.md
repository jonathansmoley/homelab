# Observability Data Flow

## Metrics Path

```mermaid
flowchart LR
    subgraph Sources["Metric Sources"]
        HostMetrics[Debian host metrics]
        ServiceMetrics[Core systemd service metrics]
        GuestMetrics[Proxmox project VM metrics]
        AppMetrics[Portfolio application metrics]
        CaddyMetrics[Host Caddy metrics]
    end

    Prom[Host systemd<br/>Prometheus]
    Grafana[Host systemd<br/>Grafana]

    HostMetrics --> Prom
    ServiceMetrics --> Prom
    GuestMetrics --> Prom
    AppMetrics --> Prom
    CaddyMetrics --> Prom
    Prom --> Grafana
```

## Logging Path

```mermaid
flowchart LR
    subgraph Sources["Log Sources"]
        HostLogs[Debian host / systemd]
        CoreLogs[Core host services / systemd journal]
        ProjectLogs[Project VM / Docker workloads]
    end

    Agent[Log shipping agent]
    Loki[Host systemd<br/>Loki]
    Grafana[Host systemd<br/>Grafana]

    HostLogs --> Agent
    CoreLogs --> Agent
    ProjectLogs --> Agent
    Agent --> Loki
    Loki --> Grafana
```

## End-to-End Observability View

```mermaid
flowchart TB
    subgraph Collect["Collection"]
        Exporters[Host service / project / app metrics]
        Agents[Host and project log agents]
    end

    subgraph Store["Host systemd services"]
        Prom[Prometheus]
        Loki[Loki]
    end

    Grafana[Grafana]

    Exporters --> Prom
    Agents --> Loki
    Prom --> Grafana
    Loki --> Grafana
```

## Required Dashboards (MVP)

1. **Infrastructure Health** – Debian host, core services, and Proxmox
   project environments
2. **Project Environment Detail** – per-VM and workload drill-down
3. **Application** – portfolio request rate, latency, errors, and saturation

## Notes

- Prometheus, Grafana, and Loki run as systemd-managed services on the Debian
  host.
- Collect metrics and logs from the host, core services, and project workloads.
- Grafana is the single pane of glass for metrics and logs.
- Avoid collecting secrets or sensitive payloads in logs.
