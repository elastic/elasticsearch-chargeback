# Chargeback Serverless integration overview

> [!IMPORTANT]
> **Install and upgrade from Kibana Integrations (`0.2.0`)**: **Chargeback Serverless** (`chargeback_serverless` **`0.2.0`**, Serverless `^9.7.0`) is published in the Elastic Package Registry and runs in **Agentless deployment mode (default, beta)** or on a Fleet-managed **Elastic Agent (`9.2.0+`)**. Install and upgrade it directly from **Project settings -> Management -> Integrations -> Chargeback Serverless** (or search **Integrations** in Kibana) by following [Add an integration to an Elastic Agent policy](https://www.elastic.co/docs/reference/fleet/add-integration-to-policy#add-integration-to-policy-steps). Active package source and current documentation live in [`elastic/integrations/packages/chargeback_serverless`](https://github.com/elastic/integrations/tree/main/packages/chargeback_serverless). The published Kibana integration provisions `lookup`-mode destination indices automatically.
>
> Initial publication to the Elastic Package Registry reset package versioning from internal `0.3.x`/`0.4.0` pre-releases to `0.1.0`, so **`0.2.0`** in Kibana Integrations supersedes `chargeback_serverless-0.4.0.zip` in this repository. The pre-release `.zip` assets and manual setup notes below are retained for historical reference.

## Current Published Release (`0.2.0` in Kibana Integrations)

- **Version & Hub Requirement**: **`0.2.0`** (`conditions.kibana.version: "^9.7.0"`), installed on an **Elasticsearch** or **Observability Complete** Elastic Cloud Serverless project (monitors and attributes all project types including **Observability Logs Essentials** and **Security**).
- **Agentless (default, beta) & Optional Elastic Agent (`9.2.0+`)**: Zero-infrastructure Agentless collectors run by default; Fleet-managed Elastic Agent (`9.2.0+`) remains available when private HTTP proxies, custom SSL certificates, or local request tracing are needed.
- **Dual Data Input & Opt-In ESS Billing Aliases**: Reads both native `metrics-chargeback_serverless.*` streams and legacy `metrics-ess_billing.billing-*` / `metrics-ess_billing.credits-*` / `monitoring-indices*` streams without double-counting (preferring native per `(day, project_id)` bucket). Supports opt-in compatibility aliases (`metrics-ess_billing.billing-chargeback` -> `serverless_billing_cost_lookup-2`, `metrics-ess_billing.credits-chargeback` -> `serverless_billing_credits_lookup-1`) for stock ESS Billing dashboards.
- **Dynamic Configuration & Credit Tracking (10 Transforms, 365-Day Retention)**: Adds `serverless_chargeback_conf_lookup` (`sync_fleet_config`, `config_owner_id`, `config_effective_from`, or manual `_update/config`) and two-stage prepaid credit commitment tracking (`serverless_billing_credits_lines` -> `serverless_billing_credits_lookup`, `collect_ess_credits`). Dedicated `data_stream/lookup` with `routing_rules.yml` and package-level `lifecycle.yml` (`365d`). Upgrading from `0.1.0` -> `0.2.0` provisions `-2` destinations for the 7 existing lookups with `move_on_creation: true` alias cutover and `-1` carryover.
- **Least-Privilege Scoped Keys or Unified Cloud API Key**: Supports scoped Elasticsearch API keys (`hub_es_api_key`, `project_api_keys`) or a single unified `cloud_api_key`.
- **5 Linked ES\|QL Dashboards & 5 Alerting Rule Templates**: All 5 dashboards plus 4 FinOps spend/spike/data-trust alerts (with normalised per-currency aggregation) and 1 operational alert (**`[Chargeback Serverless] Transform health & lookup freshness`**).

## Quick start: Published Integration, Historical Backfill & Pre-Release Reference

- **Published Kibana Integration (`0.2.0`)**: Open **Integrations** in Kibana on your Serverless FinOps hub project (**Project settings -> Management -> Integrations** or global search), search for **Chargeback Serverless**, and deploy in **Agentless mode (default, beta)** or attach to an Elastic Agent (`9.2.0+`) policy ([Add an integration to an Elastic Agent policy](https://www.elastic.co/docs/reference/fleet/add-integration-to-policy#add-integration-to-policy-steps)).
- **If you want to backfill historical usage**: Run [`python3 scripts/run_chargeback_serverless_collector.py --usage-only`](../../scripts/run_chargeback_serverless_collector.py) to project historical per-project usage snapshots without overwriting live billing data.
- **Historical Pre-Release `.zip` Workflow (`0.4.0`)**:
  1. Pre-create the lookup index templates in Kibana Dev Tools (`"index.mode": "lookup"`), upload the archived package [`assets/dist/chargeback_serverless-0.4.0.zip`](assets/dist/chargeback_serverless-0.4.0.zip) in Kibana (**Project settings -> Management -> Integrations -> Upload integration**), and attach it to a dedicated **`Chargeback Serverless Policy`**.
  2. See **Part 1** of [Install and configure Chargeback Serverless](Instructions.md) for the historical step-by-step `.zip` walkthrough.
- **Maintainer / Local E2E CLI Deployment**:
  - [`./scripts/deploy_chargeback_serverless.sh`](../../scripts/deploy_chargeback_serverless.sh) automates template creation, local `.zip` upload, transform provisioning, policy creation, historical backfill, and E2E verification from a Python `venv` (`pip install pyyaml`).

## Historical Pre-Release Overview (`0.4.0` Archive)

The historical pre-release **Chargeback Serverless** package (`chargeback_serverless` `0.4.0`) documented below provides native FinOps cost attribution and workload showback for **Elastic Cloud Serverless** organisations. Running on a Serverless FinOps hub project through a Fleet-managed Elastic Agent (or the standalone Python backfill collector), the integration uses an Elastic Cloud API key to collect organisation-wide Serverless billing history (including deleted projects) and per-project data stream, index, AI model, and Synthetics telemetry.

## How Chargeback Serverless works

Chargeback Serverless collects billing and usage telemetry once per day after `02:00 UTC` for completed calendar days up to yesterday (`D-1` UTC), enriches the records through seven Fleet-managed Elasticsearch transforms into `LOOKUP`-mode indices, and visualizes costs across five linked Kibana dashboards using Elasticsearch Query Language (ES|QL) `LOOKUP JOIN` queries.

```mermaid
flowchart LR
    subgraph Cloud["Elastic Cloud Organization"]
        BillingAPI["Elastic Cloud Billing API<br/>(GET /api/v2/billing/organizations/{org_id}/costs/instances)<br/>Active + deleted projects"]:::navy
        CtrlPlane["Control Plane Discovery<br/>(/api/v1/serverless/projects)<br/>All Serverless project types"]:::navy
        Projects["Serverless Projects<br/>(GET /_cat/indices, .inference,<br/>.synthetics-monitors-*)"]:::navy
    end

    subgraph Agent["Elastic Agent (CEL Input)"]
        BStream["billing stream<br/>metrics-chargeback_serverless.billing-*<br/>(365d retention)"]:::blue
        UStream["usage stream<br/>metrics-chargeback_serverless.usage-*<br/>(365d retention)"]:::blue
    end

    subgraph Transforms["7 Fleet-Managed Lookup Transforms (365d retention)"]
        L1["serverless_billing_cost_lookup<br/>Daily SKU cost & classification"]:::mint
        L2["serverless_billing_realized_pool_lookup<br/>Allocatable SKU pools by workload"]:::mint
        L3["serverless_project_contribution_lookup<br/>Project totals"]:::mint
        L4["serverless_datastream_contribution_lookup<br/>Data stream & namespace shares"]:::mint
        L5["serverless_ai_model_contribution_lookup<br/>AI & ML endpoint shares"]:::mint
        L6["serverless_synthetics_monitor_contribution_lookup<br/>Browser & ping monitor shares"]:::mint
        L7["serverless_project_status_lookup<br/>Project harvest audit registry"]:::mint
    end

    subgraph Kibana["Kibana FinOps Experience"]
        Dash["5 Linked ES|QL Dashboards"]:::pink
        Rules["10 FinOps Spend & Data Trust<br/>ES|QL Alerting Rules"]:::pink
    end

    BillingAPI --> BStream
    CtrlPlane --> BStream & UStream
    Projects --> UStream
    BStream --> L1 & L2
    UStream --> L3 & L4 & L5 & L6 & L7
    L1 & L2 & L3 & L4 & L5 & L6 & L7 --> Dash & Rules

    classDef navy fill:#153385,stroke:#153385,color:#FFFFFF
    classDef blue fill:#0B64DD,stroke:#0B64DD,color:#FFFFFF
    classDef mint fill:#48EFCF,stroke:#153385,color:#1C1E23
    classDef yellow fill:#FEC514,stroke:#153385,color:#1C1E23
    classDef pink fill:#F04E98,stroke:#153385,color:#FFFFFF
```

### Key capabilities

- **Single unified Elastic Cloud API key (`cloud_api_key`)**: One API key configured with Organization role **`Billing Admin`** and **Cloud resource access** (`Cloud, Elasticsearch, and Kibana API`) across `Elasticsearch`, `Observability`, and `Security` project types collects organization-wide Serverless billing history (including deleted projects via `GET /api/v2/billing/organizations/{org_id}/costs/instances`), dynamically discovers all active Serverless projects (`elasticsearch`, `observability`, `security`, and future project types), and harvests usage telemetry (`GET /_cat/indices`, `_ml/trained_models/_stats`, `_inference`, and `.ds-synthetics-*`) from each project.
- **Serverless-only billing focus**: Automatically filters out Elastic Cloud Hosted (ECH) deployment SKUs (`Cloud-Enterprise_*`, `.es.datahot`, etc.) so decommissioned or parallel Hosted clusters do not skew Serverless cost allocation into unallocatable `other` spend.
- **Exact SKU-to-workload pool reconciliation**: Unlike Hosted clusters that blend indexing, querying, and storage across shared node hardware, Elastic Cloud Serverless bills separate Stock Keeping Units (SKUs) for each resource driver:
  - **Indexing pool (`ingest-vcu` SKUs)**: Allocated across data streams and indices proportionally by indexing time (`indexing.index_time` harvested from `GET /_cat/indices`), with proportional fallback to storage size (`store_size_bytes` / `dataset.size`) when indexing time is zero.
  - **Search and query pool (`search-vcu` SKUs)**: Allocated across data streams and indices proportionally by query execution time (`search.query_time` harvested from `GET /_cat/indices`), with proportional fallback to storage size (`store_size_bytes` / `dataset.size`) when query time is zero.
  - **Storage pool (`retained` SKUs)**: Allocated across data streams and indices by daily `store_size_bytes`.
  - **AI and Machine Learning pool (`ml-vcu` and inference SKUs)**: Allocated across `.inference` endpoints and models in `serverless_ai_model_contribution_lookup` (attributing dedicated `ai_ecu * rate` for projects with dedicated AI SKUs, with an explicitly badged shared `search-vcu` fallback only when `ai_ecu == 0` and model inferences are active).
  - **Synthetics pools (`observability-synthetic-executions` and `observability-synthetic-pings` SKUs)**: Allocated across `browser` monitors (`synthetics_executions_ecu`) and lightweight (`http`, `icmp`, `tcp`, `dns`) monitors (`synthetics_pings_ecu`) in `serverless_synthetics_monitor_contribution_lookup`, with independent sub-pool fallback (`billing-derived-browser` and `billing-derived-lightweight`).

> [!NOTE]
> Telemetry metrics from `GET /_cat/indices` (`indexing.index_time`, `search.query_time`) and `_ml/trained_models/_stats` (`inference_count`) are cumulative lifetime counters per backing index or model. Allocating daily VCU pools by each data stream's relative share of these counters cancels out snapshot frequency and avoids negative deltas. If indexing or query time across a project is zero, dashboards automatically fall back to proportional storage allocation (`dataset.size`).

- **Automatic 365-day retention**: Both raw metrics data streams (`metrics-chargeback_serverless.billing-*` and `metrics-chargeback_serverless.usage-*`) and all seven lookup transforms enforce a 365-day retention policy (`data_retention: "365d"` and `retention_policy.time.max_age: 365d`).
- **Zero plaintext secret indices**: All credentials reside exclusively in the encrypted Kibana Fleet integration policy (`secret: true`). No API keys are stored in Elasticsearch indices.

## Dashboards

The package installs five linked Kibana dashboards with a shared top navigation bar:

| Dashboard title | Purpose |
| --- | --- |
| **`[Chargeback Serverless] Billing Components Overview`** | Reconciles your organization's full Elastic Cloud invoice across active and deleted projects, SKU line items, cost categories, and allocatable versus unallocatable spend. |
| **`[Chargeback Serverless] Usage & Cost Allocation`** | Attributes Indexing, Query, Storage, AI, and Synthetics SKU pools across projects, data stream types (`ds_type`), datasets (`ds_dataset`), namespaces (`ds_namespace`), and individual data streams/indices. |
| **`[Chargeback Serverless] AI & Machine Learning`** | Breaks down AI and Machine Learning (ML) Virtual Compute Unit (VCU) consumption by project, task type, model provider, and `.inference` endpoint. |
| **`[Chargeback Serverless] Synthetics`** | Tracks Synthetics spend and check volume by monitor type (`browser`, `http`, `icmp`, `tcp`, `dns`), monitor name, namespace, and project. |
| **`[Chargeback Serverless] Configuration`** | Displays active currency settings configured in the Fleet policy, step-by-step setup documentation, and the live project harvest audit registry (`serverless_project_status_lookup`). |

## Prebuilt FinOps alerting rules

Chargeback Serverless includes 10 ES|QL alerting rule templates in [`assets/kibana/alerting_rule_template/`](assets/kibana/alerting_rule_template/) with second-line `EVAL` threshold and filter variables that you can instantiate in Kibana (**Stack Management → Rules → Create rule**, searching for `[Chargeback Serverless]`):

1. **`[Chargeback Serverless] Total daily spend threshold exceeded`**: Alerts when total organization daily spend exceeds `threshold_spend` (default `1000.0`).
2. **`[Chargeback Serverless] Rolling 30-day total spend budget exceeded`**: Alerts when cumulative 30-day spend exceeds `threshold_budget` (default `25000.0`).
3. **`[Chargeback Serverless] Cost category daily spend threshold exceeded`**: Alerts when any `cost_category` matching `filter_category` exceeds `threshold_spend` (default `300.0`).
4. **`[Chargeback Serverless] Workload driver daily spend threshold exceeded`**: Alerts when Indexing, Query, Storage, AI, or Synthetics spend matching `filter_driver` exceeds `threshold_spend` (default `250.0`).
5. **`[Chargeback Serverless] Project daily spend threshold exceeded`**: Alerts when any single project matching `filter_project` exceeds `threshold_spend` (default `200.0`).
6. **`[Chargeback Serverless] Project daily spend spike vs. 7-day baseline`**: Alerts when a project's daily spend increases by more than `threshold_pct_increase` (default `50.0%`) over its 7-day baseline and exceeds `min_daily_spend` (default `25.0`).
7. **`[Chargeback Serverless] Namespace attributed daily spend threshold exceeded`**: Alerts when any `ds_namespace` matching `filter_namespace` exceeds `threshold_spend` (default `100.0`).
8. **`[Chargeback Serverless] AI model attributed daily spend threshold exceeded`**: Alerts when any `.inference` model matching `filter_model` exceeds `threshold_spend` (default `50.0`).
9. **`[Chargeback Serverless] Synthetics monitor attributed daily spend threshold exceeded`**: Alerts when any Synthetics monitor matching `filter_monitor` exceeds `threshold_spend` (default `25.0`).
10. **`[Chargeback Serverless] Data trust & project harvest health issue`**: Alerts when any discovered Serverless project fails usage harvesting (`last_status != "ok"`) or unallocated spend exceeds `threshold_unallocated_spend` (default `100.0`) and `threshold_unallocated_pct` (default `25.0%`).

## Package assets in this directory

| Path | Description |
| --- | --- |
| [`assets/dist/chargeback_serverless-0.4.0.zip`](assets/dist/chargeback_serverless-0.4.0.zip) | Prebuilt Fleet integration package ready to upload in Kibana (**Management → Integrations → Upload integration**). |
| [`Instructions.md`](Instructions.md) | Step-by-step customer installation guide (Kibana Fleet UI) and developer/maintainer automated deployment reference. |
| [`CONFIG.md`](CONFIG.md) | Reference for Fleet policy settings, currency conversion configuration, and alerting thresholds. |
| [`dashboards/DESIGN.md`](dashboards/DESIGN.md) | Detailed design reference for the five dashboards, filter controls, lookup indices, data classification rules, and 10 alerting rule templates. |
| [`assets/kibana/dashboard/`](assets/kibana/dashboard/) | Saved object JSON definitions for all five Chargeback Serverless dashboards. |
| [`assets/kibana/alerting_rule_template/`](assets/kibana/alerting_rule_template/) | 10 ES|QL FinOps spend and data-trust alerting rule template definitions. |

## Next steps

- Follow [Install and configure Chargeback Serverless](Instructions.md) to create your unified Elastic Cloud API key and deploy the integration.
- Review the [Configuration reference](CONFIG.md) to customize currency rates and alerting thresholds.
