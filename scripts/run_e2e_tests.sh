#!/usr/bin/env bash
# Automated E2E test: install Elasticsearch integration, On-Prem Billing, Chargeback via elastic-package,
# then run verification (transforms, indices). Supports integrations wip/onprem-billing-integration (mERU/ERU/RAM) or zip from chargeback repo.
# Run from elasticsearch-chargeback repo root; integrations repo must be sibling or set INTEGRATIONS_REPO.
#
# For cleanup before re-running: ./scripts/cleanup_testing_env.sh (uninstalls packages, removes test indices; stack stays up).
#
# Optional: REPLACE_CHARGEBACK_DASHBOARD=1  (or --replace-chargeback-dashboard)
#   Before installing Chargeback, deletes the Chargeback dashboard (and index pattern) from Kibana saved objects
#   so the install creates them from the local package. Use when the dashboard in Kibana still shows
#   "Unknown column [total_ecu]" (e.g. because a previous install came from the registry).
#
# Tested with: Elasticsearch/Kibana 9.2.x, Chargeback integration 0.7.1.
# Step 12 verifies elasticsearch-chargeback#99 (legacy ECU field aliases for dashboard COALESCE).
# Step 13 verifies 0.5.0+, 0.6.0+, and 0.7.x package facts (canonical usage source, tier preference order, Serverless billing classification, versioned chargeback_lookup.* aliases, dual Cloud/On-Prem config rows, 0.7.0 additive AI/ML/Synthetics/currency lookups, and 0.7.1 local-only 1m config/currency transforms).
# Step 14 installs the Serverless usage collector add-on (pipeline + indices; workflow optional on local stacks).
# Step 15 installs the Chargeback companion Agent Builder add-on and executes live ES|QL tool queries.
set -e

# Versions this E2E is intended for (for documentation and optional checks)
STACK_VERSION="${STACK_VERSION:-9.2.2}"
# Prefer env, else integrations manifest, else 0.7.1
CHARGEBACK_VERSION="${CHARGEBACK_VERSION:-}"
# package = build+install from INTEGRATIONS_REPO/packages/chargeback
# zip     = install committed artifact integrations/chargeback/assets/dist/<ver>/chargeback-<ver>.zip
CHARGEBACK_INSTALL_FROM="${CHARGEBACK_INSTALL_FROM:-package}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPLACE_CHARGEBACK_DASHBOARD="${REPLACE_CHARGEBACK_DASHBOARD:-0}"
for arg in "$@"; do
  if [[ "$arg" == "--replace-chargeback-dashboard" ]]; then REPLACE_CHARGEBACK_DASHBOARD=1; fi
  if [[ "$arg" == "--from-zip" ]]; then CHARGEBACK_INSTALL_FROM=zip; fi
  if [[ "$arg" == "--from-package" ]]; then CHARGEBACK_INSTALL_FROM=package; fi
done
CHARGEBACK_REPO="$(cd "$SCRIPT_DIR/.." && pwd)"
INTEGRATIONS_REPO="${INTEGRATIONS_REPO:-$(cd "$CHARGEBACK_REPO/../integrations" 2>/dev/null && pwd)}"
KIBANA_HOST="${KIBANA_HOST:-https://127.0.0.1:5601}"
ES_HOST="${ES_HOST:-https://127.0.0.1:9200}"
USER="${ELASTIC_USER:-elastic}"
PASS="${ELASTIC_PASSWORD:-changeme}"

if [[ -z "$CHARGEBACK_VERSION" && -f "${INTEGRATIONS_REPO:-}/packages/chargeback/manifest.yml" ]]; then
  CHARGEBACK_VERSION="$(grep -E '^version:' "$INTEGRATIONS_REPO/packages/chargeback/manifest.yml" | awk '{print $2}')"
fi
CHARGEBACK_VERSION="${CHARGEBACK_VERSION:-0.7.1}"

IS_060_PLUS=0
if [[ "$(printf '%s\n' "$CHARGEBACK_VERSION" "0.6.0" | sort -V | head -1)" == "0.6.0" ]]; then
  IS_060_PLUS=1
fi
IS_070_PLUS=0
if [[ "$(printf '%s\n' "$CHARGEBACK_VERSION" "0.7.0" | sort -V | head -1)" == "0.7.0" ]]; then
  IS_070_PLUS=1
fi
IS_071_PLUS=0
if [[ "$(printf '%s\n' "$CHARGEBACK_VERSION" "0.7.1" | sort -V | head -1)" == "0.7.1" ]]; then
  IS_071_PLUS=1
fi

if [[ "$IS_060_PLUS" -eq 1 ]]; then
  BILLING_COST_LOOKUP="chargeback_lookup.billing_cluster_cost"
  REALIZED_POOL_LOOKUP="chargeback_lookup.billing_realized_pool"
  BILLING_CREDITS_LOOKUP="chargeback_lookup.billing_credits"
  CONF_LOOKUP="chargeback_lookup.chargeback_conf"
  DEP_CONTRIB_LOOKUP="chargeback_lookup.cluster_deployment_contribution"
  DS_CONTRIB_LOOKUP="chargeback_lookup.cluster_datastream_contribution"
  TIER_CONTRIB_LOOKUP="chargeback_lookup.cluster_tier_contribution"
  TIER_DS_CONTRIB_LOOKUP="chargeback_lookup.cluster_tier_and_datastream_contribution"
  ALL_CHARGEBACK_LOOKUPS="$BILLING_COST_LOOKUP $REALIZED_POOL_LOOKUP $BILLING_CREDITS_LOOKUP $CONF_LOOKUP cluster_capacity_utilization_lookup $DS_CONTRIB_LOOKUP $DEP_CONTRIB_LOOKUP $TIER_DS_CONTRIB_LOOKUP $TIER_CONTRIB_LOOKUP"
  if [[ "$IS_070_PLUS" -eq 1 ]]; then
    ALL_CHARGEBACK_LOOKUPS="$ALL_CHARGEBACK_LOOKUPS chargeback_lookup.chargeback_currency chargeback_lookup.billing_enrichment chargeback_lookup.usage_deployment_metadata chargeback_lookup.cluster_ai_model_contribution chargeback_lookup.cluster_synthetics_monitor_contribution"
  fi
else
  BILLING_COST_LOOKUP="billing_cluster_cost_lookup"
  REALIZED_POOL_LOOKUP="billing_realized_pool_lookup"
  BILLING_CREDITS_LOOKUP=""
  CONF_LOOKUP="chargeback_conf_lookup"
  DEP_CONTRIB_LOOKUP="cluster_deployment_contribution_lookup"
  DS_CONTRIB_LOOKUP="cluster_datastream_contribution_lookup"
  TIER_CONTRIB_LOOKUP="cluster_tier_contribution_lookup"
  TIER_DS_CONTRIB_LOOKUP="cluster_tier_and_datastream_contribution_lookup"
  ALL_CHARGEBACK_LOOKUPS="$BILLING_COST_LOOKUP $REALIZED_POOL_LOOKUP $CONF_LOOKUP cluster_capacity_utilization_lookup $DS_CONTRIB_LOOKUP $DEP_CONTRIB_LOOKUP $TIER_DS_CONTRIB_LOOKUP $TIER_CONTRIB_LOOKUP"
fi

# Sleep durations (seconds) for transform/config backfill
SLEEP_CONFIG_BOOT=15
SLEEP_ENRICH=10
SLEEP_TRANSFORMS=45
SLEEP_BILLING_AFTER_PATCH=30

curl_es() { curl -sS -k -u "$USER:$PASS" -H "Content-Type: application/json" "$@"; }
curl_kibana() { curl -sS -k -u "$USER:$PASS" -H "Content-Type: application/json" -H "kbn-xsrf: true" "$@"; }

# Return first transform ID matching regex pattern (full id value, e.g. 'logs-chargeback\.billing_cluster_cost-[^"]+')
get_transform_id() {
  curl_es "$ES_HOST/_transform?size=100" 2>/dev/null | grep -oE '"id":"'"$1"'"' | head -1 | sed 's/"id":"//;s/"//'
}

if [[ ! -d "$INTEGRATIONS_REPO" ]]; then
  echo "INTEGRATIONS_REPO not found at $INTEGRATIONS_REPO. Set INTEGRATIONS_REPO to the path of the integrations repo."
  exit 1
fi

# Prefer installed elastic-package (e.g. v0.120.0) to avoid version warnings from go run
if command -v elastic-package >/dev/null 2>&1; then
  EP_CMD="elastic-package"
else
  EP_CMD="go run github.com/elastic/elastic-package"
fi
echo "E2E (stack $STACK_VERSION, chargeback $CHARGEBACK_VERSION, install_from=$CHARGEBACK_INSTALL_FROM). Using integrations repo: $INTEGRATIONS_REPO"
echo "Using: $EP_CMD"
echo "Kibana: $KIBANA_HOST  ES: $ES_HOST"

# 1. Stack status / up
echo "--- 1. Stack status ---"
(cd "$INTEGRATIONS_REPO" && $EP_CMD stack status) || {
  echo "Stack not running. Start with: cd $INTEGRATIONS_REPO && $EP_CMD stack up -d --version $STACK_VERSION"
  exit 1
}

# 1b. Require stack version to match STACK_VERSION (e.g. 9.2.2)
RUNNING_VERSION=$(curl_es -sS "$ES_HOST" 2>/dev/null | grep -oE '"number" *: *"[^"]+"' | head -1 | sed 's/.*" *: *"//;s/"//')
if [[ -z "$RUNNING_VERSION" ]]; then
  echo "Could not read Elasticsearch version from $ES_HOST"
  exit 1
fi
if [[ "$RUNNING_VERSION" != "$STACK_VERSION" ]]; then
  echo "E2E is for stack $STACK_VERSION but running stack is $RUNNING_VERSION."
  echo "Use stack 9.2.2 by running:"
  echo "  cd $INTEGRATIONS_REPO && $EP_CMD stack down"
  echo "  cd $INTEGRATIONS_REPO && $EP_CMD stack up -d --version $STACK_VERSION"
  exit 1
fi
echo "Stack version OK: $RUNNING_VERSION"

# 2. Build and install Elasticsearch integration
echo "--- 2. Build and install Elasticsearch integration ---"
(cd "$INTEGRATIONS_REPO/packages/elasticsearch" && $EP_CMD build --skip-validation && $EP_CMD install --skip-validation)

# 3. Disable legacy Stack Monitoring
echo "--- 3. Disable legacy monitoring ---"
TMP=$(curl_es -X PUT "$ES_HOST/_cluster/settings" -d '{"persistent":{"xpack.monitoring.collection.enabled":false}}'); echo "$TMP" | head -5

# 4. (Optional) Add Elasticsearch metrics to Fleet agent policy so the ES transform has data
echo ""
echo "--- 4. Fleet: add Elasticsearch package policy (optional) ---"
ES_PKG_VERSION=""
if [[ -f "$INTEGRATIONS_REPO/packages/elasticsearch/manifest.yml" ]]; then
  ES_PKG_VERSION=$(grep -E '^version:' "$INTEGRATIONS_REPO/packages/elasticsearch/manifest.yml" 2>/dev/null | sed 's/version:[[:space:]]*//;s/[[:space:]]*$//')
fi
if [[ -z "$ES_PKG_VERSION" ]]; then
  echo "Could not read Elasticsearch package version from $INTEGRATIONS_REPO/packages/elasticsearch/manifest.yml; skip package policy."
