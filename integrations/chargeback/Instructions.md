# Chargeback (ES|QL Version) Integration

> [!IMPORTANT]
> **Install and upgrade from Kibana Integrations (`0.7.1`)**: **Chargeback** (`chargeback` **`0.7.1`**) is published in the Elastic Package Registry and supports **Agentless deployment mode (default, beta)** on Elastic Cloud Hosted alongside Fleet-managed **Elastic Agent (`9.2.0+`)** policies. Install it directly from **Management -> Integrations -> Chargeback** in Kibana ([Add an integration to an Elastic Agent policy](https://www.elastic.co/docs/reference/fleet/add-integration-to-policy#add-integration-to-policy-steps) or [Install and uninstall Elastic Agent integration assets](https://www.elastic.co/docs/reference/fleet/install-uninstall-integration-assets#install-integration-assets)) and upgrade from **Management -> Integrations -> Installed integrations -> Chargeback -> Settings** ([Upgrade an Elastic Agent integration](https://www.elastic.co/docs/reference/fleet/upgrade-integration#upgrade-integration-to-latest-version)). Active package source and current setup notes live in [`elastic/integrations/packages/chargeback`](https://github.com/elastic/integrations/tree/main/packages/chargeback). The `.zip` steps below are retained as historical pre-release reference for `0.5.0` and earlier.

This document outlines the steps to install the Chargeback integration, which makes use of the smart `ES|QL LOOKUP JOIN` feature (conditional joins) requiring Stack version 9.2.0+.

## Migrate from "module" to integration

If you have already installed the Chargeback "module" and want to rather use the integration, please follow the [Decommissioning](../../legacy/module/Decommissioning.md) instructions of the module, and then return to these instructions.

## Setup Instructions

> [!NOTE]
> For new installations, open **Management -> Integrations** in Kibana, search for **Chargeback** (`0.7.1`), and deploy in **Agentless mode (default, beta)** on Elastic Cloud Hosted or attach to a Fleet-managed **Elastic Agent (`9.2.0+`)** policy for self-managed / On-Premises / private-network clusters ([Add an integration to an Elastic Agent policy](https://www.elastic.co/docs/reference/fleet/add-integration-to-policy#add-integration-to-policy-steps)). The manual `.zip` upload steps below apply only to historical pre-release builds (`0.5.0` and earlier).

To install the historical pre-release `0.5.0` package, follow these steps:

### 1. Meet Prerequisites

See [Requirements](README.md#requirements) for details.

**Key prerequisite for 0.4.x:** Install **ESS Billing** (or On-Premises Billing) first so billing backing indices exist, then the [Elasticsearch integration](https://www.elastic.co/docs/reference/integrations/elasticsearch/) with both **index stats** and **node stats** datasets enabled, then Chargeback. Node stats are required for the realized cost utilization score. Without them, utilization defaults to 100% and no discount is applied. The `chargeback_conf_lookup` bootstrap transform sources `metrics-ess_billing.billing-*`; start or `_schedule_now` that transform if Chargeback was installed before billing indices existed.

### 2. Upload ZIP File: 

- Asset: [`chargeback-0.5.0.zip`](assets/dist/0.5.0/chargeback-0.5.0.zip)
- Browse to Integrations, and click on `+ Create new integration`

![alt text](assets/img/CreateNewIntegration.png)

- Upload the provided ZIP file by clicking on `upload it as a .zip`

![alt text](assets/img/UploadItAsAZip.png)

### 3. Transforms Auto-Start

Starting from version 0.2.8, all Chargeback transforms are configured to auto-start upon installation. You no longer need to manually start the transforms.

**Starting from version 0.2.10** (current: **v0.5.0**), the `chargeback_conf_lookup` index is automatically created via a bootstrap transform during installation. No manual setup is required! The transform creates the index with default configuration:
- **Chargeable unit rate:** 0.85 EUR
- **Weights:** indexing=20, query=20, storage=40
- **Date range:** 2010-01-01 to 2046-12-31

You can modify these values after installation if needed (see Configuration section below).

**Performance Note:** On clusters with months of historical monitoring data for multiple deployments, the initial transform execution may process a large volume of data. This can cause temporary performance impact during the first run. The transforms will then run incrementally on their configured schedules (15-60 minute intervals), processing only new data with minimal overhead.

### 4. Configure Alerting Rules (Optional)

Version 0.2.8 includes three pre-configured alerting rule templates:
- **Transform Health Monitoring** - Monitors transform health status
- **New Chargeback Group Detection** - Alerts on new chargeback group tags
- **Missing Usage Data** - Detects deployments with missing usage data

These rules can be configured in **Stack Management → Rules** after installation.

**Important:** For the New Chargeback Group Detection and Missing Usage Data alert rules, ensure that the Chargeback transforms are running before setting them up. These alerting rules query the lookup indices created by the transforms. If the transforms are not started, the alerts will not function correctly.

## Upgrade integration

> [!NOTE]
> For current releases (**`0.7.1`**), upgrade directly in Kibana under **Management -> Integrations -> Installed integrations -> Chargeback -> Settings** ([Upgrade an Elastic Agent integration](https://www.elastic.co/docs/reference/fleet/upgrade-integration#upgrade-integration-to-latest-version)).
> - **Upgrading `0.6.0` -> `0.7.0` / `0.7.1`:** All nine `0.6.0` `chargeback_lookup.dest_*-1` destinations and manual `chargeback_conf` rows remain intact in place while five additive transforms (`chargeback_currency_lookup`, `billing_enrichment`, `usage_deployment_metadata`, `cluster_ai_contrib`, `cluster_synthetics_contrib`) and two dashboards (**AI & Machine Learning**, **Synthetics**) install automatically. On Elasticsearch `9.2.0`, roll over existing `metrics-chargeback.{billing,usage,node_stats}-<namespace>` data streams once after upgrading so active write indices pick up the `cb_sync_ts` alias. In `0.7.1`, `chargeback_conf_lookup` and `chargeback_currency_lookup` sync every `1m` from local Chargeback indices only.
> - **Upgrading from pre-release `0.4.x` or `0.5.0` to `0.6.0+` / `0.7.x`:** Run [`../../scripts/migrate_to_060.sh`](../../scripts/migrate_to_060.sh) (`--dry-run` first) to verify `chargeback_lookup.*` aliases, carry over legacy configuration if needed, and delete retired concrete `*_lookup` indices.
>
> The `.zip` upgrade notes below are historical pre-release reference (`0.5.0` and earlier).

To upgrade historical pre-release `.zip` builds, do the following:
- Upload the new asset (ZIP) file to Kibana.
- Transforms will auto-start (from version 0.2.8 onwards).

**Upgrading to 0.5.0:**
- Upload [`chargeback-0.5.0.zip`](assets/dist/0.5.0/chargeback-0.5.0.zip). Adds Serverless allocatable pool SKUs, usage transforms on canonical `monitoring-indices*` only (Cloud Console via the Elasticsearch integration `index_pivot`; avoids double-counting raw `.monitoring-es-*`), tier-preference order matching `monitoring_indices.yml`, and keyword runtime fields for fielddata-safe aggregations. Kibana requirement remains 9.2.0+.
- For Serverless **usage** breakdown (not only billing), install the [Serverless add-on](addons/serverless-usage-collector/Instructions.md) after the zip.
- If you upgraded from 0.4.x and transforms stay on old definitions, confirm `fleet_transform_version` is `0.5.0` or reset and restart the affected transforms after upload.

**Upgrading to 0.4.7:**
- Prefer **0.5.0**. Or upload [`chargeback-0.4.7.zip`](assets/dist/0.4.7/chargeback-0.4.7.zip). Includes Fleet pipeline layout under `data_stream/lookup`, conf pipeline rename, and `cluster_capacity_utilization` runtime keyword for TEXT `elasticsearch.cluster.name` on legacy `.monitoring-es-8-mb-*` ([#117](https://github.com/elastic/elasticsearch-chargeback/issues/117)). Also includes 0.4.4–0.4.6 fixes (`config` document ID, keyword `composite_key`, tier-panel JOIN restructure). Kibana requirement remains 9.2.0+.
- **If you upgraded from 0.2.10–0.4.3** and already have a hashed-ID bootstrap row: after upgrade creates the `_id` `config` document, copy any customized values with `POST chargeback_conf_lookup/_update/config`, then delete the hashed-ID document so LOOKUP JOIN does not match two overlapping date windows. Do not index a partial document to ID `config` with the index API (`_doc`); that replaces the whole document and can drop required bootstrap fields such as `config_join_key`. Fresh 0.4.4+ installs need no cleanup.
- If `cluster_capacity_utilization` failed before upgrade on TEXT cluster names, reset and restart that transform after installing 0.4.7 so historical utilization rows backfill.

**Upgrading to 0.4.4:**
- Prefer **0.5.0** (or upload `chargeback-0.4.4.zip` only if you cannot take a newer asset). The bootstrap transform writes the default configuration document with `_id` `config`, so `POST chargeback_conf_lookup/_update/config` works as documented ([#110](https://github.com/elastic/elasticsearch-chargeback/issues/110)). Kibana requirement remains 9.2.0+.

**Upgrading to 0.4.3:**
- Upload `chargeback-0.4.3.zip` (or go directly to `0.5.0`). Replaces Billing and Usage dashboard saved objects that still used `COALESCE(..., conf_ecu_rate)` / `total_ecu` after 0.4.2 ([#104](https://github.com/elastic/elasticsearch-chargeback/issues/104)). No transform reset required. Kibana requirement remains 9.2.0+.

**Upgrading to 0.4.2:**
- Upload `chargeback-0.4.2.zip` (or go directly to `0.5.0`). Replaces dashboard saved objects that still referenced legacy `conf_ecu_rate*` columns on the Configuration dashboard or used bare `@timestamp` in `LOOKUP JOIN` ON clauses ([#104](https://github.com/elastic/elasticsearch-chargeback/issues/104), [#105](https://github.com/elastic/elasticsearch-chargeback/issues/105)). No transform reset required. Kibana requirement remains 9.2.0+.

**Upgrading to 0.4.1:**
- Upload `chargeback-0.4.1.zip` (or go directly to `0.5.0`). Usage transforms gain `ds_type` / `ds_namespace` and all lookups gain `event.ingested`. Reset usage transforms if you need historical rows enriched. Kibana requirement remains 9.2.0+.

**Upgrading from 0.3.x to 0.4.0:**
- Upload `chargeback-0.4.0.zip` (or go directly to `0.5.0`). Two new transforms (`billing_realized_pool`, `cluster_capacity_utilization`) are created and auto-started.
- The old `[Chargeback] Cost and Consumption breakdown` dashboard is replaced by three new dashboards (`[Chargeback] Billing Components Overview`, `[Chargeback] Usage & Cost Allocation`, and `[Chargeback] Configuration`). If Kibana does not replace the old dashboard automatically, delete it and re-import from **Saved Objects**.
- Reset and restart the `billing_cluster_cost` transform to backfill `cost_type`, `cost_category`, and `is_allocatable` into existing lookup documents. Until the backfill completes, "Cost by component (SKU)" panels will show no data.
- Ensure `node_stats` data is flowing into `metrics-elasticsearch.stack_monitoring.node_stats-*` for the utilization transform. Without this, `cluster_capacity_utilization_lookup` will be empty and utilization defaults to 100% (full provisioned cost charged to all tiers).
- New configuration fields are added to `chargeback_conf_lookup` with sensible defaults (utilization weights, floor, memory/storage cost split). Update via `POST chargeback_conf_lookup/_update/config` if you wish to customise them.

**Upgrading from 0.3.0 to 0.3.1:**
- No manual steps required for the `chargeback_conf_lookup` index - the bootstrap transform will automatically create it if it doesn't exist.
- If you previously manually created the `chargeback_conf_lookup` index, it will continue to work with the new version.

**Upgrading from 0.3.1 to 0.3.2:**
- Contribution transforms read usage data from `monitoring-indices*` and cross-cluster `*:monitoring-indices*` so a customized Elasticsearch integration index-pivot destination still matches when its name uses the `monitoring-indices*` prefix (default remains `monitoring-indices`).
- Fixes dashboard panels that failed with `Unknown column [total_ecu]` / `[conf_ecu_rate]` on 0.3.1 by shipping legacy ECU field aliases in lookup mappings. Existing 0.3.1 lookup indices must be recreated (delete + transform reset) to pick up the new mappings; restart alone does not update mappings. Delete and re-import the Chargeback dashboard saved objects if Kibana did not replace them—see [troubleshooting](docs/troubleshooting.md).

**Upgrading from 0.2.x to 0.3.0/0.3.1 (breaking change):**
- Field names have changed from ECU to chargeable units: `total_ecu` → `total_chargeable_units`, `conf_ecu_rate` → `conf_chargeable_unit_rate`, `conf_ecu_rate_unit` → `conf_chargeable_unit_rate_unit`. Existing lookup indices and config documents use the old schema; new data from the updated transforms will use the new schema. See [CHANGELOG](../../CHANGELOG.md) and upgrade documentation for migration steps.

## Optional add-ons

Pure Chargeback is this Fleet package. Optional add-ons live under [`addons/`](addons/) and [`../../agents/`](../../agents/):

- **Serverless usage collector (pre-`0.6.0` / `0.5.0` only)** - per-data-stream showback for Elastic Cloud Serverless on `0.5.0` (superseded in `0.6.0+` by native `chargeback.usage` CEL collection). See [`addons/serverless-usage-collector/Instructions.md`](addons/serverless-usage-collector/Instructions.md) and [`scripts/install_serverless_usage.sh`](../../scripts/install_serverless_usage.sh).
- **Chargeback companion agent** - optional report and Q&A over `chargeback_lookup.*` indices (`0.6.0+`). See [`../../agents/companion-agent/Instructions.md`](../../agents/companion-agent/Instructions.md) and [`scripts/install_chargeback_agent.sh`](../../scripts/install_chargeback_agent.sh).

## Troubleshooting

If the dashboard is empty after install, see **[docs/troubleshooting.md](docs/troubleshooting.md)**.

## Configuration

Configuration values are stored in the `chargeback_conf_lookup` index, which is automatically created by version 0.2.10+ (current: **v0.5.0**). The dashboard automatically applies the correct configuration based on the billing date falling within the `conf_start_date` and `conf_end_date` range.

### Update the default configuration:

Using `_update/config` updates the document with ID `config` (the bootstrap transform writes this ID from 0.4.4 onward):

```
POST chargeback_conf_lookup/_update/config
{
  "doc": {
    "conf_chargeable_unit_rate": 0.85,
    "conf_chargeable_unit_rate_unit": "EUR",
    "conf_indexing_weight": 20,
    "conf_query_weight": 20,
    "conf_storage_weight": 40,
    "conf_start_date": "2024-01-01T00:00:00.000Z",
    "conf_end_date": "2024-12-31T23:59:59.999Z"
  }
}
```

### Add a new configuration period (for time-based rate changes):

Using `_doc` creates a new document with an auto-generated ID:

```
POST chargeback_conf_lookup/_doc
{
  "config_join_key": "chargeback_config",
  "conf_chargeable_unit_rate": 0.95,
  "conf_chargeable_unit_rate_unit": "EUR",
  "conf_indexing_weight": 20,
  "conf_query_weight": 20,
  "conf_storage_weight": 40,
  "conf_start_date": "2025-01-01T00:00:00.000Z",
  "conf_end_date": "2025-12-31T23:59:59.999Z"
}
```
