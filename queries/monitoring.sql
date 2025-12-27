-- =====================================================================
-- MONITORING AND OPERATIONAL QUERIES
-- Use these queries to monitor data quality health and troubleshoot issues
-- 
-- WAREHOUSE USAGE:
-- - Use BI_INTERACTIVE_WH for querying SERVE layer (Interactive Tables)
-- - Use ELT_WH for querying BRONZE/SILVER/GOLD layers (Dynamic Tables)
-- =====================================================================

-- Set warehouse for querying Interactive Tables (optimal for BI workloads)
USE WAREHOUSE BI_INTERACTIVE_WH;

-- -----------------------------
-- 1) REVENUE KPIs (Interactive Tables)
-- -----------------------------

-- Daily revenue overview (last 30 days)
SELECT *
FROM DQ_FIREWALL.SERVE.KPI_REVENUE_DAILY_90D 
ORDER BY order_date DESC
LIMIT 30;

-- Revenue summary
SELECT 
  COUNT(DISTINCT order_date) AS days_with_data,
  SUM(gross_orders) AS total_gross_orders,
  SUM(gross_paid) AS total_gross_paid,
  SUM(order_count) AS total_orders
FROM DQ_FIREWALL.SERVE.KPI_REVENUE_DAILY_90D;

-- -----------------------------
-- 2) DATA QUALITY HEALTH (Interactive Tables)
-- -----------------------------

-- DQ health trend (last 30 days)
SELECT
  event_date,
  orders_valid,
  orders_quarantined,
  payments_valid,
  payments_quarantined,
  ROUND(orders_quarantine_rate * 100, 2) AS orders_quarantine_pct,
  ROUND(payments_quarantine_rate * 100, 2) AS payments_quarantine_pct
FROM DQ_FIREWALL.SERVE.DQ_HEALTH_DAILY_90D
ORDER BY event_date DESC
LIMIT 30;

-- Overall DQ health summary
SELECT 
  SUM(orders_valid) AS total_orders_valid,
  SUM(orders_quarantined) AS total_orders_quarantined,
  SUM(payments_valid) AS total_payments_valid,
  SUM(payments_quarantined) AS total_payments_quarantined,
  ROUND(SUM(orders_quarantined) / NULLIF(SUM(orders_valid + orders_quarantined), 0) * 100, 2) AS avg_order_quarantine_pct,
  ROUND(SUM(payments_quarantined) / NULLIF(SUM(payments_valid + payments_quarantined), 0) * 100, 2) AS avg_payment_quarantine_pct
FROM DQ_FIREWALL.SERVE.DQ_HEALTH_DAILY_90D;

-- -----------------------------
-- 3) TOP DQ FAILURE REASONS (Interactive Tables)
-- -----------------------------

-- Top DQ issues in last 30 days
SELECT
  dq_reason,
  SUM(row_count) AS total_failures
FROM DQ_FIREWALL.SERVE.DQ_TOP_REASONS_30D
GROUP BY dq_reason
ORDER BY total_failures DESC;

-- DQ failure trend by reason
SELECT 
  event_date,
  dq_reason,
  row_count
FROM DQ_FIREWALL.SERVE.DQ_TOP_REASONS_30D
ORDER BY event_date DESC, row_count DESC;

-- -----------------------------
-- 4) QUARANTINE INSPECTION (Gold Layer - Dynamic Tables)
-- -----------------------------

-- Switch to ELT warehouse for querying Gold layer Dynamic Tables
USE WAREHOUSE ELT_WH;

-- Recent orders in quarantine
SELECT
  order_id,
  customer_id,
  amount,
  currency,
  order_ts,
  dq_reasons,
  detected_at,
  rule_version
FROM DQ_FIREWALL.GOLD.ORDERS_QUARANTINE
ORDER BY detected_at DESC
LIMIT 100;

-- Recent payments in quarantine
SELECT 
  payment_id,
  order_id,
  paid_amount,
  paid_ts,
  dq_reasons,
  detected_at,
  rule_version
FROM DQ_FIREWALL.GOLD.PAYMENTS_QUARANTINE
ORDER BY detected_at DESC
LIMIT 100;

-- Count by quarantine reason (orders)
SELECT 
  reason.value::STRING AS dq_reason,
  COUNT(*) AS occurrence_count
FROM DQ_FIREWALL.GOLD.ORDERS_QUARANTINE,
     LATERAL FLATTEN(input => dq_reasons) reason
GROUP BY reason.value::STRING
ORDER BY occurrence_count DESC;

