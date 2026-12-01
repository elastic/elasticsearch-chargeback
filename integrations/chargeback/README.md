# Elasticsearch Chargeback integration

> [!IMPORTANT]
> **Install from Kibana Integrations**: **Chargeback** (`chargeback` **`0.7.1`**) is published in the Elastic Package Registry and installed directly from **Management -> Integrations -> Chargeback** in Kibana using **Agentless deployment mode (default, beta)** on Elastic Cloud Hosted or a Fleet-managed **Elastic Agent (`9.2.0+`)** policy (see [Add an integration to an Elastic Agent policy](https://www.elastic.co/docs/reference/fleet/add-integration-to-policy#add-integration-to-policy-steps)). Active package source and current documentation live in [`elastic/integrations/packages/chargeback`](https://github.com/elastic/integrations/tree/main/packages/chargeback). The `0.5.0` documentation and `.zip` archives below are retained only as historical pre-release reference.

## Version

- **Published release (Kibana Integrations / `elastic/integrations`):** **`0.7.1`** (Kibana `^9.2.0`)
- **Archived pre-release `.zip` in this repository:** `0.5.0`

### What's new in published releases (`0.6.0` -> `0.7.1`)

- **Agentless deployment mode (default, beta, `0.7.0+`)**: Zero-infrastructure Agentless execution is enabled by default for Elastic Cloud Hosted estates, while Fleet-managed **Elastic Agent (`9.2.0+`)** policies remain supported for self-managed / On-Premises, private-network, or assets-only deployments (`proxy_url`, `ssl`, and `enable_request_tracer` are hidden in Agentless mode).
- **Self-contained CEL collection & dual data input (`0.6.0+`)**: Built-in Elastic Agent CEL streams (`metrics-chargeback.billing-*`, `metrics-chargeback.usage-*`, `metrics-chargeback.node_stats-*`) collect ECH/Serverless billing, shard-level index/tier usage, and data-node utilisation directly, while coexisting without double-counting alongside legacy **ESS Billing**, **On-Premises Billing** (`metrics-ess_billing.billing-onprem*`, still required for self-managed cost dashboards), and **Elasticsearch** (`monitoring-indices*`, `*:monitoring-indices*`) streams. Opt-in compatibility aliases also power stock ESS Billing and Elasticsearch Consumption dashboards.
- **AI & Machine Learning and Synthetics FinOps parity (`0.7.0+`)**: Optional harvesting of `_ml/trained_models/_stats`, `_inference`, and `synthetics-*` telemetry feeds two new transforms (`cluster_ai_contrib`, `cluster_synthetics_contrib`) and two new Lens ES\|QL dashboards (**`[Chargeback] AI & Machine Learning`** and **`[Chargeback] Synthetics`**), bringing the package to **5 linked dashboards**.
- **14 continuous transforms, `currency_symbol` parity & 365-day retention (`0.6.0` -> `0.7.1`)**: Uses versioned `chargeback_lookup.*` aliases (`dest_*-1`) with additive `0.7.0` lookups (`chargeback_currency`, `billing_enrichment`, `usage_deployment_metadata`, `cluster_ai_model_contribution`, `cluster_synthetics_monitor_contribution`) so `0.6.0` -> `0.7.x` upgrades preserve existing destinations and manual `chargeback_conf` rows in place. All 12 time-series transforms enforce a 365-day `retention_policy`. In **`0.7.1`**, `chargeback_conf_lookup` and `chargeback_currency_lookup` scope `source.index` strictly to local `metrics-chargeback.*` indices and sync every `1m` (no longer requiring `remote_cluster_client` or monitoring-index read access on config transforms; the 5 CCS usage transforms still require `remote_cluster_client`).
- **7 ES\|QL alerting rule templates (`0.7.0+`)**: Adds 4 FinOps spend/budget/spike/data-trust alert templates with per-currency aggregation alongside the 3 updated operational alert templates.

## Dependencies (Historical `0.5.0` Reference)

This process must be set up on the **Monitoring cluster**, where all monitoring data is collected.

### Requirements

To use this integration, the following prerequisites must be met:

- The monitoring cluster, where this integration is installed, must be on version 9.2.0+ due to its use of (smart) [ES|QL LOOKUP JOIN](https://www.elastic.co/docs/reference/query-languages/esql/esql-lookup-join).
- For **`0.6.0+` / `0.7.x`** (published in Kibana Integrations): **ESS Billing** and **Elasticsearch** `index_pivot` are optional when using native Chargeback CEL streams, though **On-Premises Billing** (`metrics-ess_billing.billing-onprem*`) remains required for self-managed cost dashboards and transform nodes still need `remote_cluster_client` for the 5 Cross-Cluster Search usage transforms.
- For **historical `0.5.0` and earlier**:
  - The [**Elasticsearch Service Billing**](https://www.elastic.co/docs/reference/integrations/ess_billing/) integration (v1.7.0+) must be installed and running so that at least one concrete backing index matches `metrics-ess_billing.billing-*` before Chargeback starts (the `chargeback_conf_lookup` bootstrap transform uses that pattern as its source trigger).
  - The [**Elasticsearch**](https://www.elastic.co/docs/reference/integrations/elasticsearch/) integration (v1.16.0+) must be **installed and actively running** on all monitored deployments, with **Index stats** (`logs-elasticsearch.index_pivot-default-{VERSION}`) and **Node stats** enabled.

This integration must be installed on the **Monitoring cluster** where the above mentioned relevant usage and billing data is collected.

**Install order (historical `0.5.0` and earlier):** ESS Billing (or On-Premises Billing) with backing indices → Elasticsearch integration (index pivot + node stats) → Chargeback.

### Version compatibility

| Integration Version | Required Stack Version | ESS Billing Version | Notes |
|---------------------|------------------------|---------------------|-------|
| Up to 0.2.1 | 8.18.0+ | 1.4.1+ | Basic ES\|QL LOOKUP JOIN support |
| 0.2.2 - 0.2.9 | 9.2.0+ | 1.4.1+ | Requires smart lookup join (conditional joins) |
| 0.2.10 - 0.2.x | 9.2.0+ | 1.7.0+ | Requires ESS Billing 1.7.0 features |
| 0.3.0 | 9.2.0+ | 1.7.0+ | Chargeable units schema (breaking change from 0.2.x) |
| 0.3.1 - 0.3.2 | 9.2.0+ | 1.7.0+ | Field renames, deployment_tags fix, explicit lookup mappings |
| 0.4.0 | 9.2.0+ | 1.7.0+ | Realized cost model, SKU classification, three-dashboard split |
| 0.4.1 | 9.2.0+ | 1.7.0+ | `ds_type` / `ds_namespace` parse + Workload Breakdown columns; `event.ingested` on lookups |
| 0.4.2 | 9.2.0+ | 1.7.0+ | Dashboard ES\|QL fixes for Configuration legacy rate columns and ambiguous `@timestamp` LOOKUP JOIN |
| 0.4.3 | 9.2.0+ | 1.7.0+ | Dashboard ES\|QL: remove remaining `conf_ecu_rate` / `total_ecu` COALESCE fallbacks on Billing and Usage panels |
| 0.4.4 | 9.2.0+ | 1.7.0+ | Bootstrap transform writes `chargeback_conf_lookup` document ID `config` for `_update/config` |
| 0.4.5 | 9.2.0+ | 1.7.0+ | Map `composite_key` as keyword; dashboard LOOKUP JOIN uses `composite_key` (not `.keyword`) |
| 0.4.6 | 9.2.0+ | 1.7.0+ | Usage tier-cost panels: JOIN left side from `cluster_tier_contribution_lookup` for pre-0.4.5 text mappings |
| 0.4.7 | 9.2.0+ | 1.7.0+ | Fleet pipeline layout (`data_stream/lookup`); capacity utilization runtime keyword for TEXT cluster names |
| 0.5.0 | 9.2.0+ | 1.7.0+ | Serverless billing pool SKUs; canonical `monitoring-indices*` usage source; tier preference order; fielddata runtime fields (last archived `.zip` in this repo) |
| **0.6.0** | 9.2.0+ | Optional (built-in CEL; On-Prem Billing for self-managed) | Published in Kibana Integrations ([integrations#22427](https://github.com/elastic/integrations/pull/22427)): self-contained CEL streams, `chargeback_lookup.*` aliases, Fleet UI rate/weight controls, simultaneous ECU & `mERU` rates, dual data input, opt-in stock dashboard aliases |
| **0.7.0** | 9.2.0+ | Optional (built-in CEL; On-Prem Billing for self-managed) | Published in Kibana Integrations ([integrations#22730](https://github.com/elastic/integrations/pull/22730)): **Agentless (default, beta)**, AI & ML and Synthetics FinOps parity (5 dashboards, 14 transforms), `currency_symbol` parity (`chargeback_currency`), additive in-place `0.6.0` -> `0.7.0` upgrade safety, 365d retention, 4 new FinOps ES\|QL alert templates (7 total) |
| **0.7.1** | 9.2.0+ | Optional (built-in CEL; On-Prem Billing for self-managed) | Published in Kibana Integrations ([integrations#22774](https://github.com/elastic/integrations/pull/22774)): scope `chargeback_conf_lookup` and `chargeback_currency_lookup` to local `metrics-chargeback.*` indices (`1m` sync; no `remote_cluster_client` or monitoring-index privileges required on config transforms) |

## Setup instructions

Please see [Integration `Instructions.md`](Instructions.md) to install the integration.

## Troubleshooting

See [Instructions.md — Troubleshooting](Instructions.md#troubleshooting) and [docs/troubleshooting.md](docs/troubleshooting.md).

## Data flow

The Chargeback Module is building on two distinct data sets: 
- The output of the Elasticsearch Service Billing integration, i.e. `metrics-ess_billing.billing-default` index.
- The output of the Elasticsearch integration usage data, specifically that of the `logs-elasticsearch.index_pivot-default-{VERSION}` transform, ie. `monitoring-indices` index.

The first layer of processing that we do, is eight transforms:

**Billing transforms:**
- `billing_cluster_cost` — total chargeable units (ECU/ERU) per deployment, per SKU, per day. Includes `cost_type`, `cost_category`, and `is_allocatable` classification.
- `billing_realized_pool` — allocatable data-tier capacity pool per deployment per day (the provisioned ECU ceiling for data nodes only).
- `chargeback_conf_lookup` — configuration bootstrap (rate, weights, date windows).

**Utilization transforms:**
- `cluster_capacity_utilization` — p95 heap and disk utilization across data-role nodes per deployment per day.

**Usage transforms** (from monitoring indices):
- `cluster_deployment_contribution` — indexing, querying, and storage metrics per deployment per day.
- `cluster_tier_contribution` — same metrics split by data tier.
- `cluster_datastream_contribution` — same metrics split by data stream; usage pipeline sets `ds_type` and `ds_namespace`.
- `cluster_tier_and_ds_contribution` — same metrics split by both tier and data stream (includes `ds_type` and `ds_namespace`).

All lookup destination documents include ECS `event.ingested` (when the row was written).

![Transforms](assets/img/Transforms.png)

All of the transforms create their own lookup index. There is also a lookup index for the configuration. Starting from version 0.2.8, all transforms are configured to auto-start upon installation. **Version 0.2.10 introduces automated creation of the `chargeback_conf_lookup` index via a bootstrap transform**, eliminating the need for manual index creation.

**Performance Note:** On clusters with months of historical monitoring data for multiple deployments, the initial transform execution may process a large volume of data. This can cause temporary performance impact during the first run. The transforms will then run incrementally on their configured schedules (15-60 minute intervals), processing only new data with minimal overhead.

![Lookup Indices](assets/img/LookupIndices.png)

To be able to take indexing, querying and storage into consideration in a weighted fashion, we use the following weights (see  [Integration `Instructions.md`](Instructions.md) on how to change these):
- indexing: 20 (only considered for the hot tier)
- querying: 20
- storage: 40

This means that storage will contribute the most to the blended cost calculation, and that indexing will only contribute to this blended cost on the hot tier. You should consider these weights, and adjust these based on your own best judgement. 

![Chargeback flow](assets/img/ChargebackFlow.png)
![data_flow](assets/img/data_flow.png)

## Dashboards

The integration ships three focused dashboards with a navigation bar linking between them:

### [Chargeback] Billing Components Overview

Answers: *what did we spend and where did it go?*

- **Deployment group statistics** — total cost and trend per `chargeback_group` tag.
- **Component statistics** — cost by billing component (`cost_type`: datahot/datacontent, datawarm, datacold, transfer, snapshot, …) and FinOps category (`cost_category`), normalized to your configured currency rate.

![Billing Components Overview](assets/img/chargeback-billing-overview.png)

### [Chargeback] Usage & Cost Allocation

Answers: *which data streams and tiers drive cost, and how efficiently are we using capacity?*

- **Data tiers / utilization** — provisioned capacity versus realized pool (`chargeable_pool = provisioned × util_score`), p95 heap and disk utilization.
- **Data tier and data stream overview** — top-20 data streams by indexing / query / storage cost, blended cost totals, and Workload Breakdown table columns for data stream type, namespace, data stream, and tier.
- **Data tier and data stream per day** — time-series cost breakdown (indexing, querying, storage, blended) by data stream and tier, including percentage share panels.

For shared deployments, assign each team a unique Fleet namespace so streams follow `<type>-<dataset>-<namespace>`. Chargeback parses those segments into the Workload Breakdown table. Interactive control-bar filters on `ds_*` are deferred to a later 0.5.x line.

![Usage and Cost Allocation](assets/img/chargeback-usage-allocation.png)

### [Chargeback] Configuration

A standalone reference dashboard showing all active configuration values: conversion rate, date windows, blended cost weights, utilization score weights, and memory/storage cost split — each visualised as a percentage-stacked bar chart.

![Configuration](assets/img/chargeback-configuration.png)

## Alerting Rules

Version 0.2.8 includes three pre-configured Kibana alerting rule templates to help monitor your Chargeback integration:

1. **Transform Health Monitoring** - Monitors the health status of all Chargeback transforms and alerts when issues are detected
2. **New Chargeback Group Detection** - Notifies when a new `chargeback_group` tag is added to a deployment
3. **Missing Usage Data** - Alerts when a deployment with a chargeback group assigned is not sending usage/consumption data

These alerting templates are automatically installed with the integration and can be configured through **Stack Management → Rules** in Kibana.

**Important:** For alert rules 2 and 3, ensure that the Chargeback transforms are running before setting them up. These alerting rules query the lookup indices created by the transforms (`billing_cluster_cost_lookup`, `cluster_deployment_contribution_lookup`, etc.). If the transforms are not started, the alerts will not function correctly.

## Version 0.5.0 Release Notes

### What's new

- Serverless capacity SKUs in `billing_realized_pool` (search/ingest VCU, retained storage; ML VCU excluded).
- Usage transforms use canonical `monitoring-indices*` only (Cloud Console via Elasticsearch `index_pivot`; avoids double-counting raw `.monitoring-es-*`).
- Tier preference fallbacks use frozen → cold → warm → hot/content order.
- Keyword runtime fields avoid fielddata retries on dynamically mapped text cluster/index names.
- Add-ons (not in the zip): [`addons/serverless-usage-collector/`](addons/serverless-usage-collector/README.md) and [`../../agents/companion-agent/`](../../agents/companion-agent/README.md) — see the root README.

### Upgrade notes

- Upload [`chargeback-0.5.0.zip`](assets/dist/0.5.0/chargeback-0.5.0.zip). Package version **0.5.0**; Kibana remains `^9.2.0`.
- Integration source: [elastic/integrations#22057](https://github.com/elastic/integrations/pull/22057).

## Version 0.4.7 Release Notes

### Fixed

- Move ingest pipelines under stub `data_stream/lookup` so Kibana Fleet upload accepts the package; update transform destination pipeline refs to Fleet naming; rename conf pipeline asset to `chargeback_conf` ([#117](https://github.com/elastic/elasticsearch-chargeback/issues/117)).
- Fix `cluster_capacity_utilization` on legacy `.monitoring-es-8-mb-*` where `elasticsearch.cluster.name` is `TEXT` via keyword runtime mapping `cluster_name_kw` ([#117](https://github.com/elastic/elasticsearch-chargeback/issues/117)).

### Changed

- Package version **0.4.7**; Kibana remains `^9.2.0`. Transform pipeline refs and `fleet_transform_version` bumped to `0.4.7`.
- Integration source: [elastic/integrations#21568](https://github.com/elastic/integrations/pull/21568). Asset: [`chargeback-0.4.7.zip`](assets/dist/0.4.7/chargeback-0.4.7.zip).

## Version 0.4.6 Release Notes

### Fixed

- Five Usage and Cost Allocation tier-cost panels restructured so `LOOKUP JOIN` works when `cluster_tier_contribution_lookup` still has a pre-0.4.5 `text` `composite_key` ([#114](https://github.com/elastic/elasticsearch-chargeback/pull/114)).

### Changed

- Package version **0.4.6**; Kibana remains `^9.2.0`. Superseded by **0.4.7** (use the 0.4.7 zip).

## Version 0.4.5 Release Notes

### Fixed

- `LOOKUP JOIN` on `composite_key` failed with `Unknown column [composite_key.keyword]` on clean installs when Fleet created keyword-only mappings. Transform fields and dashboard ES|QL use `composite_key` as keyword ([#113](https://github.com/elastic/elasticsearch-chargeback/pull/114)).

### Changed

- Package version **0.4.5**; Kibana remains `^9.2.0`. Asset: [`chargeback-0.4.5.zip`](assets/dist/0.4.5/chargeback-0.4.5.zip). Source: [elastic/integrations#21560](https://github.com/elastic/integrations/pull/21560).

## Version 0.4.4 Release Notes

### Fixed

- Bootstrap transform for `chargeback_conf_lookup` writes destination document ID `config`, so `POST chargeback_conf_lookup/_update/config` matches the documented configuration update path ([#110](https://github.com/elastic/elasticsearch-chargeback/issues/110)).

### Changed

- Package version **0.4.4**; Kibana remains `^9.2.0`. Transform pipeline refs and `fleet_transform_version` bumped to `0.4.4`.
- Integration source: [elastic/integrations#21263](https://github.com/elastic/integrations/pull/21263).

## Version 0.4.3 Release Notes

### Fixed

- Billing Components Overview and Usage and Cost Allocation: remove remaining `COALESCE(..., conf_ecu_rate)` / `total_ecu` fallbacks so ES|QL verifies when only chargeable-unit fields exist. Fixes cascading `Unknown column [storage]` / `[querying]` / `[indexing]` on blended-cost panels ([#104](https://github.com/elastic/elasticsearch-chargeback/issues/104)).

### Changed

- Package version **0.4.3**; Kibana remains `^9.2.0`. Dashboard ES|QL plus transform pipeline pin alignment required by `elastic-package build`.
- Integration source: [elastic/integrations#20682](https://github.com/elastic/integrations/pull/20682).

## Version 0.4.2 Release Notes

### Fixed

- Configuration dashboard: remove legacy `conf_ecu_rate` / `conf_ecu_rate_unit` from **Configuration values by date window** so ES|QL verifies when only `conf_chargeable_unit_rate` fields exist ([#104](https://github.com/elastic/elasticsearch-chargeback/issues/104)).
- Billing Components Overview and Usage and Cost Allocation: alias `@timestamp` as `ts` before `LOOKUP JOIN` on `chargeback_conf_lookup` to avoid ambiguous `@timestamp` verification failures ([#105](https://github.com/elastic/elasticsearch-chargeback/issues/105)).

### Changed

- Package version **0.4.2**; Kibana remains `^9.2.0`. Dashboard-only fix; transform `fleet_transform_version` unchanged from 0.4.1.
- Integration source: [elastic/integrations#20661](https://github.com/elastic/integrations/pull/20661) (merged into `wip-johannes-chargeback`).

## Version 0.4.1 Release Notes

### Added

- Parse `datastream` into `ds_type` / `ds_namespace` (fallback `other`) on the usage path; Usage dashboard Workload Breakdown table includes Data stream type and Namespace columns ([#23](https://github.com/elastic/elasticsearch-chargeback/issues/23)). No control-bar filters in this release.
- ECS `event.ingested` on all transform destination ingest pipelines ([#97](https://github.com/elastic/elasticsearch-chargeback/issues/97)).
- Docs: bootstrap install order ([#96](https://github.com/elastic/elasticsearch-chargeback/issues/96)); expected small deltas vs ESS Billing for incomplete UTC days ([#66](https://github.com/elastic/elasticsearch-chargeback/issues/66)).

### Changed

- Package version **0.4.1**; Kibana remains `^9.2.0`. Transform pipeline refs and `fleet_transform_version` bumped to `0.4.1`.
- Integration source: [elastic/integrations#20602](https://github.com/elastic/integrations/pull/20602) (merged into `wip-johannes-chargeback`).

## Version 0.4.0 Release Notes

### Added

- **Realized cost model**: two new transforms (`billing_realized_pool`, `cluster_capacity_utilization`) compute a utilization-discounted `chargeable_pool` per deployment per day. Configurable via `conf_utilization_memory_weight` (default 70), `conf_utilization_storage_weight` (default 30), and `conf_utilization_floor` (default 0.10).
- **SKU cost classification**: `cost_type`, `cost_category`, and `is_allocatable` fields stored in `billing_cluster_cost_lookup` via the billing ingest pipeline, covering all major SKU families.
- **Three focused dashboards**: `[Chargeback] Billing Components Overview`, `[Chargeback] Usage & Cost Allocation`, and `[Chargeback] Configuration` with cross-dashboard navigation bar. Replace the previous monolithic dashboard.

### Changed

- All transforms bumped to `fleet_transform_version: 0.4.0`.
- Dashboard ES|QL uses `chargeable_pool` for tier and data-stream cost allocation.

### Upgrade from 0.3.x

1. Reset and restart `billing_cluster_cost` to backfill `cost_type`/`cost_category`/`is_allocatable`.
2. Ensure `node_stats` data is flowing into `metrics-elasticsearch.stack_monitoring.node_stats-*` for utilization. Without it, utilization defaults to 100% (full provisioned cost).
3. The old `[Chargeback] Cost and Consumption breakdown` dashboard is removed. Re-import the integration to install the three replacement dashboards.

## Version 0.3.2 Release Notes

### Fixed

- **Dashboard ES|QL (#99):** Adds legacy ECU field aliases (`total_ecu`, `conf_ecu_rate`, `conf_ecu_rate_unit`) that point to chargeable-unit fields on lookup mappings so bundled dashboard `COALESCE` queries validate. See [troubleshooting](docs/troubleshooting.md) for upgrade steps (recreate + reset transforms on existing 0.3.1 lookup indices).

### Added

- Repository and integration troubleshooting guide; README support model (Field, non-GA) — [#93](https://github.com/elastic/elasticsearch-chargeback/issues/93).

### Changed

- Usage transforms source indices: `monitoring-indices*` and `*:monitoring-indices*` for custom Elasticsearch integration index-pivot destinations.

## Version 0.3.1 Release Notes

### Enhancements
- **Explicit `billing_cluster_cost_lookup` mappings removed** from `manifest.yml` (managed by transform field definitions).
- **`deployment_tags` fix:** billing_cluster_cost transform now handles `ess.billing.deployment_tags` as either a string or array.
- **Dashboard:** Added `@timestamp` exists filter for package validation.
- Bumped all transform pipeline versions to `0.3.1-billing` / `0.3.1-usage`.

## Version 0.3.0 Release Notes

### Breaking changes
- **ECU → chargeable units:** Field names have been renamed for consistency: `total_ecu` → `total_chargeable_units`, `conf_ecu_rate` → `conf_chargeable_unit_rate`, `conf_ecu_rate_unit` → `conf_chargeable_unit_rate_unit`. Dashboard ES|QL and config lookup index use the new names. Existing data in lookup indices from 0.2.x uses the old schema; see upgrade documentation for migration.

### Maintenance
- Bumped all transform pipeline versions to 0.3.0

## Version 0.2.10 Release Notes

### Bug Fixes
- **Visualization Display Issues:** Fixed visualizations not loading correctly due to integer division returning zero in ES|QL queries. All calculations now use TO_DOUBLE type conversion to prevent this issue.

### Enhancements
- **Automated Configuration Index:** The `chargeback_conf_lookup` index is now automatically created via a bootstrap transform during installation. This eliminates the need for manual index creation steps.
  - Default chargeable unit rate: 0.85 EUR
  - Default weights: indexing=20, query=20, storage=40
  - Default date range: 2010-01-01 to 2046-12-31

### Maintenance
- Bumped all transform pipeline versions to 0.3.0