-- =====================================================================
-- SERVE LAYER
-- Interactive tables optimized for BI tools and dashboards
-- =====================================================================

USE SCHEMA DQ_FIREWALL.SERVE;
USE WAREHOUSE BI_WH;

-- -----------------------------
-- 1) REVENUE KPI TABLE
-- -----------------------------
CREATE OR REPLACE INTERACTIVE TABLE KPI_REVENUE_DAILY_90D
  CLUSTER BY (order_date)
AS
SELECT
  rf.order_date                       AS order_date,
  SUM(rf.order_amount)                AS gross_orders,
  SUM(rf.paid_amount)                 AS gross_paid,
  COUNT(DISTINCT rf.order_id)         AS order_count
FROM DQ_FIREWALL.GOLD.REVENUE_FACT rf
WHERE rf.order_date >= DATEADD('day', -90, CURRENT_DATE())
GROUP BY rf.order_date;

-- -----------------------------
-- 2) DQ HEALTH METRICS TABLE
-- -----------------------------
CREATE OR REPLACE INTERACTIVE TABLE DQ_HEALTH_DAILY_90D
  CLUSTER BY (event_date)
AS
SELECT
  s.event_date AS event_date,
  s.orders_valid,
  s.orders_quarantined,
  s.payments_valid,
  s.payments_quarantined,
  IFF((s.orders_valid + s.orders_quarantined) = 0, NULL,
      s.orders_quarantined / (s.orders_valid + s.orders_quarantined))   AS orders_quarantine_rate,
  IFF((s.payments_valid + s.payments_quarantined) = 0, NULL,
      s.payments_quarantined / (s.payments_valid + s.payments_quarantined)) AS payments_quarantine_rate
FROM DQ_FIREWALL.GOLD.DQ_SUMMARY_DAILY s
WHERE s.event_date >= DATEADD('day', -90, CURRENT_DATE());

-- -----------------------------
-- 3) TOP DQ FAILURE REASONS TABLE
-- -----------------------------
CREATE OR REPLACE INTERACTIVE TABLE DQ_TOP_REASONS_30D
  CLUSTER BY (event_date, dq_reason)
AS
SELECT
  r.event_date,
  r.dq_reason,
  SUM(r.row_count) AS row_count
FROM DQ_FIREWALL.GOLD.DQ_SUMMARY_BY_REASON_DAILY r
WHERE r.event_date >= DATEADD('day', -30, CURRENT_DATE())
GROUP BY r.event_date, r.dq_reason;
