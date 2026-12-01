# Elasticsearch Chargeback & FinOps Solutions

FinOps is an operational framework and cultural practice designed to maximise the business value of cloud usage. It enables timely, data-driven decision-making and fosters financial accountability through collaboration between engineering, finance, and business teams.

This repository hosts companion add-ons, On-Premises Billing, helper scripts, and historical pre-release archives for Elastic FinOps and cost allocation. **Chargeback** and **Chargeback Serverless** are now published integrations in the **Kibana Integrations** catalogue and answer a central question: **How is my organisation consuming the Elastic solution, and to which tenants can I allocate these costs?**

> [!IMPORTANT]
> **Install Chargeback and Chargeback Serverless from Kibana Integrations**: Both **Chargeback** (`chargeback` **`0.7.1`**) and **Chargeback Serverless** (`chargeback_serverless` **`0.2.0`**) are published in the Elastic Package Registry and support **Agentless deployment mode (default, beta)** alongside Fleet-managed **Elastic Agent (`9.2.0+`)**. Install and upgrade them directly from the **Kibana Integrations** page (**Management -> Integrations**, or **Project settings -> Management -> Integrations** on Serverless) by following [Add an integration to an Elastic Agent policy](https://www.elastic.co/docs/reference/fleet/add-integration-to-policy#add-integration-to-policy-steps).
>
> This repository is no longer the canonical source for those two integration packages. Active package source and current documentation live in [`elastic/integrations`](https://github.com/elastic/integrations) under [`packages/chargeback`](https://github.com/elastic/integrations/tree/main/packages/chargeback) (`0.7.1`) and [`packages/chargeback_serverless`](https://github.com/elastic/integrations/tree/main/packages/chargeback_serverless) (`0.2.0`). **On-Premises Billing** (`onprem_billing`), the optional **FinOps Companion Agent** (`agents/companion-agent/`), helper scripts (`scripts/`), and historical pre-release `.zip` archives remain in this repository.

---

## Solutions Overview

The table below summarises where each FinOps integration and add-on is installed and maintained:

| Solution | Current Version | Target Environment | Key Capabilities | Installation & Source |
| :--- | :--- | :--- | :--- | :--- |
| **Chargeback** | **`0.7.1`** (Kibana `^9.2.0`) | Elastic Cloud Hosted, Self-Managed & Mixed Estates | **Agentless (default, beta)** & Elastic Agent (`9.2.0+`) CEL collection (`billing`, `usage`, `node_stats`), dual input coexistence with ESS/On-Premises Billing & `monitoring-indices*`, 14 transforms (`chargeback_lookup.*`, 365-day retention, `1m` local-only config/currency sync), 5 Lens ES\|QL dashboards (including **AI & Machine Learning** and **Synthetics**), `currency_symbol` parity, 7 ES\|QL alerting rule templates (4 FinOps + 3 operational), and opt-in compatibility aliases. | Install in Kibana (**Management -> Integrations -> Chargeback**). Source: [`elastic/integrations/packages/chargeback`](https://github.com/elastic/integrations/tree/main/packages/chargeback) ([repo summary & archive](integrations/chargeback/README.md)) |
| **Chargeback Serverless** | **`0.2.0`** (Serverless `^9.7.0`) | Elastic Cloud Serverless (Hub: Elasticsearch or Observability Complete) | **Agentless (default, beta)** & optional Elastic Agent (`9.2.0+`), dual input coexistence with legacy `ess_billing` & `monitoring-indices*` without double-counting, opt-in ESS Billing compatibility aliases, dynamic config lookup (`serverless_chargeback_conf_lookup`), prepaid credit commitment tracking (`serverless_billing_credits_lookup`), 10 continuous transforms (365-day DLM + transform retention, `-2` versioned lookups), 5 ES\|QL dashboards, and 5 alerting rule templates (4 FinOps + transform health). | Install in Kibana (**Project settings -> Management -> Integrations -> Chargeback Serverless**). Source: [`elastic/integrations/packages/chargeback_serverless`](https://github.com/elastic/integrations/tree/main/packages/chargeback_serverless) ([repo summary & archive](integrations/chargeback-serverless/README.md)) |
| **On-Premises Billing** | **`0.3.4`** | Self-Managed / On-Prem | Bridges ERU licences and on-prem hardware into normalised billing metrics (`metrics-ess_billing.billing-onprem`) for unified chargeback alongside Chargeback `0.6.0+`. | [`integrations/onprem-billing/`](integrations/onprem-billing/README.md) (upload `.zip` in Kibana Integrations) |
| **FinOps Companion Agent** | Add-on (`0.6.0+` / `0.7.x`) | Hosted & Serverless (Hub) | Optional conversational FinOps analysis using Kibana Agent Builder, workflow tools, and `chargeback_lookup.*` indices. | [`agents/companion-agent/`](agents/companion-agent/README.md) |

---

## Directory Structure

```
elasticsearch-chargeback/
├── integrations/
│   ├── chargeback/                   # Archived pre-release Chargeback package (installed via Kibana Integrations; source in elastic/integrations)
│   │   ├── README.md
│   │   ├── Instructions.md
│   │   ├── docs/troubleshooting.md
│   │   ├── addons/                   # Legacy 0.5.0 add-on (Serverless usage workflow collector; built into 0.6.0+)
│   │   └── assets/                   # Historical package zips (dist/) and images (img/)
│   │
│   ├── chargeback-serverless/        # Archived pre-release Serverless package (installed via Kibana Integrations; source in elastic/integrations)
│   │   ├── README.md
│   │   ├── Instructions.md
│   │   ├── CONFIG.md
│   │   ├── dashboards/
│   │   └── assets/                   # Historical package zips (dist/), Kibana saved objects, images
│   │
│   └── onprem-billing/               # On-Premises Billing integration (still uploaded from assets/dist/)
│       ├── README.md
│       ├── Instructions.md
│       └── assets/                   # Built package (dist/) and calculation pipelines
│
├── agents/
│   └── companion-agent/              # Agent Builder companion agent (tools, skills, agent)
│
├── legacy/
│   └── module/                       # Legacy pre-Fleet manual chargeback module
│
└── scripts/                          # Helper, backfill, agent install, and historical release tools
```

---

## Quick Installation Guides

1. **Chargeback `0.7.1` (Elastic Cloud Hosted, Self-Managed & Mixed Estates)**: In Kibana on your `9.2.0+` monitoring cluster, open **Management -> Integrations**, search for **Chargeback**, and deploy in **Agentless mode (default, beta)** on Elastic Cloud Hosted or attach to a Fleet-managed **Elastic Agent (`9.2.0+`)** policy for self-managed / On-Premises / private-network clusters (see [Add an integration to an Elastic Agent policy](https://www.elastic.co/docs/reference/fleet/add-integration-to-policy#add-integration-to-policy-steps), or install assets only via **Settings -> Install Chargeback** per [Install and uninstall Elastic Agent integration assets](https://www.elastic.co/docs/reference/fleet/install-uninstall-integration-assets#install-integration-assets)). Upgrade existing installs under **Management -> Integrations -> Installed integrations -> Chargeback -> Settings** ([Upgrade an Elastic Agent integration](https://www.elastic.co/docs/reference/fleet/upgrade-integration#upgrade-integration-to-latest-version)). If upgrading from pre-release `0.4.x` or `0.5.0` to `0.6.0+` / `0.7.x`, run [`./scripts/migrate_to_060.sh`](scripts/migrate_to_060.sh) (`--dry-run` first) to verify `chargeback_lookup.*` aliases and reclaim retired pre-`0.6.0` concrete `*_lookup` shards.
2. **Chargeback Serverless `0.2.0` (Elastic Cloud Serverless)**: In Kibana on your Serverless FinOps hub project (**Elasticsearch** or **Observability Complete**, `^9.7.0`), open **Project settings -> Management -> Integrations** (or search **Integrations**), select **Chargeback Serverless**, and deploy in **Agentless mode (default, beta)** — or attach to a customer-managed Fleet **Elastic Agent (`9.2.0+`)** policy if you require a private proxy, custom SSL certificates, or local request tracing ([Add an integration to an Elastic Agent policy](https://www.elastic.co/docs/reference/fleet/add-integration-to-policy#add-integration-to-policy-steps)). Initial publication to the Elastic Package Registry reset package versioning from internal `0.3.x`/`0.4.0` pre-releases to `0.1.0`, so `0.2.0` in Kibana Integrations supersedes `chargeback_serverless-0.4.0.zip`. If you want to backfill historical per-project usage snapshots without overwriting live billing records, run [`python3 scripts/run_chargeback_serverless_collector.py --usage-only`](scripts/run_chargeback_serverless_collector.py).
3. **On-Premises Clusters (`onprem_billing` `0.3.4`)**: Follow [On-Premises Billing Instructions](integrations/onprem-billing/Instructions.md) to upload [`onprem_billing-0.3.4.zip`](integrations/onprem-billing/assets/dist/onprem_billing-0.3.4.zip) in Kibana (**Management -> Integrations -> Upload integration**) and configure ERU rate pipelines.
4. **FinOps Companion Agent (Optional Add-On, Chargeback `0.6.0+` / `0.7.x`)**: Run [`scripts/install_chargeback_agent.sh`](scripts/install_chargeback_agent.sh) (targets `chargeback_lookup.*` aliases in Chargeback `0.6.0+`) and see [`agents/companion-agent/Instructions.md`](agents/companion-agent/Instructions.md).

---

## Support

**Chargeback** and **Chargeback Serverless** are published in Beta in Kibana Integrations and maintained by Elastic **Field** (Customer Engineering) in [`elastic/integrations`](https://github.com/elastic/integrations). **On-Premises Billing** and the **FinOps Companion Agent** remain maintained in this repository. While these integrations are in technical preview / Beta, get help through Field - for example your Elastic account team or the Elastician who shared this work with you. Standard Elastic Support does not cover them until an official support model is put in place at general availability (GA).

---

## Legacy Module

An earlier, manually assembled **Chargeback module** is archived under [`legacy/module/`](legacy/module/README.md) for legacy environments that cannot meet modern Fleet stack requirements. It is not maintained and not recommended.
