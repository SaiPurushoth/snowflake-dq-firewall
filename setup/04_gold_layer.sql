-- =====================================================================
-- GOLD LAYER
-- Data quality firewall with quarantine mechanism and validated data
-- =====================================================================

USE SCHEMA DQ_FIREWALL.GOLD;
USE WAREHOUSE ELT_WH;

-- -----------------------------
-- 1) ORDERS QUARANTINE & VALID
-- -----------------------------
CREATE OR REPLACE DYNAMIC TABLE ORDERS_QUARANTINE
  TARGET_LAG = '3 minutes'
  WAREHOUSE  = ELT_WH
AS
SELECT
  o.ingested_at, o.load_id, o.source, o.record_id, o.payload_hash, o.metadata,
  o.order_id, o.customer_id, o.order_ts, o.amount, o.currency,
  (SELECT rule_version FROM DQ_FIREWALL.ADMIN.CURRENT_RULESET WHERE ruleset_name='DQ_FIREWALL_CORE') AS rule_version,
  'ERROR'::STRING AS dq_severity,
  CURRENT_TIMESTAMP() AS detected_at,
  ARRAY_CONSTRUCT_COMPACT(
    IFF(o.order_id IS NULL,      'MISSING_ORDER_ID', NULL),
    IFF(o.customer_id IS NULL,   'MISSING_CUSTOMER_ID', NULL),
    IFF(o.order_ts IS NULL,      'INVALID_ORDER_TS', NULL),
    IFF(o.amount IS NULL,        'MISSING_AMOUNT', NULL),
    IFF(o.amount <= 0,           'NON_POSITIVE_AMOUNT', NULL),
    IFF(o.currency IS NULL,      'MISSING_CURRENCY', NULL)
  ) AS dq_reasons,
  o.raw_payload
FROM DQ_FIREWALL.SILVER.ORDERS_SILVER AS o
WHERE o.order_id IS NULL
   OR o.customer_id IS NULL
   OR o.order_ts IS NULL
   OR o.amount IS NULL
   OR o.amount <= 0
   OR o.currency IS NULL;

CREATE OR REPLACE DYNAMIC TABLE ORDERS_VALID
  TARGET_LAG = '3 minutes'
  WAREHOUSE  = ELT_WH
AS
SELECT
  o.ingested_at, o.load_id, o.source, o.record_id, o.payload_hash, o.metadata,
  o.order_id, o.customer_id, o.order_ts, o.amount, o.currency, o.raw_payload
FROM DQ_FIREWALL.SILVER.ORDERS_SILVER AS o
WHERE o.order_id IS NOT NULL
  AND o.customer_id IS NOT NULL
  AND o.order_ts IS NOT NULL
  AND o.amount > 0
  AND o.currency IS NOT NULL;

-- -----------------------------
-- 2) PAYMENTS QUARANTINE & VALID
-- -----------------------------
CREATE OR REPLACE DYNAMIC TABLE PAYMENTS_QUARANTINE
  TARGET_LAG = '3 minutes'
  WAREHOUSE  = ELT_WH
AS
SELECT
  p.ingested_at, p.load_id, p.source, p.record_id, p.payload_hash, p.metadata,
  p.payment_id, p.order_id, p.paid_ts, p.paid_amount,
  (SELECT rule_version FROM DQ_FIREWALL.ADMIN.CURRENT_RULESET WHERE ruleset_name='DQ_FIREWALL_CORE') AS rule_version,
  'ERROR'::STRING AS dq_severity,
  CURRENT_TIMESTAMP() AS detected_at,
  ARRAY_CONSTRUCT_COMPACT(
    IFF(p.payment_id IS NULL,    'MISSING_PAYMENT_ID', NULL),
    IFF(p.order_id IS NULL,      'MISSING_ORDER_ID', NULL),
    IFF(p.paid_ts IS NULL,       'INVALID_PAID_TS', NULL),
    IFF(p.paid_amount IS NULL,   'MISSING_PAID_AMOUNT', NULL),
    IFF(p.paid_amount <= 0,      'NON_POSITIVE_PAID_AMOUNT', NULL),
    IFF(o.order_id IS NULL,      'UNKNOWN_ORDER_ID', NULL)
  ) AS dq_reasons,
  p.raw_payload
FROM DQ_FIREWALL.SILVER.PAYMENTS_SILVER AS p
LEFT JOIN DQ_FIREWALL.GOLD.ORDERS_VALID AS o
  ON o.order_id = p.order_id
WHERE p.payment_id IS NULL
   OR p.order_id IS NULL
   OR p.paid_ts IS NULL
   OR p.paid_amount IS NULL
   OR p.paid_amount <= 0
   OR o.order_id IS NULL;

CREATE OR REPLACE DYNAMIC TABLE PAYMENTS_VALID
  TARGET_LAG = '3 minutes'
  WAREHOUSE  = ELT_WH
