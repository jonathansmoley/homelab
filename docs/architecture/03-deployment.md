# Deployment & CI/CD Flow

## Pipeline Overview

```mermaid
flowchart LR
    Dev[Developer] -->|git push| GH[GitHub]
    GH --> GHA[GitHub Actions]

    subgraph Pipeline["GitHub Actions Workflow"]
        Lint[Lint]
        Test[Test]
        Build[Build artifact]
        Connect[Authenticate to NetBird]
        Deploy[Deploy to Debian host]
        Verify[Health check]
    end

    GHA --> Lint --> Test --> Build --> Connect --> Deploy --> Verify
    Connect -->|Private network| NB[NetBird hosted network]
    NB --> Host[Bare-metal Debian host]
    Deploy -->|Scoped SSH| Host
    Host --> App[systemd service or approved workload]
```

## Portfolio Deployment Sequence

```mermaid
sequenceDiagram
    participant Dev as Developer
    participant GH as GitHub
    participant GHA as GitHub Actions
    participant NB as NetBird hosted network
    participant Host as Debian host
    participant Caddy as Host Caddy service
    participant App as Host application
    participant DB as Host PostgreSQL
    participant Bao as Host OpenBao

    Dev->>GH: git push
    GH->>GHA: Trigger workflow
    GHA->>GHA: Lint, test, build artifact
    GHA->>NB: Authenticate as authorized peer
    GHA->>Host: Connect over private network
    GHA->>Host: Deploy using scoped SSH
    Host->>App: Start or restart systemd service
    App->>DB: Query / write
    App->>Bao: Fetch authorized secrets
    Caddy->>App: Proxy application requests
    GHA->>App: Health check
    GHA-->>GH: Workflow success / failure
```

## Notes

- Core services are native systemd-managed services on bare-metal Debian 13.
- The portfolio runtime is not yet fixed; choose between native systemd and a
  host container runtime only after reviewing firewall integration.
- GitHub Actions uses NetBird for private connectivity and narrowly scoped
  SSH deployment credentials.
- Keep secrets out of build artifacts and Git; retrieve runtime secrets from
  OpenBao using a dedicated least-privilege identity.
- The portfolio cut-over from its Cloudflare Worker has a separate rollback
  procedure.