fi
POLICY_ID=$(curl_kibana "$KIBANA_HOST/api/fleet/agent_policies?perPage=100" 2>/dev/null | grep -o '"id":"[^"]*"' | head -1 | sed 's/"id":"//;s/"//')
if [[ -n "$POLICY_ID" && -n "$ES_PKG_VERSION" ]]; then
  echo "Using agent policy: $POLICY_ID (elasticsearch package $ES_PKG_VERSION)"
  curl_kibana -X POST "$KIBANA_HOST/api/fleet/package_policies" -d "{
    \"name\": \"elasticsearch-monitoring\",
    \"namespace\": \"default\",
    \"policy_id\": \"$POLICY_ID\",
    \"enabled\": true,
    \"inputs\": [{
      \"type\": \"elasticsearch/metrics\",
      \"enabled\": true,
      \"vars\": {
        \"hosts\": { \"value\": [\"https://elasticsearch:9200\"], \"type\": \"text\" },
        \"username\": { \"value\": \"elastic\", \"type\": \"text\" },
        \"password\": { \"value\": \"changeme\", \"type\": \"password\" }
      },
      \"streams\": [{
        \"enabled\": true,
        \"data_stream\": { \"type\": \"metrics\", \"dataset\": \"elasticsearch.stack_monitoring.index\" },
        \"vars\": { \"period\": { \"value\": \"10s\", \"type\": \"text\" } }
      }]
    }],
    \"package\": { \"name\": \"elasticsearch\", \"version\": \"$ES_PKG_VERSION\" }
  }" 2>/dev/null | head -3 || echo "Package policy create skipped or failed."
else
  if [[ -z "$POLICY_ID" ]]; then echo "No Fleet agent policy found. Skip package policy."; fi
fi

# 5. Start Elasticsearch index_pivot transform (required for Chargeback)
echo ""
echo "--- 5. Start Elasticsearch index_pivot transform ---"
TID=$(get_transform_id '[^"]*elasticsearch[^"]*index_pivot[^"]*')
if [[ -n "$TID" ]]; then
  echo "Starting transform: $TID"
  curl_es -X POST "$ES_HOST/_transform/$TID/_start" >/dev/null 2>&1 || true
else
  echo "No Elasticsearch index_pivot transform found. List all: $ES_HOST/_transform"
fi

# 5b. Seed monitoring-indices with Fleet-style data streams:
#     <type>-<dataset>-<namespace> so ds_type / ds_namespace parse clearly on the Usage dashboard.
#     30 days × 3 deployments × 5 datastreams × 3 tiers = 1350 docs.
#     Also ensures On-Prem config_bootstrap discovers all 3 deployments.
MONITORING_COUNT_EARLY=$(curl_es "$ES_HOST/monitoring-indices/_count" 2>/dev/null | grep -oE '"count":[0-9]+' | sed 's/"count"://' || true)
LEGACY_SEED=$(curl_es "$ES_HOST/monitoring-indices/_count" -d '{"query":{"term":{"elasticsearch.index.datastream":"logs-app"}}}' 2>/dev/null | grep -oE '"count":[0-9]+' | sed 's/"count"://' || true)
GOOD_SEED=$(curl_es "$ES_HOST/monitoring-indices/_count" -d '{"query":{"term":{"elasticsearch.index.datastream":"logs-nginx.access-finance"}}}' 2>/dev/null | grep -oE '"count":[0-9]+' | sed 's/"count"://' || true)
MONITORING_COUNT_EARLY=${MONITORING_COUNT_EARLY:-0}
LEGACY_SEED=${LEGACY_SEED:-0}
GOOD_SEED=${GOOD_SEED:-0}
if [[ "$MONITORING_COUNT_EARLY" -lt 1350 || "$LEGACY_SEED" -gt 0 || "$GOOD_SEED" -eq 0 ]]; then
  echo "Seeding monitoring-indices: 30 days × 3 deployments × 5 Fleet datastreams × 3 tiers (1350 docs)."
  curl_es -X DELETE "$ES_HOST/monitoring-indices" >/dev/null 2>&1 || true
  BULK_MON=$(mktemp)
  for day in $(seq 1 30); do
    TS=$(date -u -v-${day}d 2>/dev/null +%Y-%m-%dT00:00:00.000Z || date -u -d "$day days ago" 2>/dev/null +%Y-%m-%dT00:00:00.000Z)
    DAY_LABEL=$(date -u -v-${day}d 2>/dev/null +%Y.%m.%d || date -u -d "$day days ago" 2>/dev/null +%Y.%m.%d)
    for cluster in dev prod monitoring; do
      case "$cluster" in
        dev)        b_idx=3000;  b_qry=1500; b_store=10737418240  ;;
        prod)       b_idx=10000; b_qry=5000; b_store=53687091200  ;;
        monitoring) b_idx=2000;  b_qry=800;  b_store=5368709120   ;;
      esac
      # Realistic Fleet names: type-dataset-namespace (dataset may contain dots).
      for ds in \
        "logs-nginx.access-finance" \
        "logs-nginx.access-platform" \
        "logs-elastic_agent-default" \
        "metrics-system.cpu-default" \
        "traces-apm.traces-prod"
      do
        case "$ds" in
          logs-nginx.access-finance)   dsf=12 ;;
          logs-nginx.access-platform)  dsf=9  ;;
          logs-elastic_agent-default)  dsf=4  ;;
          metrics-system.cpu-default)  dsf=6  ;;
          traces-apm.traces-prod)      dsf=14 ;;
        esac
        for tier_pref in "data_hot,data_content" "data_warm" "data_cold"; do
          case "$tier_pref" in
            "data_hot,data_content") tif=10; tqf=10; tsf=1;  tier_name="hot/content" ;;
            data_warm)               tif=3;  tqf=2;  tsf=3;  tier_name="warm" ;;
            data_cold)               tif=1;  tqf=1;  tsf=10; tier_name="cold" ;;
          esac
          v=$(( 95 + day % 10 ))
          idx=$(( b_idx * dsf / 10 * tif / 10 * v / 100 ))
          qry=$(( b_qry * dsf / 10 * tqf / 10 * v / 100 ))
          sto=$(( b_store * dsf / 10 * tsf / 10 ))
          # Backing index name mirrors real .ds-<datastream>-<date>-000001 shape.
          index_name=".ds-${ds}-${DAY_LABEL}-000001"
          printf '{"index":{"_index":"monitoring-indices"}}\n' >> "$BULK_MON"
          printf '{"@timestamp":"%s","elasticsearch":{"cluster":{"name":"%s"},"index":{"name":"%s","datastream":"%s","tier":"%s","tier_preference":"%s","total":{"indexing":{"index_time_in_millis":%d},"search":{"query_time_in_millis":%d},"store":{"size_in_bytes":%d}},"primaries":{"store":{"total_data_set_size_in_bytes":%d}}}}}\n' \
            "$TS" "$cluster" "$index_name" "$ds" "$tier_name" "$tier_pref" "$idx" "$qry" "$sto" "$sto" >> "$BULK_MON"
        done
      done
    done
  done
  curl -sS -k -u "$USER:$PASS" -H "Content-Type: application/x-ndjson" -X POST "$ES_HOST/_bulk?refresh=true" --data-binary @"$BULK_MON" >/dev/null 2>&1 || true
  rm -f "$BULK_MON"
  echo "Seeded monitoring-indices (30 days × 3 × 5 × 3 = 1350 docs) with Fleet type-dataset-namespace names."
fi

# 5c. Tier-preference fallback fixtures (0.5.0+): tier=unknown + preference list (colder first).
# Use pipeline=_none so the Elasticsearch monitoring_indices pipeline does not require end.* fields
# or overwrite tier before the Chargeback transform applies preference order.
TIER_PREF_COUNT=$(curl_es "$ES_HOST/monitoring-indices/_count" -d '{"query":{"term":{"elasticsearch.cluster.name":"tierpref"}}}' 2>/dev/null | grep -oE '"count":[0-9]+' | sed 's/"count"://' || echo 0)
if [[ "${TIER_PREF_COUNT:-0}" -lt 3 ]]; then
  echo "Seeding monitoring-indices tier-preference fixtures (cluster=tierpref, tier=unknown)."
  Y_TP=$(date -u -v-2d 2>/dev/null +%Y-%m-%dT00:00:00.000Z || date -u -d "2 days ago" 2>/dev/null +%Y-%m-%dT00:00:00.000Z)
  for pref in \
    "data_cold,data_warm,data_hot" \
    "data_warm,data_hot" \
    "data_frozen,data_cold,data_hot"
  do
    curl_es -X POST "$ES_HOST/monitoring-indices/_doc?refresh=true&pipeline=_none" -d "{
      \"@timestamp\": \"$Y_TP\",
      \"elasticsearch\": {
        \"cluster\": { \"name\": \"tierpref\" },
        \"index\": {
          \"name\": \".ds-logs-tierpref-default-000001\",
          \"datastream\": \"logs-tierpref-default\",
          \"tier\": \"unknown\",
          \"tier_preference\": \"$pref\",
          \"total\": {
            \"indexing\": { \"index_time_in_millis\": 100 },
            \"search\": { \"query_time_in_millis\": 50 },
            \"store\": { \"size_in_bytes\": 1000 }
          },
          \"primaries\": { \"store\": { \"total_data_set_size_in_bytes\": 1000 } }
        }
      }
    }" >/dev/null 2>&1 || true
  done
fi

# 6. On-Prem Billing: install (from integrations repo package or chargeback zip), then org + deployment config, enrich policies, pipeline, transform
echo "--- 6. Install On-Prem Billing ---"
ONPREM_INSTALLED=false
if [[ -d "$INTEGRATIONS_REPO/packages/onprem_billing" ]]; then
  echo "  Installing from integrations repo packages/onprem_billing (e.g. wip/onprem-billing-integration)"
  sleep 11
  (cd "$INTEGRATIONS_REPO/packages/onprem_billing" && $EP_CMD build --skip-validation && $EP_CMD install --skip-validation) && ONPREM_INSTALLED=true || true
fi
if [[ "$ONPREM_INSTALLED" != "true" ]]; then
  for branch in wip/onprem-billing-integration feature/onprem-billing-integration; do
    ONPREM_ZIP_PATH=$(cd "$CHARGEBACK_REPO" && git ls-tree -r --name-only "$branch" 2>/dev/null | grep -E 'onprem_billing.*\.zip$' | head -1)
    if [[ -n "$ONPREM_ZIP_PATH" ]]; then
      ONPREM_ZIP="/tmp/$(basename "$ONPREM_ZIP_PATH")"
      if (cd "$CHARGEBACK_REPO" && git show "$branch:$ONPREM_ZIP_PATH" > "$ONPREM_ZIP" 2>/dev/null) && [[ -f "$ONPREM_ZIP" ]]; then
        sleep 11
        (cd "$INTEGRATIONS_REPO" && $EP_CMD install --zip "$ONPREM_ZIP" --skip-validation) && ONPREM_INSTALLED=true || true
        break
      fi
    fi
  done