-- Count by quarantine reason (payments)
SELECT 
  reason.value::STRING AS dq_reason,
  COUNT(*) AS occurrence_count
FROM DQ_FIREWALL.GOLD.PAYMENTS_QUARANTINE,
     LATERAL FLATTEN(input => dq_reasons) reason
GROUP BY reason.value::STRING
ORDER BY occurrence_count DESC;

-- -----------------------------
-- 5) PIPELINE MONITORING
-- -----------------------------

-- Check Snowpipe status
SELECT 
  PIPE_NAME,
  PIPE_STATUS,
  NOTIFICATION_CHANNEL_NAME,
  LAST_RECEIVED_MESSAGE_TIMESTAMP,
  LAST_FORWARDED_MESSAGE_TIMESTAMP
FROM TABLE(INFORMATION_SCHEMA.PIPE_USAGE_HISTORY(
  DATE_RANGE_START => DATEADD('day', -1, CURRENT_TIMESTAMP())
));

-- Check Dynamic Table refresh status
SELECT 
  TABLE_NAME,
  SCHEMA_NAME,
  TARGET_LAG,
  DATA_TIMESTAMP,
  SCHEDULING_STATE,
  REFRESH_MODE,
  LAST_REFRESH_START_TIME,
  LAST_REFRESH_END_TIME
FROM TABLE(INFORMATION_SCHEMA.DYNAMIC_TABLE_REFRESH_HISTORY(
  DATE_RANGE_START => DATEADD('day', -1, CURRENT_TIMESTAMP())
))
ORDER BY LAST_REFRESH_START_TIME DESC;

-- Raw data ingestion counts
SELECT 
  source,
  TO_DATE(ingested_at) AS ingestion_date,
  COUNT(*) AS record_count
FROM DQ_FIREWALL.BRONZE.ORDERS_RAW
WHERE ingested_at >= DATEADD('day', -7, CURRENT_TIMESTAMP())
GROUP BY source, TO_DATE(ingested_at)
ORDER BY ingestion_date DESC;

SELECT 
  source,
  TO_DATE(ingested_at) AS ingestion_date,
  COUNT(*) AS record_count
FROM DQ_FIREWALL.BRONZE.PAYMENTS_RAW
WHERE ingested_at >= DATEADD('day', -7, CURRENT_TIMESTAMP())
GROUP BY source, TO_DATE(ingested_at)
ORDER BY ingestion_date DESC;

-- -----------------------------
-- 6) WAREHOUSE UTILIZATION
-- -----------------------------

-- Warehouse usage (last 24 hours)
SELECT 
  WAREHOUSE_NAME,
  SUM(CREDITS_USED) AS total_credits,
  SUM(CREDITS_USED_COMPUTE) AS compute_credits,
  SUM(CREDITS_USED_CLOUD_SERVICES) AS cloud_services_credits
FROM SNOWFLAKE.ACCOUNT_USAGE.WAREHOUSE_METERING_HISTORY
WHERE START_TIME >= DATEADD('day', -1, CURRENT_TIMESTAMP())
  AND WAREHOUSE_NAME IN ('ELT_WH', 'BI_INTERACTIVE_WH')
GROUP BY WAREHOUSE_NAME
ORDER BY total_credits DESC;

-- -----------------------------
-- 7) DATA VALIDATION QUERIES
-- -----------------------------

-- Check for duplicate order_ids in valid orders
SELECT 
  order_id,
  COUNT(*) AS duplicate_count
FROM DQ_FIREWALL.GOLD.ORDERS_VALID
GROUP BY order_id
HAVING COUNT(*) > 1;

-- Check for orphaned payments (should be zero)
SELECT COUNT(*) AS orphaned_payments
FROM DQ_FIREWALL.GOLD.PAYMENTS_VALID p
LEFT JOIN DQ_FIREWALL.GOLD.ORDERS_VALID o
  ON o.order_id = p.order_id
WHERE o.order_id IS NULL;

-- Orders without payments
SELECT 
  COUNT(*) AS orders_without_payment,
  SUM(order_amount) AS unpaid_order_value
FROM DQ_FIREWALL.GOLD.REVENUE_FACT
WHERE paid_amount = 0;

-- -----------------------------
-- 8) RULE VERSION TRACKING
-- -----------------------------

-- Current active rule versions
SELECT * 
FROM DQ_FIREWALL.ADMIN.CURRENT_RULESET;

-- Rule version history
SELECT 
  ruleset_name,
  rule_version,
  deployed_at,
  notes
FROM DQ_FIREWALL.ADMIN.DQ_RULESET
ORDER BY deployed_at DESC;