AS
SELECT
  p.ingested_at, p.load_id, p.source, p.record_id, p.payload_hash, p.metadata,
  p.payment_id, p.order_id, p.paid_ts, p.paid_amount, p.raw_payload
FROM DQ_FIREWALL.SILVER.PAYMENTS_SILVER AS p
JOIN DQ_FIREWALL.GOLD.ORDERS_VALID AS o
  ON o.order_id = p.order_id
WHERE p.payment_id IS NOT NULL
  AND p.paid_ts IS NOT NULL
  AND p.paid_amount > 0;

-- -----------------------------
-- 3) REVENUE FACT TABLE
-- -----------------------------
CREATE OR REPLACE DYNAMIC TABLE REVENUE_FACT
  TARGET_LAG = '3 minutes'
  WAREHOUSE  = ELT_WH
AS
SELECT
  o.order_id                                         AS order_id,
  TO_DATE(o.order_ts)                                AS order_date,
  o.customer_id                                      AS customer_id,
  o.amount                                           AS order_amount,
  COALESCE(SUM(p.paid_amount), 0)                    AS paid_amount
FROM DQ_FIREWALL.GOLD.ORDERS_VALID AS o
LEFT JOIN DQ_FIREWALL.GOLD.PAYMENTS_VALID AS p
  ON p.order_id = o.order_id
GROUP BY
  o.order_id, TO_DATE(o.order_ts), o.customer_id, o.amount;

-- -----------------------------
-- 4) DQ SUMMARY TABLES
-- -----------------------------
CREATE OR REPLACE DYNAMIC TABLE DQ_SUMMARY_DAILY
  TARGET_LAG = '10 minutes'
  WAREHOUSE  = ELT_WH
AS
WITH orders AS (
  SELECT TO_DATE(v.ingested_at) AS event_date, COUNT(*) AS orders_valid
  FROM DQ_FIREWALL.GOLD.ORDERS_VALID v
  GROUP BY TO_DATE(v.ingested_at)
),
orders_q AS (
  SELECT TO_DATE(q.ingested_at) AS event_date, COUNT(*) AS orders_quarantined
  FROM DQ_FIREWALL.GOLD.ORDERS_QUARANTINE q
  GROUP BY TO_DATE(q.ingested_at)
),
payments AS (
  SELECT TO_DATE(v.ingested_at) AS event_date, COUNT(*) AS payments_valid
  FROM DQ_FIREWALL.GOLD.PAYMENTS_VALID v
  GROUP BY TO_DATE(v.ingested_at)
),
payments_q AS (
  SELECT TO_DATE(q.ingested_at) AS event_date, COUNT(*) AS payments_quarantined
  FROM DQ_FIREWALL.GOLD.PAYMENTS_QUARANTINE q
  GROUP BY TO_DATE(q.ingested_at)
)
SELECT
  COALESCE(o.event_date, oq.event_date, p.event_date, pq.event_date) AS event_date,
  COALESCE(o.orders_valid, 0)              AS orders_valid,
  COALESCE(oq.orders_quarantined, 0)       AS orders_quarantined,
  COALESCE(p.payments_valid, 0)            AS payments_valid,
  COALESCE(pq.payments_quarantined, 0)     AS payments_quarantined
FROM orders o
FULL OUTER JOIN orders_q oq
  ON oq.event_date = o.event_date
FULL OUTER JOIN payments p
  ON p.event_date = COALESCE(o.event_date, oq.event_date)
FULL OUTER JOIN payments_q pq
  ON pq.event_date = COALESCE(o.event_date, oq.event_date, p.event_date);

CREATE OR REPLACE DYNAMIC TABLE DQ_SUMMARY_BY_REASON_DAILY
  TARGET_LAG = '10 minutes'
  WAREHOUSE  = ELT_WH
AS
WITH order_reasons AS (
  SELECT
    TO_DATE(q.ingested_at) AS event_date,
    r.value::STRING        AS dq_reason,
    COUNT(*)               AS row_count
  FROM DQ_FIREWALL.GOLD.ORDERS_QUARANTINE q,
       LATERAL FLATTEN(input => q.dq_reasons) r
  GROUP BY TO_DATE(q.ingested_at), r.value::STRING
),
payment_reasons AS (
  SELECT
    TO_DATE(q.ingested_at) AS event_date,
    r.value::STRING        AS dq_reason,
    COUNT(*)               AS row_count
  FROM DQ_FIREWALL.GOLD.PAYMENTS_QUARANTINE q,
       LATERAL FLATTEN(input => q.dq_reasons) r
  GROUP BY TO_DATE(q.ingested_at), r.value::STRING
)
SELECT * FROM order_reasons
UNION ALL
SELECT * FROM payment_reasons;