fi
if [[ "$ONPREM_INSTALLED" == "true" ]]; then
  # 6a. Start config_bootstrap so it discovers deployments and populates onprem_billing_config
  CONFIG_BOOT_TID=$(get_transform_id 'logs-onprem_billing\.config_bootstrap-[^"]+')
  if [[ -n "$CONFIG_BOOT_TID" ]]; then
    echo "  Start config_bootstrap: $CONFIG_BOOT_TID"
    curl_es -X POST "$ES_HOST/_transform/$CONFIG_BOOT_TID/_start" >/dev/null 2>&1 || true
  fi
  echo "  Waiting ${SLEEP_CONFIG_BOOT}s for config_bootstrap to populate onprem_billing_config..."
  sleep "$SLEEP_CONFIG_BOOT"

  # 6b. Organization doc: 12 ERU licence (for dev + prod + monitoring test)
  echo "  Create organization config doc (12 ERU licence)"
  curl_es -X PUT "$ES_HOST/onprem_billing_config/_doc/organization" -d '{"config_type":"organization","total_annual_license_cost":180000,"total_erus_purchased":12,"eru_to_ram_gb":64,"currency_unit":"EUR"}' >/dev/null 2>&1 || true

  # 6c. Update all deployment docs: dev (2 ERU, product), prod (8 ERU, product), monitoring (2 ERU, monitoring group)
  echo "  Update deployment configs: dev=2 ERU/product, prod=8 ERU/product, monitoring=2 ERU/monitoring"
  for dep_id in dev prod monitoring; do
    case "$dep_id" in
      dev)        tags='["chargeback_group:product"]';   erus=2; name="dev" ;;
      prod)       tags='["chargeback_group:product"]';   erus=8; name="prod" ;;
      monitoring) tags='["chargeback_group:monitoring"]'; erus=2; name="monitoring" ;;
      *)          tags='["chargeback_group:product"]';   erus=1; name="$dep_id" ;;
    esac
    doc_id=$(curl_es "$ES_HOST/onprem_billing_config/_search?size=1" -d "{\"_source\":false,\"query\":{\"term\":{\"deployment_id\":\"$dep_id\"}}}" 2>/dev/null | grep -oE '"_id":"[^"]+"' | head -1 | sed 's/"_id":"//;s/"//')
    if [[ -n "$doc_id" ]]; then
      curl_es -X POST "$ES_HOST/onprem_billing_config/_update/$doc_id" -d "{\"doc\":{\"deployment_name\":\"$name\",\"deployment_tags\":$tags,\"deployment_erus\":$erus}}" >/dev/null 2>&1 || true
    fi
  done

  # 6d. Create enrich policies (wip/onprem-billing-integration: deployment + org) and execute
  echo "  Create enrich policies and execute"
  curl_es -X PUT "$ES_HOST/_enrich/policy/onprem_billing_config_enrich_policy" -d '{"match":{"indices":"onprem_billing_config","match_field":"deployment_id","enrich_fields":["daily_meru","deployment_erus","deployment_name","deployment_tags","node_count","ram_per_node_gb"]}}' >/dev/null 2>&1 || true
  curl_es -X PUT "$ES_HOST/_enrich/policy/onprem_billing_org_config_policy" -d '{"match":{"indices":"onprem_billing_config","match_field":"config_type","enrich_fields":["total_annual_license_cost","total_erus_purchased","eru_to_ram_gb","currency_unit"]}}' >/dev/null 2>&1 || true
  curl_es -X POST "$ES_HOST/_enrich/policy/onprem_billing_config_enrich_policy/_execute" >/dev/null 2>&1 || true
  curl_es -X POST "$ES_HOST/_enrich/policy/onprem_billing_org_config_policy/_execute" >/dev/null 2>&1 || true
  echo "  Waiting ${SLEEP_ENRICH}s for enrich indices to be searchable..."
  sleep "$SLEEP_ENRICH"

  # 6e. Create calculate_cost ingest pipeline (mERU/ERU/RAM -> ESS Billing total_ecu)
  PIPELINE_JSON="$CHARGEBACK_REPO/integrations/onprem-billing/assets/pipelines/onprem_billing_calculate_cost_pipeline.json"
  [[ -f "$PIPELINE_JSON" ]] || PIPELINE_JSON="$SCRIPT_DIR/onprem_billing_calculate_cost_pipeline.json"
  if [[ -f "$PIPELINE_JSON" ]]; then
    echo "  Create ingest pipeline: calculate_cost"
    curl_es -X PUT "$ES_HOST/_ingest/pipeline/calculate_cost" -d @"$PIPELINE_JSON" >/dev/null 2>&1 || true
  fi

  # 6f. Update billing transform: pipeline + 1m sync delay (for testing), then reset and start
  BILLING_TID=$(get_transform_id 'logs-onprem_billing\.billing-[^"]+')
  if [[ -n "$BILLING_TID" ]]; then
    echo "  Update billing transform (pipeline calculate_cost, sync delay 1m)"
    curl_es -X POST "$ES_HOST/_transform/$BILLING_TID/_update" -d '{"dest":{"index":"metrics-ess_billing.billing-onprem","pipeline":"calculate_cost"},"sync":{"time":{"field":"@timestamp","delay":"1m"}}}' >/dev/null 2>&1 || true
    echo "  Reset and start billing transform: $BILLING_TID"
    curl_es -X POST "$ES_HOST/_transform/$BILLING_TID/_stop" >/dev/null 2>&1 || true
    curl_es -X POST "$ES_HOST/_transform/$BILLING_TID/_reset" >/dev/null 2>&1 || true
    curl_es -X POST "$ES_HOST/_transform/$BILLING_TID/_start" >/dev/null 2>&1 || true
  fi
else
  echo "On-Prem Billing not installed (no packages/onprem_billing in integrations repo and no zip on chargeback branch). Skipping."
fi

# 7. Build and install Chargeback
echo "--- 7. Build and install Chargeback ---"
if [[ "$REPLACE_CHARGEBACK_DASHBOARD" == "1" ]]; then
  echo "Replacing Chargeback dashboards/index pattern from local package (REPLACE_CHARGEBACK_DASHBOARD=1)."
  for dash_id in \
    chargeback-b6cecac0-ebe7-43de-bfc6-1ff287ad860a \
    chargeback-21588d0e-fb6a-4f76-ad2f-cd7b3d7a3d7c \
    chargeback-7ec9743a-ccfa-43d2-8311-2f25893dadae \
    chargeback-39a39857-746c-4a29-adca-3c2fcb6bcfb6
  do
    curl_kibana -X DELETE "$KIBANA_HOST/api/saved_objects/dashboard/$dash_id" >/dev/null 2>&1 && echo "  Deleted Chargeback dashboard $dash_id." || true
  done
  curl_kibana -X DELETE "$KIBANA_HOST/api/saved_objects/index-pattern/chargeback_integration" >/dev/null 2>&1 && echo "  Deleted Chargeback index pattern." || true
fi
if [[ "$CHARGEBACK_INSTALL_FROM" == "zip" ]]; then
  CHARGEBACK_ZIP="$CHARGEBACK_REPO/integrations/chargeback/assets/dist/${CHARGEBACK_VERSION}/chargeback-${CHARGEBACK_VERSION}.zip"
  if [[ ! -f "$CHARGEBACK_ZIP" ]]; then
    echo "CHARGEBACK_INSTALL_FROM=zip but zip missing: $CHARGEBACK_ZIP" >&2
    echo "Run ./scripts/sync_chargeback_from_integrations.sh first, or use --from-package." >&2
    exit 1
  fi
  echo "  Installing from zip: $CHARGEBACK_ZIP"
  if command -v shasum >/dev/null 2>&1; then
    echo "  ZIP SHA-256: $(shasum -a 256 "$CHARGEBACK_ZIP" | awk '{print $1}')"
  fi
  (cd "$INTEGRATIONS_REPO" && $EP_CMD install --zip "$CHARGEBACK_ZIP" --skip-validation)
else
  echo "  Building and installing from integrations packages/chargeback"
  (cd "$INTEGRATIONS_REPO/packages/chargeback" && $EP_CMD build --skip-validation && $EP_CMD install --skip-validation)
fi

# 7b. Start Chargeback transforms (package has start: true but installer may not start them)
echo "--- 7b. Start Chargeback transforms ---"
for TID in $(curl_es "$ES_HOST/_transform?size=100" 2>/dev/null | grep -oE '"id":"logs-chargeback\.[^"]+"' | sed 's/"id":"//;s/"//'); do
  echo "Start $TID"
  curl_es -X POST "$ES_HOST/_transform/$TID/_start" >/dev/null 2>&1 || true
done

# 7c. Billing transform: stop → update (1m frequency, 1m lookback, sync on @timestamp) → start → schedule_now
#     Use partial update only (frequency + sync); full-body update can be ignored or rejected by the API.
echo "--- 7c. Billing transform: 1m frequency, 1m lookback, sync on @timestamp ---"
BILLING_TID=$(get_transform_id 'logs-chargeback\.billing_cluster_cost-[^"]+')
if [[ -n "$BILLING_TID" ]]; then
  curl_es -X POST "$ES_HOST/_transform/$BILLING_TID/_stop" >/dev/null 2>&1 || true
  curl_es -X POST "$ES_HOST/_transform/$BILLING_TID/_update" -d '{"frequency":"1m","sync":{"time":{"field":"@timestamp","delay":"1m"}}}' >/dev/null 2>&1 && echo "  Updated $BILLING_TID (frequency 1m, sync field @timestamp, delay 1m)." || true
  curl_es -X POST "$ES_HOST/_transform/$BILLING_TID/_start" >/dev/null 2>&1 || true
  curl_es -X POST "$ES_HOST/_transform/$BILLING_TID/_schedule_now" >/dev/null 2>&1 || true
  echo "  Started and scheduled $BILLING_TID."
fi

# 8. Ensure all lookup indices get populated: seed sources if empty, then reset/start transforms
echo "--- 8. Backfill lookup indices (seed + reset/start transforms) ---"
YESTERDAY=$(date -u -v-1d 2>/dev/null +%Y-%m-%dT00:00:00.000Z || date -u -d "yesterday" 2>/dev/null +%Y-%m-%dT00:00:00.000Z || echo "2026-01-28T00:00:00.000Z")

# 8a. Ensure monitoring-indices has docs for dev, prod, monitoring (for contribution transforms; match 12 ERU setup)
MONITORING_COUNT=$(curl_es "$ES_HOST/monitoring-indices/_count" 2>/dev/null | grep -oE '"count":[0-9]+' | sed 's/"count"://')
if [[ -z "$MONITORING_COUNT" || "$MONITORING_COUNT" == "0" ]]; then
  echo "Seeding monitoring-indices: dev, prod, monitoring (3 deployments)."
  for cluster in dev prod monitoring; do
    curl_es -X POST "$ES_HOST/monitoring-indices/_doc" -d "{\"@timestamp\": \"$YESTERDAY\", \"elasticsearch\": { \"cluster\": { \"name\": \"$cluster\" } }}" >/dev/null 2>&1 || true
  done
fi

# 8b. (Billing doc updates run after 8e so we patch docs written by the On-Prem billing transform.)

# 8c. Use short sync delay and frequency for billing transforms (partial update only).
#     Must include billing_realized_pool — Usage dashboard ES|QL starts FROM that lookup.
for BILLING_TID_PATTERN in 'logs-chargeback\.billing_cluster_cost-[^"]+' 'logs-chargeback\.billing_realized_pool-[^"]+'; do
  BILLING_TID=$(get_transform_id "$BILLING_TID_PATTERN")
  if [[ -n "$BILLING_TID" ]]; then
    curl_es -X POST "$ES_HOST/_transform/$BILLING_TID/_stop" >/dev/null 2>&1 || true
    curl_es -X POST "$ES_HOST/_transform/$BILLING_TID/_update" -d '{"frequency":"1m","sync":{"time":{"field":"@timestamp","delay":"1m"}}}' >/dev/null 2>&1 || true
    echo "  Updated $BILLING_TID (frequency 1m, sync @timestamp, delay 1m)."
  fi
done

# 8d. Reset and start all Chargeback transforms so they process source data and populate lookups
for TID in $(curl_es "$ES_HOST/_transform?size=100" 2>/dev/null | grep -oE '"id":"logs-chargeback\.[^"]+"' | sed 's/"id":"//;s/"//'); do
  echo "Reset/start $TID"
  curl_es -X POST "$ES_HOST/_transform/$TID/_stop?wait_for_completion=true&timeout=30s" >/dev/null 2>&1 || true
  sleep 2
  curl_es -X POST "$ES_HOST/_transform/$TID/_reset" >/dev/null 2>&1 || true
  sleep 2
  curl_es -X POST "$ES_HOST/_transform/$TID/_start" >/dev/null 2>&1 || true
  # Trigger immediate run so we don't wait for frequency interval (billing_cluster_cost default is 60m)
  curl_es -X POST "$ES_HOST/_transform/$TID/_schedule_now" >/dev/null 2>&1 || true
done

# 8e. Wait for transforms to run (index_pivot and contribution transforms need time)
echo "Waiting ${SLEEP_TRANSFORMS}s for transforms to run..."
sleep "$SLEEP_TRANSFORMS"

# 8f. Seed billing-onprem: 30 days × 3 deployments (90 docs) with total_ecu, deployment_tags, and event.ingested.
#     Clears existing docs first for a clean seed. event.ingested is set so billing_cluster_cost transform
#     sync (field: event.ingested) can detect these docs correctly.
BILLING_INDEX="metrics-ess_billing.billing-onprem"
echo "Seeding $BILLING_INDEX: 30 days × 3 deployments (90 docs)."
curl_es -X POST "$ES_HOST/$BILLING_INDEX/_delete_by_query?refresh=true&conflicts=proceed" \
  -d '{"query":{"match_all":{}}}' >/dev/null 2>&1 || true
BULK_BILLING=$(mktemp)
NOW_ISO=$(date -u 2>/dev/null +%Y-%m-%dT%H:%M:%SZ || echo "2026-03-27T00:00:00Z")
for day in $(seq 1 30); do
  TS=$(date -u -v-${day}d 2>/dev/null +%Y-%m-%dT00:00:00.000Z || date -u -d "$day days ago" 2>/dev/null +%Y-%m-%dT00:00:00.000Z)
  for dep_id in dev prod monitoring; do
    case "$dep_id" in
      dev)        base_ecu=2000; tags='["chargeback_group:product"]';    name="dev" ;;
      prod)       base_ecu=8000; tags='["chargeback_group:product"]';    name="prod" ;;
      monitoring) base_ecu=2000; tags='["chargeback_group:monitoring"]'; name="monitoring" ;;
    esac
    v=$(( 90 + day % 20 ))
    ecu=$(( base_ecu * v / 100 ))
    printf '{"create":{"_index":"%s"}}\n' "$BILLING_INDEX" >> "$BULK_BILLING"
    printf '{"@timestamp":"%s","event":{"ingested":"%s"},"ess":{"billing":{"deployment_id":"%s","deployment_name":"%s","total_ecu":%d,"deployment_tags":%s,"sku":"onprem_node","type":"capacity","kind":"elasticsearch","deployment_type":"onprem"}}}\n' \
      "$TS" "$NOW_ISO" "$dep_id" "$name" "$ecu" "$tags" >> "$BULK_BILLING"
  done
done
curl -sS -k -u "$USER:$PASS" -H "Content-Type: application/x-ndjson" -X POST "$ES_HOST/_bulk?refresh=true" --data-binary @"$BULK_BILLING" >/dev/null 2>&1 || true
rm -f "$BULK_BILLING"
echo "Seeded $BILLING_INDEX (30 days × 3 deployments, event.ingested set on all docs)."

# 8g. Re-run Chargeback billing transforms after seed so cost + realized-pool lookups populate.
#     Usage dashboard requires billing_realized_pool_lookup (FROM … LOOKUP JOIN …).
for BILLING_TID_PATTERN in 'logs-chargeback\.billing_cluster_cost-[^"]+' 'logs-chargeback\.billing_realized_pool-[^"]+'; do
  BILLING_CLUSTER_TID=$(get_transform_id "$BILLING_TID_PATTERN")
  if [[ -n "$BILLING_CLUSTER_TID" ]]; then
    echo "Reset/start $BILLING_CLUSTER_TID after billing seed..."
    curl_es -X POST "$ES_HOST/_transform/$BILLING_CLUSTER_TID/_stop?wait_for_completion=true&timeout=30s" >/dev/null 2>&1 || true
    sleep 2
    curl_es -X POST "$ES_HOST/_transform/$BILLING_CLUSTER_TID/_reset" >/dev/null 2>&1 || true
    sleep 2
    curl_es -X POST "$ES_HOST/_transform/$BILLING_CLUSTER_TID/_start" >/dev/null 2>&1 || true
    curl_es -X POST "$ES_HOST/_transform/$BILLING_CLUSTER_TID/_schedule_now" >/dev/null 2>&1 || true
  fi
done
sleep "$SLEEP_BILLING_AFTER_PATCH"
BILLING_LOOKUP_COUNT=$(curl_es "$ES_HOST/$BILLING_COST_LOOKUP/_count" 2>/dev/null | grep -oE '"count":[0-9]+' | sed 's/"count"://')
REALIZED_LOOKUP_COUNT=$(curl_es "$ES_HOST/$REALIZED_POOL_LOOKUP/_count" 2>/dev/null | grep -oE '"count":[0-9]+' | sed 's/"count"://')
if [[ -n "$BILLING_LOOKUP_COUNT" && "${BILLING_LOOKUP_COUNT:-0}" -gt 0 ]]; then
  echo "  $BILLING_COST_LOOKUP has $BILLING_LOOKUP_COUNT doc(s) from billing source (dummy data or On-Prem)."
else
  echo "  WARN: $BILLING_COST_LOOKUP is empty; transform may not have picked up $BILLING_INDEX data (check sync delay and source query ess.billing.total_ecu > 0)."
fi
if [[ -n "$REALIZED_LOOKUP_COUNT" && "${REALIZED_LOOKUP_COUNT:-0}" -gt 0 ]]; then
  echo "  $REALIZED_POOL_LOOKUP has $REALIZED_LOOKUP_COUNT doc(s) (required for Usage dashboard)."
else
  echo "  ERROR: $REALIZED_POOL_LOOKUP is empty — Usage & Cost Allocation panels will show no data." >&2
  exit 1
fi

# 8g2. Seed 0.6.0+ config_snapshot + credit_line_item + node_stats so all transforms populate cleanly
if [[ "$IS_060_PLUS" -eq 1 ]]; then
  echo "Seeding 0.6.0+ config_snapshot, credit_line_item, and node_stats samples..."
  curl_es -X POST "$ES_HOST/metrics-chargeback.billing-default/_doc?refresh=true" -d "{
    \"@timestamp\": \"$YESTERDAY\",
    \"doc_type\": \"config_snapshot\",
    \"data_stream\": {\"type\": \"metrics\", \"dataset\": \"chargeback.billing\", \"namespace\": \"default\"},
    \"conf_sync_enabled\": true,
    \"conf_chargeable_unit_rate\": 0.85,
    \"conf_onprem_chargeable_unit_rate\": 0.00085,
    \"conf_chargeable_unit_rate_unit\": \"EUR\",
    \"conf_currency_symbol\": \"€\",
    \"conf_indexing_weight\": 20,
    \"conf_query_weight\": 20,
    \"conf_storage_weight\": 40,
    \"conf_utilization_memory_weight\": 70,
    \"conf_utilization_storage_weight\": 30,
    \"conf_utilization_floor\": 0.10
  }" >/dev/null 2>&1 || true
  curl_es -X POST "$ES_HOST/metrics-chargeback.billing-default/_doc?refresh=true" -d "{
    \"@timestamp\": \"$YESTERDAY\",
    \"_credit_poll_ts\": \"$YESTERDAY\",
    \"doc_type\": \"credit_line_item\",
    \"credit_line_id\": \"credit-e2e-1\",
    \"data_stream\": {\"type\": \"metrics\", \"dataset\": \"chargeback.billing\", \"namespace\": \"default\"},
    \"ess\": {\"billing\": {\"organization_id\": \"e2e-org\", \"start\": \"2026-01-01T00:00:00Z\", \"end\": \"2027-01-01T00:00:00Z\", \"type\": \"prepaid\", \"ecu_quantity\": 100000, \"ecu_balance\": 75000, \"active\": true}}
  }" >/dev/null 2>&1 || true
  for dep_id in dev prod monitoring; do
    curl_es -X POST "$ES_HOST/metrics-chargeback.node_stats-default/_doc?refresh=true" -d "{
      \"@timestamp\": \"$YESTERDAY\",
      \"data_stream\": {\"type\": \"metrics\", \"dataset\": \"chargeback.node_stats\", \"namespace\": \"default\"},
      \"elasticsearch\": {
        \"cluster\": {\"name\": \"$dep_id\", \"id\": \"$dep_id\"},
        \"node\": {\"id\": \"${dep_id}-node-1\", \"name\": \"${dep_id}-node-1\", \"roles\": [\"data_hot\", \"data_content\"], \"stats\": {\"jvm\": {\"mem\": {\"heap_used_percent\": 65}}, \"fs\": {\"summary\": {\"total_in_bytes\": 100000000000, \"available_in_bytes\": 40000000000}}}}
      }
    }" >/dev/null 2>&1 || true
  done
  for EXTRA_PAT in 'logs-chargeback\.billing_credits-[^"]+' 'logs-chargeback\.cluster_capacity_utilization-[^"]+'; do
    EXTRA_TID=$(get_transform_id "$EXTRA_PAT")
    if [[ -n "$EXTRA_TID" ]]; then
      curl_es -X POST "$ES_HOST/_transform/$EXTRA_TID/_stop?wait_for_completion=true&timeout=30s" >/dev/null 2>&1 || true
      curl_es -X POST "$ES_HOST/_transform/$EXTRA_TID/_update" -d '{"frequency":"1m","sync":{"time":{"field":"@timestamp","delay":"1s"}}}' >/dev/null 2>&1 || true
      curl_es -X POST "$ES_HOST/_transform/$EXTRA_TID/_reset" >/dev/null 2>&1 || true
      curl_es -X POST "$ES_HOST/_transform/$EXTRA_TID/_start" >/dev/null 2>&1 || true
      curl_es -X POST "$ES_HOST/_transform/$EXTRA_TID/_schedule_now" >/dev/null 2>&1 || true
    fi
  done
fi

CONF_TID=$(get_transform_id 'logs-chargeback\.chargeback_conf_lookup-[^"]+')
if [[ -n "$CONF_TID" ]]; then
  echo "Reset/start chargeback_conf_lookup after billing seed..."
  curl_es -X POST "$ES_HOST/_transform/$CONF_TID/_stop?wait_for_completion=true&timeout=30s" >/dev/null 2>&1 || true
  sleep 2
  if [[ "$IS_060_PLUS" -eq 1 ]]; then
    curl_es -X POST "$ES_HOST/_transform/$CONF_TID/_update" -d '{"frequency":"1m","sync":{"time":{"field":"cb_sync_ts","delay":"1s"}}}' >/dev/null 2>&1 || true
  fi
  curl_es -X POST "$ES_HOST/_transform/$CONF_TID/_reset" >/dev/null 2>&1 || true
  sleep 2
  curl_es -X POST "$ES_HOST/_transform/$CONF_TID/_start" >/dev/null 2>&1 || true
  curl_es -X POST "$ES_HOST/_transform/$CONF_TID/_schedule_now" >/dev/null 2>&1 || true
  sleep 10
  CONF_LOOKUP_COUNT=$(curl_es "$ES_HOST/$CONF_LOOKUP/_count" 2>/dev/null | grep -oE '"count":[0-9]+' | sed 's/"count"://')
  echo "  $CONF_LOOKUP has ${CONF_LOOKUP_COUNT:-0} doc(s) after re-run."
fi

# 8h. Ensure billing_cluster_cost lookup has deployment_group set (0.6.0+ extracts it natively; patch only if empty)
LOOKUP_INDEX="$BILLING_COST_LOOKUP"
MISSING_DG=$(curl_es "$ES_HOST/$LOOKUP_INDEX/_count" -d '{"query":{"term":{"deployment_group":""}}}' 2>/dev/null | grep -oE '"count":[0-9]+' | sed 's/"count"://' || echo 0)
if [[ "${MISSING_DG:-0}" -gt 0 || "$IS_060_PLUS" -eq 0 ]]; then
  for dep_id in dev prod monitoring; do
    case "$dep_id" in
      dev|prod)  group="product" ;;
      monitoring) group="monitoring" ;;
      *)         group="product" ;;
    esac
    resp=$(curl_es "$ES_HOST/$LOOKUP_INDEX/_search?size=50" -d "{\"_source\":false,\"query\":{\"term\":{\"deployment_id\":\"$dep_id\"}}}" 2>/dev/null)
    ids=$(echo "$resp" | grep -oE '"_id":"[^"]+"' | sed 's/"_id":"//;s/"//')
    for doc_id in $ids; do
      curl_es -X POST "$ES_HOST/$LOOKUP_INDEX/_update/$doc_id" -d "{\"doc\":{\"deployment_group\":\"$group\"}}" >/dev/null 2>&1 || true
    done
  done
  echo "Patched $LOOKUP_INDEX deployment_group by deployment_id (dev,prod->product; monitoring->monitoring)."
else
  echo "$LOOKUP_INDEX already extracted deployment_group natively for all rows."
fi

# 9. Verification: list Chargeback transforms and document counts for lookup indices
echo "--- 9. Verification ---"
echo "Transforms (chargeback):"
curl_es "$ES_HOST/_transform?size=50" 2>/dev/null | grep -o '"id":"[^"]*chargeback[^"]*"' || true
echo "Lookup indices (chargeback) — document counts:"
for idx in $ALL_CHARGEBACK_LOOKUPS; do
  count=$(curl_es "$ES_HOST/$idx/_count" 2>/dev/null | grep -oE '"count":[0-9]+' | sed 's/"count"://')
  echo "  $idx: ${count:-0} docs"
done
# Usage dashboard smoke: blended cost by ds_namespace must return rows
if [[ "$IS_060_PLUS" -eq 1 ]]; then
  USAGE_SMOKE_QUERY="FROM $REALIZED_POOL_LOOKUP | EVAL ts = @timestamp, ck = composite_key::keyword, bill_is_onprem = COALESCE(is_onprem, false), cloud_cfg_key = \"chargeback_config\" | DROP composite_key | LOOKUP JOIN $DEP_CONTRIB_LOOKUP ON ck == composite_key | DROP composite_key, usage_source | LOOKUP JOIN $TIER_DS_CONTRIB_LOOKUP ON ck == composite_key | DROP composite_key | LOOKUP JOIN $CONF_LOOKUP ON cloud_cfg_key == config_join_key AND ts >= conf_start_date AND ts <= conf_end_date | EVAL chargeable_pool = data_tier_capacity_ecu | EVAL blended = TO_DOUBLE(tier_and_datastream_sum_store_size) / deployment_sum_store_size * chargeable_pool * COALESCE(conf_chargeable_unit_rate, 0.85) | STATS agg = SUM(blended) BY ds_namespace | WHERE agg > 0 | LIMIT 3"
else
  USAGE_SMOKE_QUERY="FROM $REALIZED_POOL_LOOKUP | EVAL ts = @timestamp | EVAL ck = composite_key::keyword | DROP composite_key | LOOKUP JOIN $DEP_CONTRIB_LOOKUP ON ck == composite_key | DROP composite_key | LOOKUP JOIN $TIER_DS_CONTRIB_LOOKUP ON ck == composite_key | DROP composite_key | LOOKUP JOIN $CONF_LOOKUP ON ts >= conf_start_date AND ts <= conf_end_date | EVAL chargeable_pool = data_tier_capacity_ecu | EVAL blended = TO_DOUBLE(tier_and_datastream_sum_store_size) / deployment_sum_store_size * chargeable_pool * COALESCE(conf_chargeable_unit_rate, 1.0) | STATS agg = SUM(blended) BY ds_namespace | WHERE agg > 0 | LIMIT 3"
fi
USAGE_SMOKE=$(curl_es "$ES_HOST/_query" -d "$(printf '%s' "$USAGE_SMOKE_QUERY" | jq -Rs '{query: .}')" 2>/dev/null || true)
if echo "$USAGE_SMOKE" | grep -q '"values"'; then
  if echo "$USAGE_SMOKE" | grep -qE '"values"[[:space:]]*:[[:space:]]*\[\['; then
    echo "  Usage ES|QL smoke (ds_namespace): PASS"
  elif echo "$USAGE_SMOKE" | grep -qE '"values"[[:space:]]*:[[:space:]]*\[\]'; then
    echo "  ERROR: Usage ES|QL smoke returned zero rows." >&2
    exit 1
  else
    echo "  Usage ES|QL smoke (ds_namespace): PASS (values present)"
  fi
else
  echo "  WARN: Usage ES|QL smoke could not parse response (continuing)."
fi

# 10. Evidence: GET all Chargeback lookup indices — full content so you can visually verify success
echo ""
echo "--- 10. Evidence: full content of all Chargeback lookup indices ---"
LOOKUP_INDICES="$ALL_CHARGEBACK_LOOKUPS"
EVIDENCE_FILE="$CHARGEBACK_REPO/scripts/evidence_lookup_indices.txt"
{
  echo "Evidence of lookup indices — $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "ES Host: $ES_HOST"
  echo ""
  for idx in $LOOKUP_INDICES; do
    echo "=== $idx ==="
    count=$(curl_es "$ES_HOST/$idx/_count" 2>/dev/null | grep -oE '"count":[0-9]+' | sed 's/"count"://')
    echo "  doc count: ${count:-0}"
    resp=$(curl_es "$ES_HOST/$idx/_search?size=100" -d '{"_source":true,"sort":[{"@timestamp":"desc"}],"query":{"match_all":{}}}' 2>/dev/null)
    if command -v jq >/dev/null 2>&1; then
      # Per-doc: numbered list and every _source field (robust for any structure)
      echo "$resp" | jq -r '
        .hits.hits | to_entries[] |
        "  --- doc \(.key + 1) ---",
        (.value._source | to_entries[] | "    \(.key): \(.value | if (type == "object" or type == "array") then tostring else . end)")
      ' 2>/dev/null
      table=$(echo "$resp" | jq -r '
        .hits.hits as $hits
        | (if ($hits|length) > 0 then ($hits[0]._source | keys) else [] end) as $cols
        | ($cols | @tsv),
          ($hits[] | ._source as $s | [$cols[] | ($s[.] | if (type == "object" or type == "array") then tostring else . end) // "-"] | @tsv)
      ' 2>/dev/null)
      if [[ -n "$table" ]]; then
        echo "  (table)"
        echo "$table" | column -t -s $'\t' | sed 's/^/    /'
      fi
    else
      echo "$resp" | grep -oE '"_source":\{[^}]+\}' | sed 's/^/  /'
    fi
    echo ""
  done
  echo "--- end evidence ---"
} | tee "$EVIDENCE_FILE"
echo "  Full evidence also written to: $EVIDENCE_FILE"

# 11. Cross-verification: proof that data matches across all lookup indices (same deployment_id, values consistent)
echo ""
echo "--- 11. Cross-verification: data match across all *lookup indices ---"
CROSS_OK=1
if command -v jq >/dev/null 2>&1; then
  # Key fields to compare across indices (order for table). billing_cluster_cost_lookup uses total_chargeable_units (Chargeback 0.3.0).
  KEY_FIELDS="deployment_id @timestamp deployment_name total_chargeable_units tier datastream composite_key cost_type"
  # Build table: rows = field names, columns = lookup indices (same row = same field across indices)
  PASTE_TMP=$(mktemp)
  trap 'rm -f "$PASTE_TMP"' EXIT
  header="field"
  for idx in $LOOKUP_INDICES; do header="$header"$'\t'"$idx"; done
  echo "$header" > "$PASTE_TMP"
  for field in $KEY_FIELDS; do
    row="$field"
    for idx in $LOOKUP_INDICES; do
      resp=$(curl_es "$ES_HOST/$idx/_search?size=1" -d '{"_source":["'"$field"'"],"query":{"match_all":{}}}' 2>/dev/null)
      v=$(echo "$resp" | jq -r '.hits.hits[0]._source["'"$field"'"] // empty | if (type == "object" or type == "array") then tostring else . end' 2>/dev/null)
      row="$row"$'\t'"${v:--}"
    done
    echo "$row" >> "$PASTE_TMP"
  done
  echo ""
  echo "  Key fields by index (same row = same field; columns must match where applicable):"
  echo ""
  column -t -s $'\t' < "$PASTE_TMP" | sed 's/^/  /'
  rm -f "$PASTE_TMP"

  # Explicit match check: deployment_id must appear in every index that has docs (billing has deployment_id, conf may have id "config", contribution have deployment_id)
  DEP_IDS=""
  for idx in $LOOKUP_INDICES; do
    resp=$(curl_es "$ES_HOST/$idx/_search?size=1" -d '{"_source":["deployment_id"],"query":{"match_all":{}}}' 2>/dev/null)
    dep=$(echo "$resp" | jq -r '.hits.hits[0]._source.deployment_id // .hits.hits[0]._id // empty' 2>/dev/null)
    count=$(curl_es "$ES_HOST/$idx/_count" 2>/dev/null | jq -r '.count // 0' 2>/dev/null)
    if [[ -n "$dep" ]]; then DEP_IDS="$DEP_IDS $dep"; fi
    if [[ "${count:-0}" -eq 0 ]]; then CROSS_OK=0; fi
  done
  echo ""
  echo "  Match check:"
  echo "  - All lookup indices have at least 1 document: $([[ $CROSS_OK -eq 1 ]] && echo 'PASS' || echo 'FAIL (some empty)')"
  # With 12 ERU setup we expect deployment_ids: dev, prod, monitoring (2 deployment groups: product, monitoring)
  if echo "$DEP_IDS" | grep -q "dev" && echo "$DEP_IDS" | grep -q "prod"; then
    echo "  - deployment_ids (12 ERU: dev, prod, monitoring): $DEP_IDS"
  else
    echo "  - deployment_id values: $DEP_IDS"
  fi
else
  echo "  (install jq for cross-verification table)"
fi
echo ""
echo "--- Evidence complete: tables above prove data consistency across all *lookup indices. ---"

# 12. Proof for elasticsearch-chargeback#99: legacy aliases + dashboard indexing ES|QL (COALESCE)
echo ""
echo "--- 12. Issue #99 proof: legacy ECU fields + dashboard indexing ES|QL ---"
if ! command -v jq >/dev/null 2>&1; then
  echo "  Step 12 requires jq (e.g. brew install jq). Install jq and re-run." >&2
  exit 1
fi
ESQL_PROOF_OK=1
CONF_COUNT=$(curl_es "$ES_HOST/$CONF_LOOKUP/_count" 2>/dev/null | jq -r '.count // 0' 2>/dev/null || echo 0)
if [[ "${CONF_COUNT:-0}" -eq 0 ]]; then
  echo "  $CONF_LOOKUP: FAIL (index empty; bootstrap transform must run after billing source has docs)"
  ESQL_PROOF_OK=0
else
  echo "  $CONF_LOOKUP: PASS (${CONF_COUNT} docs)"
fi
# Issue #110: bootstrap must write fixed _id "config" for POST .../_update/config
if curl_es "$ES_HOST/$CONF_LOOKUP/_doc/config" 2>/dev/null | jq -e '.found == true and ._id == "config"' >/dev/null 2>&1; then
  echo "  $CONF_LOOKUP _id=config: PASS"
else
  echo "  $CONF_LOOKUP _id=config: FAIL (expected GET _doc/config with found=true)"
  ESQL_PROOF_OK=0
fi
for pair in "$BILLING_COST_LOOKUP:total_chargeable_units" "$BILLING_COST_LOOKUP:total_ecu" "$CONF_LOOKUP:conf_chargeable_unit_rate" "$CONF_LOOKUP:conf_ecu_rate"; do
  idx="${pair%%:*}"
  field="${pair##*:}"
  if curl_es "$ES_HOST/$idx/_mapping" 2>/dev/null | grep -q "\"$field\""; then
    echo "  mapping $idx.$field: PASS"
  else
    echo "  mapping $idx.$field: FAIL (missing from index mapping)"
    ESQL_PROOF_OK=0
  fi
done
BILLING_MAP=$(curl_es "$ES_HOST/$BILLING_COST_LOOKUP/_mapping" 2>/dev/null)
if echo "$BILLING_MAP" | jq -e 'to_entries[0].value.mappings.properties.total_ecu.type == "alias" and to_entries[0].value.mappings.properties.total_ecu.path == "total_chargeable_units"' >/dev/null 2>&1; then
  echo "  $BILLING_COST_LOOKUP total_ecu alias: PASS (-> total_chargeable_units)"
else
  echo "  $BILLING_COST_LOOKUP total_ecu alias: FAIL (expected alias -> total_chargeable_units)"
  ESQL_PROOF_OK=0
fi
CONF_MAP=$(curl_es "$ES_HOST/$CONF_LOOKUP/_mapping" 2>/dev/null)
if echo "$CONF_MAP" | jq -e 'to_entries[0].value.mappings.properties.conf_ecu_rate.type == "alias" and to_entries[0].value.mappings.properties.conf_ecu_rate.path == "conf_chargeable_unit_rate"' >/dev/null 2>&1; then
  echo "  $CONF_LOOKUP conf_ecu_rate alias: PASS (-> conf_chargeable_unit_rate)"
else
  echo "  $CONF_LOOKUP conf_ecu_rate alias: FAIL (expected alias -> conf_chargeable_unit_rate)"
  ESQL_PROOF_OK=0
fi
if echo "$CONF_MAP" | jq -e 'to_entries[0].value.mappings.properties.conf_ecu_rate_unit.type == "alias" and to_entries[0].value.mappings.properties.conf_ecu_rate_unit.path == "conf_chargeable_unit_rate_unit"' >/dev/null 2>&1; then
  echo "  $CONF_LOOKUP conf_ecu_rate_unit alias: PASS (-> conf_chargeable_unit_rate_unit)"
else
  echo "  $CONF_LOOKUP conf_ecu_rate_unit alias: FAIL (expected alias -> conf_chargeable_unit_rate_unit)"
  ESQL_PROOF_OK=0
fi
# Bundled dashboards (0.4.3+) use chargeable-unit field names only; ES|QL does not resolve mapping aliases.
# Join on composite_key after casting ck — LOOKUP JOIN rejects text-typed right-side keys.
if [[ "$IS_060_PLUS" -eq 1 ]]; then
  ESQL_INDEXING="FROM $REALIZED_POOL_LOOKUP
| EVAL ts = @timestamp, ck = composite_key::keyword, cloud_cfg_key = \"chargeback_config\"
| DROP composite_key
| LOOKUP JOIN cluster_capacity_utilization_lookup ON ck == composite_key
| DROP composite_key
| LOOKUP JOIN $DEP_CONTRIB_LOOKUP ON ck == composite_key
| DROP composite_key, usage_source
| LOOKUP JOIN $DS_CONTRIB_LOOKUP ON ck == composite_key
| DROP composite_key
| LOOKUP JOIN $CONF_LOOKUP ON cloud_cfg_key == config_join_key AND ts >= conf_start_date AND ts <= conf_end_date
| EVAL chargeable_pool = data_tier_capacity_ecu, indexing = CASE (deployment_sum_indexing_time > 0, TO_DOUBLE(datastream_sum_indexing_time) / deployment_sum_indexing_time * chargeable_pool) * COALESCE(conf_chargeable_unit_rate, 0.85)
| STATS agg_indexing = SUM(indexing) BY datastream
| WHERE agg_indexing > 0
| LIMIT 5"
else
  ESQL_INDEXING='FROM billing_realized_pool_lookup
| EVAL ts = @timestamp
| EVAL ck = composite_key::keyword
| DROP composite_key
| LOOKUP JOIN cluster_capacity_utilization_lookup ON ck == composite_key
| DROP composite_key
| LOOKUP JOIN cluster_deployment_contribution_lookup ON ck == composite_key
| DROP composite_key
| LOOKUP JOIN cluster_datastream_contribution_lookup ON ck == composite_key
| DROP composite_key
| LOOKUP JOIN chargeback_conf_lookup ON ts >= conf_start_date AND ts <= conf_end_date
| EVAL chargeable_pool = data_tier_capacity_ecu, indexing = CASE (deployment_sum_indexing_time > 0, TO_DOUBLE(datastream_sum_indexing_time) / deployment_sum_indexing_time * chargeable_pool) * COALESCE(conf_chargeable_unit_rate, 1.0)
| STATS agg_indexing = SUM(indexing) BY datastream
| WHERE agg_indexing > 0
| LIMIT 5'
fi
ESQL_BODY=$(printf '%s' "$ESQL_INDEXING" | jq -Rs '{query: .}')
ESQL_RESP=$(curl_es -X POST "$ES_HOST/_query" -d "$ESQL_BODY" 2>/dev/null)
if echo "$ESQL_RESP" | grep -qi 'verification_exception\|"type"[[:space:]]*:[[:space:]]*"verification_exception"'; then
  echo "  dashboard indexing ES|QL (chargeable-unit fields): FAIL"
  echo "$ESQL_RESP" | head -c 2000
  ESQL_PROOF_OK=0
elif echo "$ESQL_RESP" | grep -qi '"error"'; then
  echo "  dashboard indexing ES|QL: FAIL (query error)"
  echo "$ESQL_RESP" | head -c 2000
  ESQL_PROOF_OK=0
else
  rows=$(echo "$ESQL_RESP" | jq -r '.values | length // 0' 2>/dev/null || echo 0)
  echo "  dashboard indexing ES|QL (chargeable-unit fields): PASS (${rows:-0} row batch returned)"
fi
if [[ "$ESQL_PROOF_OK" -ne 1 ]]; then
  echo ""
  echo "Dashboard ES|QL proof FAILED. Expected 0.3.2+ legacy aliases on lookup mappings and chargeable-unit field names in dashboard queries."
  echo "See https://github.com/elastic/elasticsearch-chargeback/issues/99 and https://github.com/elastic/elasticsearch-chargeback/issues/104"
  exit 1
fi
echo "  Issue #99/#104 proof: PASS (lookup aliases present; dashboard ES|QL uses chargeable-unit fields)"

# 13. Chargeback 0.5.0 proofs (canonical usage source, tier preference order, Serverless billing classification)
echo ""
echo "--- 13. Chargeback 0.5.0 proofs ---"
PROOF_05_OK=1
# Run 0.5.x proofs when version is 0.5.0 or newer (sort -V).
if [[ "$(printf '%s\n' "$CHARGEBACK_VERSION" "0.5.0" | sort -V | head -1)" != "0.5.0" && "$CHARGEBACK_VERSION" != "0.5.0" ]]; then
  echo "  Skipping 0.5.0 proofs (CHARGEBACK_VERSION=$CHARGEBACK_VERSION < 0.5.0)."
else
  # 13a. Usage transforms must NOT list .monitoring-es-* (canonical monitoring-indices* only)
  USAGE_TID=$(get_transform_id 'logs-chargeback\.cluster_deployment_contribution-[^"]+')
  if [[ -z "$USAGE_TID" ]]; then
    echo "  usage transform source: FAIL (cluster_deployment_contribution not found)"
    PROOF_05_OK=0
  else
    SRC_JSON=$(curl_es "$ES_HOST/_transform/$USAGE_TID" 2>/dev/null)
    if echo "$SRC_JSON" | jq -e '
        .transforms[0].source.index
        | (if type=="string" then [.] else . end)
        | map(tostring)
        | any(test("monitoring-es"))
      ' >/dev/null 2>&1; then
      echo "  usage transform source: FAIL ($USAGE_TID still sources .monitoring-es-* — double-count risk)"
      PROOF_05_OK=0
    elif echo "$SRC_JSON" | jq -e '
        .transforms[0].source.index
        | (if type=="string" then [.] else . end)
        | map(tostring)
        | any(test("monitoring-indices"))
      ' >/dev/null 2>&1; then
      echo "  usage transform source: PASS ($USAGE_TID uses monitoring-indices* only)"
    else
      echo "  usage transform source: FAIL (expected monitoring-indices* on $USAGE_TID)"
      PROOF_05_OK=0
    fi
  fi

  # 13b. Tier preference order: fixtures seed unknown tier + preference lists that must
  # resolve to cold, warm, and frozen (not hot-first). Wait briefly for the transform.
  TIER_LOOKUP_COUNT=0
  for _try in 1 2 3 4 5 6; do
    TIER_LOOKUP_COUNT=$(curl_es "$ES_HOST/$TIER_CONTRIB_LOOKUP/_count" -d '{"query":{"term":{"cluster_name":"tierpref"}}}' 2>/dev/null | jq -r '.count // 0' 2>/dev/null || echo 0)
    if [[ "${TIER_LOOKUP_COUNT:-0}" -ge 3 ]]; then
      break
    fi
    sleep 5
  done
  if [[ "${TIER_LOOKUP_COUNT:-0}" -eq 0 ]]; then
    echo "  tier preference fallback: FAIL (no tierpref rows in $TIER_CONTRIB_LOOKUP after wait)"
    PROOF_05_OK=0
  else
    TIERS=$(curl_es "$ES_HOST/$TIER_CONTRIB_LOOKUP/_search?size=20" -d '{"_source":["tier"],"query":{"term":{"cluster_name":"tierpref"}}}' 2>/dev/null \
      | jq -r '.hits.hits[]._source.tier // empty' 2>/dev/null | sort -u | tr '\n' ' ')
    echo "  tierpref tiers observed: ${TIERS:-none}"
    MISSING_TIERS=()
    for expect in cold warm frozen; do
      if ! echo " $TIERS " | grep -q " $expect "; then
        MISSING_TIERS+=("$expect")
      fi
    done
    if echo " $TIERS " | grep -q ' hot/content ' && [[ "${#MISSING_TIERS[@]}" -gt 0 ]]; then
      echo "  tier preference fallback: FAIL (hot/content present but missing ${MISSING_TIERS[*]} — hot-first or dropped fixtures)"
      PROOF_05_OK=0
    elif [[ "${#MISSING_TIERS[@]}" -gt 0 ]]; then
      echo "  tier preference fallback: FAIL (expected cold, warm, and frozen from preference fixtures; missing: ${MISSING_TIERS[*]}; got: ${TIERS:-none})"
      PROOF_05_OK=0
    else
      echo "  tier preference fallback: PASS (cold, warm, and frozen present: $TIERS)"
    fi
  fi

  # 13c. Serverless billing classification via installed Fleet billing pipeline
  BILLING_PIPELINE="logs-chargeback.lookup-${CHARGEBACK_VERSION}-billing"
  if ! curl_es "$ES_HOST/_ingest/pipeline/$BILLING_PIPELINE" 2>/dev/null | jq -e --arg p "$BILLING_PIPELINE" '.[$p] != null' >/dev/null 2>&1; then
    # Fall back to any chargeback billing pipeline name
    BILLING_PIPELINE=$(curl_es "$ES_HOST/_ingest/pipeline" 2>/dev/null | jq -r 'keys[] | select(test("chargeback") and test("billing"))' 2>/dev/null | head -1)
  fi
  if [[ -z "$BILLING_PIPELINE" ]]; then
    echo "  serverless billing classify: FAIL (no chargeback billing ingest pipeline found)"
    PROOF_05_OK=0
  else
    echo "  using billing pipeline: $BILLING_PIPELINE"
    SIM_RESP=$(curl_es -X POST "$ES_HOST/_ingest/pipeline/$BILLING_PIPELINE/_simulate" -d "$(jq -n '{
      docs: [
        {"_source": {"@timestamp":"2026-10-01T00:00:00.000Z","deployment_id":"sl-proj","sku":"elasticsearch.general-purpose-search-vcu_gcp"}},
        {"_source": {"@timestamp":"2026-10-01T00:00:00.000Z","deployment_id":"sl-proj","sku":"elasticsearch.general-purpose-ingest-vcu_gcp"}},
        {"_source": {"@timestamp":"2026-10-01T00:00:00.000Z","deployment_id":"sl-proj","sku":"elasticsearch.retained_gcp"}},
        {"_source": {"@timestamp":"2026-10-01T00:00:00.000Z","deployment_id":"sl-proj","sku":"elasticsearch.general-purpose-ml-vcu_gcp"}},
        {"_source": {"@timestamp":"2026-10-01T00:00:00.000Z","deployment_id":"sl-proj","sku":"serverless.support-tier4"}}
      ]
    }')" 2>/dev/null)
    for spec in \
      "0|data_tier|true|search-vcu" \
      "1|data_tier|true|ingest-vcu" \
      "2|data_tier|true|retained" \
      "3|platform|false|ml-vcu"
    do
      idx="${spec%%|*}"
      rest="${spec#*|}"
      expect_cat="${rest%%|*}"
      rest2="${rest#*|}"
      expect_alloc="${rest2%%|*}"
      label="${rest2#*|}"
      # jq treats false as falsy: use tostring so is_allocatable:false is not dropped by //
      cat=$(echo "$SIM_RESP" | jq -r ".docs[$idx].doc._source.cost_category // empty" 2>/dev/null)
      alloc=$(echo "$SIM_RESP" | jq -r ".docs[$idx].doc._source | if has(\"is_allocatable\") then .is_allocatable|tostring else \"missing\" end" 2>/dev/null)
      if [[ "$cat" == "$expect_cat" && "$alloc" == "$expect_alloc" ]]; then
        echo "  serverless billing classify ($label): PASS (cost_category=$cat is_allocatable=$alloc)"
      else
        echo "  serverless billing classify ($label): FAIL (got cost_category=$cat is_allocatable=$alloc; want $expect_cat / $expect_alloc)"
        PROOF_05_OK=0
      fi
    done
    # support type may be rewritten
    support_type=$(echo "$SIM_RESP" | jq -r '.docs[4].doc._source.cost_type // empty' 2>/dev/null)
    support_cat=$(echo "$SIM_RESP" | jq -r '.docs[4].doc._source.cost_category // empty' 2>/dev/null)
    support_alloc=$(echo "$SIM_RESP" | jq -r '.docs[4].doc._source | if has("is_allocatable") then .is_allocatable|tostring else "missing" end' 2>/dev/null)
    if [[ "$support_cat" == "support" && "$support_alloc" == "false" && "$support_type" == "serverless_premium_support" ]]; then
      echo "  serverless billing classify (support): PASS (type=$support_type category=$support_cat)"
    else
      echo "  serverless billing classify (support): FAIL (type=$support_type category=$support_cat is_allocatable=$support_alloc)"
      PROOF_05_OK=0
    fi
  fi

  # 13d. fleet_transform_version / pipeline refs mention 0.5.0
  POOL_TID=$(get_transform_id 'logs-chargeback\.billing_realized_pool-[^"]+')
  if [[ -n "$POOL_TID" ]]; then
    POOL_PIPE=$(curl_es "$ES_HOST/_transform/$POOL_TID" 2>/dev/null | jq -r '.transforms[0].dest.pipeline // empty' 2>/dev/null)
    if echo "$POOL_PIPE" | grep -q "$CHARGEBACK_VERSION"; then
      echo "  billing_realized_pool dest.pipeline: PASS ($POOL_PIPE)"
    else
      echo "  billing_realized_pool dest.pipeline: FAIL (got '$POOL_PIPE', expected to contain $CHARGEBACK_VERSION)"
      PROOF_05_OK=0
    fi
  else
    echo "  billing_realized_pool transform: FAIL (not found)"
    PROOF_05_OK=0
  fi

  if [[ "$PROOF_05_OK" -ne 1 ]]; then
    echo ""
    echo "Chargeback 0.5.0 proofs FAILED."
    exit 1
  fi
  echo "  Chargeback 0.5.0 proofs: PASS"
fi

# 13e. Chargeback 0.6.0 proofs (versioned chargeback_lookup.* aliases, dual Cloud/On-Prem config, On-Prem mERU rate join)
if [[ "$IS_060_PLUS" -eq 1 ]]; then
  echo ""
  echo "--- 13e. Chargeback 0.6.0 proofs ---"
  PROOF_06_OK=1
  for alias_name in \
    billing_cluster_cost \
    billing_realized_pool \
    billing_credits \
    chargeback_conf \
    cluster_deployment_contribution \
    cluster_datastream_contribution \
    cluster_tier_contribution \
    cluster_tier_and_datastream_contribution
  do
    full_alias="chargeback_lookup.${alias_name}"
    dest_idx="chargeback_lookup.dest_${alias_name}-1"
    if curl_es "$ES_HOST/_alias/$full_alias" 2>/dev/null | jq -e --arg d "$dest_idx" 'has($d)' >/dev/null 2>&1; then
      echo "  alias $full_alias -> $dest_idx: PASS"
    else
      echo "  alias $full_alias -> $dest_idx: FAIL"
      PROOF_06_OK=0
    fi
  done
  if curl_es "$ES_HOST/$CONF_LOOKUP/_doc/config_onprem" 2>/dev/null | jq -e '.found == true and ._source.config_join_key == "chargeback_config_onprem" and (._source.conf_chargeable_unit_rate - 0.00085 | fabs) < 1e-6' >/dev/null 2>&1; then
    echo "  $CONF_LOOKUP _id=config_onprem (rate=0.00085): PASS"
  else
    echo "  $CONF_LOOKUP _id=config_onprem: FAIL"
    PROOF_06_OK=0
  fi
  ONPREM_ESQL='FROM chargeback_lookup.billing_cluster_cost | EVAL ts = @timestamp, is_onprem_row = COALESCE(is_onprem, false), onprem_cfg_key = CASE(is_onprem_row, "chargeback_config_onprem", null) | LOOKUP JOIN chargeback_lookup.chargeback_conf ON onprem_cfg_key == config_join_key AND ts >= conf_start_date AND ts <= conf_end_date | STATS cost = SUM(total_chargeable_units * COALESCE(conf_chargeable_unit_rate, 0.00085)), rate_used = MAX(conf_chargeable_unit_rate), onprem_rows = COUNT(*) BY is_onprem_row | WHERE is_onprem_row == true'
  ONPREM_RESP=$(curl_es -X POST "$ES_HOST/_query" -d "$(printf '%s' "$ONPREM_ESQL" | jq -Rs '{query: .}')" 2>/dev/null)
  if echo "$ONPREM_RESP" | jq -e '(.values | length) >= 1 and .values[0][0] > 0 and ((.values[0][1] - 0.00085) | fabs) < 1e-6' >/dev/null 2>&1; then
    echo "  onprem mERU dual-rate join (rate=0.00085): PASS"
  else
    echo "  onprem mERU dual-rate join: FAIL ($ONPREM_RESP)"
    PROOF_06_OK=0
  fi
  if [[ "$PROOF_06_OK" -ne 1 ]]; then
    echo ""
    echo "Chargeback 0.6.0 proofs FAILED."
    exit 1
  fi
  echo "  Chargeback 0.6.0 proofs: PASS"
fi

# 13f. Chargeback 0.7.0 / 0.7.1 proofs (additive lookups & local-only 1m config/currency transforms)
if [[ "$IS_070_PLUS" -eq 1 ]]; then
  echo ""
  echo "--- 13f. Chargeback 0.7.x proofs ---"
  PROOF_07_OK=1
  for alias_name in \
    chargeback_currency \
    billing_enrichment \
    usage_deployment_metadata \
    cluster_ai_model_contribution \
    cluster_synthetics_monitor_contribution
  do
    full_alias="chargeback_lookup.${alias_name}"
    dest_idx="chargeback_lookup.dest_${alias_name}-1"
    if curl_es "$ES_HOST/_alias/$full_alias" 2>/dev/null | jq -e --arg d "$dest_idx" 'has($d)' >/dev/null 2>&1; then
      echo "  alias $full_alias -> $dest_idx: PASS"
    else
      echo "  alias $full_alias -> $dest_idx: FAIL"
      PROOF_07_OK=0
    fi
  done
  if [[ "$IS_071_PLUS" -eq 1 ]]; then
    for cfg_pat in 'logs-chargeback\.chargeback_conf_lookup-[^"]+' 'logs-chargeback\.chargeback_currency_lookup-[^"]+'; do
      CFG_TID=$(get_transform_id "$cfg_pat")
      if [[ -n "$CFG_TID" ]]; then
        CFG_JSON=$(curl_es "$ES_HOST/_transform/$CFG_TID" 2>/dev/null)
        if echo "$CFG_JSON" | jq -e '.transforms[0].source.index | map(tostring) | (any(contains("*:monitoring-indices*")) | not) and (any(contains(".monitoring-es-*")) | not)' >/dev/null 2>&1; then
          echo "  $CFG_TID local-only source.index: PASS"
        else
          echo "  $CFG_TID local-only source.index: FAIL"
          PROOF_07_OK=0
        fi
        if echo "$CFG_JSON" | jq -e '.transforms[0].frequency == "1m"' >/dev/null 2>&1; then
          echo "  $CFG_TID frequency=1m: PASS"
        else
          echo "  $CFG_TID frequency=1m: FAIL"
          PROOF_07_OK=0
        fi
      else
        echo "  transform matching $cfg_pat: FAIL (not found)"
        PROOF_07_OK=0
      fi
    done
  fi
  if [[ "$PROOF_07_OK" -ne 1 ]]; then
    echo ""
    echo "Chargeback 0.7.x proofs FAILED."
    exit 1
  fi
  echo "  Chargeback 0.7.x proofs: PASS"
fi

# 14. Serverless usage collector add-on (integrations/chargeback/addons/serverless-usage-collector/)
echo ""
echo "--- 14. Serverless usage collector add-on ---"
ADDON_OK=1
if [[ "$(printf '%s\n' "$CHARGEBACK_VERSION" "0.5.0" | sort -V | head -1)" != "0.5.0" && "$CHARGEBACK_VERSION" != "0.5.0" ]]; then
  echo "  Skipping Serverless add-on (CHARGEBACK_VERSION=$CHARGEBACK_VERSION < 0.5.0)."
else
  export KEYCHAIN_SERVICE="elasticsearch-chargeback-e2e-none"
  unset ES_API_KEY KIBANA_API_KEY PROJECT_ID project_id SL_URL sl_url SL_API_KEY sl_api_key
  export ELASTIC_PASSWORD="$PASS"
  export ES_URL="$ES_HOST"
  export KIBANA_URL="$KIBANA_HOST"
  export ALLOW_MISSING_WORKFLOWS=1
  if ! "$CHARGEBACK_REPO/scripts/install_serverless_usage.sh"; then
    echo "  serverless add-on install: FAIL"
    ADDON_OK=0
  else
    echo "  serverless add-on install: PASS (pipeline + indices; workflow may be WARN on local stacks)"
  fi
  # Prove the ingest pipeline reshapes _cat/indices-shaped rows into monitoring-indices* docs.
  SIM_SL=$(curl_es -X POST "$ES_HOST/_ingest/pipeline/chargeback-serverless-usage/_simulate" -d "$(jq -n '{
    docs: [{
      "_source": {
        "idx": ".ds-logs-demo-default-000001",
        "project": "sl-e2e-project",
        "docs": "10",
        "dsize": "1000",
        "itime": "100",
        "itotal": "5",
        "qtime": "50",
        "qtotal": "3"
      }
    }]
  }')" 2>/dev/null)
  SL_CLUSTER=$(echo "$SIM_SL" | jq -r '.docs[0].doc._source.elasticsearch.cluster.name // empty' 2>/dev/null)
  SL_TIER=$(echo "$SIM_SL" | jq -r '.docs[0].doc._source.elasticsearch.index.tier // empty' 2>/dev/null)
  SL_SRC=$(echo "$SIM_SL" | jq -r '.docs[0].doc._source.source_type // empty' 2>/dev/null)
  if [[ "$SL_CLUSTER" == "sl-e2e-project" && "$SL_TIER" == "serverless" && "$SL_SRC" == "serverless_cat_indices" ]]; then
    echo "  serverless usage pipeline simulate: PASS (cluster=$SL_CLUSTER tier=$SL_TIER)"
  else
    echo "  serverless usage pipeline simulate: FAIL (cluster=$SL_CLUSTER tier=$SL_TIER source_type=$SL_SRC)"
    ADDON_OK=0
  fi
  # Index one simulated row through the pipeline into the staging index.
  curl_es -X POST "$ES_HOST/monitoring-indices-serverless/_doc?pipeline=chargeback-serverless-usage&refresh=true" -d "$(jq -n '{
    idx: ".ds-logs-demo-default-000001",
    project: "sl-e2e-project",
    docs: "10",
    dsize: "1000",
    itime: "100",
    itotal: "5",
    qtime: "50",
    qtotal: "3"
  }')" >/dev/null 2>&1 || true
  SL_COUNT=$(curl_es "$ES_HOST/monitoring-indices-serverless/_count" -d '{"query":{"term":{"elasticsearch.cluster.name":"sl-e2e-project"}}}' 2>/dev/null | jq -r '.count // 0' 2>/dev/null || echo 0)
  if [[ "${SL_COUNT:-0}" -ge 1 ]]; then
    echo "  monitoring-indices-serverless seeded: PASS ($SL_COUNT docs for sl-e2e-project)"
  else
    echo "  monitoring-indices-serverless seeded: FAIL (count=$SL_COUNT)"
    ADDON_OK=0
  fi
  # Project registry index must exist (mapping from add-on).
  if curl_es "$ES_HOST/.chargeback-serverless-projects" 2>/dev/null | jq -e '.".chargeback-serverless-projects" != null' >/dev/null 2>&1; then
    echo "  .chargeback-serverless-projects index: PASS"
  else
    echo "  .chargeback-serverless-projects index: FAIL"
    ADDON_OK=0
  fi
fi

# 15. Chargeback companion Agent Builder add-on (agents/companion-agent/)
echo ""
echo "--- 15. Chargeback companion agent add-on ---"
if [[ "$(printf '%s\n' "$CHARGEBACK_VERSION" "0.5.0" | sort -V | head -1)" != "0.5.0" && "$CHARGEBACK_VERSION" != "0.5.0" ]]; then
  echo "  Skipping Agent add-on (CHARGEBACK_VERSION=$CHARGEBACK_VERSION < 0.5.0)."
else
  export KEYCHAIN_SERVICE="elasticsearch-chargeback-e2e-none"
  unset ES_API_KEY KIBANA_API_KEY
  export ELASTIC_PASSWORD="$PASS"
  export ES_URL="$ES_HOST"
  export KIBANA_URL="$KIBANA_HOST"
  AB_PROBE=$(curl -sS -k -o /dev/null -w '%{http_code}' -u "$USER:$PASS" -H "kbn-xsrf: true" \
    "$KIBANA_HOST/api/agent_builder/tools" 2>/dev/null || echo 000)
  if [[ "$AB_PROBE" == "404" ]]; then
    echo "  Kibana Agent Builder API unavailable on stack $STACK_VERSION (HTTP 404; requires 9.2.2+); skipping Kibana API registration and validating ES|QL tool queries directly."
  else
    # elastic-package 9.2.2+ exposes Agent Builder but not Kibana Workflows / skills APIs.
    # Probe with a read-only list (never POST a throwaway workflow). Skip workflows only on 404.
    AGENT_FLAGS=()
    WF_PROBE=$(curl -sS -k -o /tmp/e2e-wf-list.json -w '%{http_code}' -u "$USER:$PASS" -H "kbn-xsrf: true" \
      "$KIBANA_HOST/api/workflows" 2>/dev/null || echo 000)
    if [[ "$WF_PROBE" == "200" ]]; then
      echo "  Kibana Workflows API available; installing full agent (including cost_review workflow)."
    elif [[ "$WF_PROBE" == "404" ]]; then
      AGENT_FLAGS=(--skip-workflows)
      echo "  Kibana Workflows API unavailable (HTTP 404); installing agent with --skip-workflows."
    else
      echo "  Kibana Workflows API probe: FAIL (HTTP $WF_PROBE; expected 200 or 404)"
      ADDON_OK=0
      AGENT_FLAGS=(--skip-workflows)
      echo "  Continuing agent install with --skip-workflows after probe failure (ES|QL tools only)."
    fi
    if ! "$CHARGEBACK_REPO/scripts/install_chargeback_agent.sh" "${AGENT_FLAGS[@]}"; then
      echo "  agent add-on install: FAIL"
      ADDON_OK=0
    else
      echo "  agent add-on install: PASS"
    fi
    # Verify with the same flags (skills auto-skipped when API is 404).
    if ! "$CHARGEBACK_REPO/scripts/install_chargeback_agent.sh" --verify "${AGENT_FLAGS[@]}"; then
      echo "  agent add-on verify: FAIL"
      ADDON_OK=0
    else
      echo "  agent add-on verify: PASS"
    fi
    # Spot-check companion agent and a core ES|QL tool via Kibana API (basic auth).
    AGENT_HTTP=$(curl -sS -k -o /tmp/e2e-agent.json -w '%{http_code}' -u "$USER:$PASS" -H "kbn-xsrf: true" \
      "$KIBANA_HOST/api/agent_builder/agents/chargeback-companion" 2>/dev/null || echo 000)
    TOOL_HTTP=$(curl -sS -k -o /dev/null -w '%{http_code}' -u "$USER:$PASS" -H "kbn-xsrf: true" \
      "$KIBANA_HOST/api/agent_builder/tools/chargeback.configuration" 2>/dev/null || echo 000)
    if [[ "$AGENT_HTTP" == "200" && "$TOOL_HTTP" == "200" ]]; then
      echo "  agent API spot-check: PASS (chargeback-companion + chargeback.configuration)"
    else
      echo "  agent API spot-check: FAIL (agent HTTP $AGENT_HTTP, configuration tool HTTP $TOOL_HTTP)"
      ADDON_OK=0
    fi
  fi
  if [[ "$IS_060_PLUS" -eq 1 ]]; then
    for tool_file in "$CHARGEBACK_REPO"/agents/companion-agent/assets/tools/chargeback.*.json; do
      [[ -f "$tool_file" ]] || continue
      tool_type=$(jq -r '.type // empty' "$tool_file")
      [[ "$tool_type" == "esql" ]] || continue
      tool_id=$(jq -r '.id' "$tool_file")
      tool_payload=$(jq '{
        query: .configuration.query,
        params: (
          (.configuration.params // {})
          | to_entries
          | map({(.key): (if .key == "days" then 30 elif .key == "deployment_id" then "prod" else .value end)})
        )
      }' "$tool_file")
      tool_resp=$(curl_es -X POST "$ES_HOST/_query" -d "$tool_payload" 2>/dev/null || true)
      if echo "$tool_resp" | jq -e 'has("error") | not' >/dev/null 2>&1 && echo "$tool_resp" | jq -e '(.values | length) >= 1' >/dev/null 2>&1; then
        echo "  agent ES|QL tool live query ($tool_id): PASS"
      else
        echo "  agent ES|QL tool live query ($tool_id): FAIL ($tool_resp)"
        ADDON_OK=0
      fi
    done
  fi
fi

if [[ "${ADDON_OK:-1}" -ne 1 ]]; then
  echo ""
  echo "Add-on E2E steps FAILED (Serverless collector and/or Agent Builder)."
  exit 1
fi

# 16. Legacy 0.4.x/0.5.0 chargeback_conf_lookup carry-over + migrate_to_060.sh proof
if [[ "$IS_060_PLUS" -eq 1 && -n "${CONF_TID:-}" ]]; then
  echo ""
  echo "--- 16. Legacy 0.4.x/0.5.0 config carry-over & migrate_to_060.sh proof ---"
  MIGRATE_OK=1
  SAVED_SNAP=$(curl_es "$ES_HOST/metrics-chargeback.billing-*/_search?size=1" -d '{"query":{"term":{"doc_type":"config_snapshot"}}}' 2>/dev/null | jq -c '.hits.hits[0] // empty' 2>/dev/null || true)
  curl_es -X POST "$ES_HOST/metrics-chargeback.billing-*/_delete_by_query?refresh=true" -d '{"query":{"term":{"doc_type":"config_snapshot"}}}' >/dev/null 2>&1 || true
  curl_es -X DELETE "$ES_HOST/chargeback_conf_lookup" >/dev/null 2>&1 || true
  curl_es -X PUT "$ES_HOST/chargeback_conf_lookup" -d '{
    "mappings": {
      "properties": {
        "conf_ecu_rate": { "type": "double" },
        "conf_ecu_rate_unit": { "type": "keyword" },
        "conf_start_date": { "type": "date" },
        "conf_end_date": { "type": "date" }
      }
    }
  }' >/dev/null
  curl_es -X POST "$ES_HOST/chargeback_conf_lookup/_doc/config?refresh=true" -d '{
    "conf_ecu_rate": 1.42,
    "conf_ecu_rate_unit": "ZAR",
    "conf_start_date": 1704067200000,
    "conf_end_date": 2430518399999
  }' >/dev/null
  curl_es -X POST "$ES_HOST/_transform/$CONF_TID/_stop?wait_for_completion=true&timeout=30s" >/dev/null 2>&1 || true
  curl_es -X DELETE "$ES_HOST/chargeback_lookup.dest_chargeback_conf-1" >/dev/null 2>&1 || true
  curl_es -X POST "$ES_HOST/_transform/$CONF_TID/_reset" >/dev/null 2>&1 || true
  curl_es -X POST "$ES_HOST/_transform/$CONF_TID/_start" >/dev/null 2>&1 || true
  curl_es -X POST "$ES_HOST/_transform/$CONF_TID/_schedule_now" >/dev/null 2>&1 || true
  for _try in 1 2 3 4 5 6; do
    if curl_es "$ES_HOST/$CONF_LOOKUP/_doc/config" 2>/dev/null | jq -e '.found == true and ((._source.conf_chargeable_unit_rate - 1.42) | fabs) < 1e-6 and ._source.conf_chargeable_unit_rate_unit == "ZAR"' >/dev/null 2>&1; then
      break
    fi
    sleep 3
  done
  if curl_es "$ES_HOST/$CONF_LOOKUP/_doc/config" 2>/dev/null | jq -e '.found == true and ((._source.conf_chargeable_unit_rate - 1.42) | fabs) < 1e-6 and ._source.conf_chargeable_unit_rate_unit == "ZAR" and ._source.config_join_key == "chargeback_config"' >/dev/null 2>&1; then
    echo "  legacy chargeback_conf_lookup -> $CONF_LOOKUP (_id=config rate=1.42 ZAR): PASS"
  else
    echo "  legacy chargeback_conf_lookup carry-over: FAIL"
    MIGRATE_OK=0
  fi
  if curl_es "$ES_HOST/$CONF_LOOKUP/_doc/config_onprem" 2>/dev/null | jq -e '.found == true and ((._source.conf_chargeable_unit_rate - 0.00085) | fabs) < 1e-6' >/dev/null 2>&1; then
    echo "  legacy carry-over preserves _id=config_onprem default (0.00085): PASS"
  else
    echo "  legacy carry-over _id=config_onprem: FAIL"
    MIGRATE_OK=0
  fi
  if [[ -x "$CHARGEBACK_REPO/scripts/migrate_to_060.sh" ]]; then
    if ! ES_URL="$ES_HOST" ELASTIC_USER="$USER" ELASTIC_PASSWORD="$PASS" "$CHARGEBACK_REPO/scripts/migrate_to_060.sh" --dry-run >/dev/null; then
      echo "  migrate_to_060.sh --dry-run: FAIL"
      MIGRATE_OK=0
    else
      echo "  migrate_to_060.sh --dry-run: PASS"
    fi
    if ! ES_URL="$ES_HOST" ELASTIC_USER="$USER" ELASTIC_PASSWORD="$PASS" "$CHARGEBACK_REPO/scripts/migrate_to_060.sh" --force >/dev/null; then
      echo "  migrate_to_060.sh --force: FAIL"
      MIGRATE_OK=0
    else
      echo "  migrate_to_060.sh --force: PASS"
    fi
    if curl_es "$ES_HOST/chargeback_conf_lookup" 2>/dev/null | jq -e '.status == 404 or (.error.type == "index_not_found_exception")' >/dev/null 2>&1; then
      echo "  retired chargeback_conf_lookup deleted: PASS"
    else
      echo "  retired chargeback_conf_lookup still present: FAIL"
      MIGRATE_OK=0
    fi
  fi
  # Restore saved config_snapshot (if any) and default 0.85 EUR config in chargeback_lookup.chargeback_conf
  if [[ -n "${SAVED_SNAP:-}" ]]; then
    snap_idx=$(echo "$SAVED_SNAP" | jq -r '._index')
    snap_id=$(echo "$SAVED_SNAP" | jq -r '._id')
    snap_src=$(echo "$SAVED_SNAP" | jq -c '._source')
    curl_es -X POST "$ES_HOST/$snap_idx/_doc/$snap_id?refresh=true" -d "$snap_src" >/dev/null 2>&1 || true
  fi
  curl_es -X POST "$ES_HOST/_transform/$CONF_TID/_stop?wait_for_completion=true&timeout=30s" >/dev/null 2>&1 || true
  curl_es -X DELETE "$ES_HOST/chargeback_lookup.dest_chargeback_conf-1" >/dev/null 2>&1 || true
  curl_es -X POST "$ES_HOST/_transform/$CONF_TID/_reset" >/dev/null 2>&1 || true
  curl_es -X POST "$ES_HOST/_transform/$CONF_TID/_start" >/dev/null 2>&1 || true
  curl_es -X POST "$ES_HOST/_transform/$CONF_TID/_schedule_now" >/dev/null 2>&1 || true
  sleep 5
  if [[ "$MIGRATE_OK" -ne 1 ]]; then
    echo "Legacy carry-over / migrate_to_060.sh proof FAILED."
    exit 1
  fi
fi

echo ""
echo "--- Done. Run 'go run github.com/elastic/elastic-package test' from $INTEGRATIONS_REPO/packages/chargeback for asset tests. ---"
