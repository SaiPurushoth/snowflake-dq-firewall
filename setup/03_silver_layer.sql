-- =====================================================================
-- SILVER LAYER
-- Parsed and deduplicated data using Dynamic Tables
-- =====================================================================

USE SCHEMA DQ_FIREWALL.SILVER;
USE WAREHOUSE ELT_WH;

-- -----------------------------
-- 1) PARSED DYNAMIC TABLES
-- -----------------------------
CREATE OR REPLACE DYNAMIC TABLE ORDERS_PARSED_DT
  TARGET_LAG = '3 minutes'
  WAREHOUSE  = ELT_WH
AS
SELECT
  r.ingested_at,
  r.load_id,
  r.source,
  r.record_id,
  r.payload_hash,
  r.metadata,
  r.payload:order_id::STRING                      AS order_id,
  r.payload:customer_id::STRING                   AS customer_id,
  TRY_TO_TIMESTAMP_TZ(r.payload:order_ts::STRING) AS order_ts,
  r.payload:amount::NUMBER(12,2)                  AS amount,
  r.payload:currency::STRING                      AS currency,
  r.payload                                       AS raw_payload
FROM DQ_FIREWALL.BRONZE.ORDERS_RAW AS r;

CREATE OR REPLACE DYNAMIC TABLE PAYMENTS_PARSED_DT
  TARGET_LAG = '3 minutes'
  WAREHOUSE  = ELT_WH
AS
SELECT
  r.ingested_at,
  r.load_id,
  r.source,
  r.record_id,
  r.payload_hash,
  r.metadata,
  r.payload:payment_id::STRING                    AS payment_id,
  r.payload:order_id::STRING                      AS order_id,
  TRY_TO_TIMESTAMP_TZ(r.payload:paid_ts::STRING)  AS paid_ts,
  r.payload:paid_amount::NUMBER(12,2)             AS paid_amount,
  r.payload                                       AS raw_payload
FROM DQ_FIREWALL.BRONZE.PAYMENTS_RAW AS r;

-- -----------------------------
-- 2) DEDUPLICATED SILVER TABLES
-- -----------------------------
CREATE OR REPLACE DYNAMIC TABLE ORDERS_SILVER
  TARGET_LAG = '3 minutes'
  WAREHOUSE  = ELT_WH
AS
WITH ranked AS (
  SELECT
    p.*,
    COALESCE(p.record_id, p.payload_hash) AS dedup_key,
    ROW_NUMBER() OVER (
      PARTITION BY COALESCE(p.record_id, p.payload_hash)
      ORDER BY p.ingested_at DESC
    ) AS rn
  FROM DQ_FIREWALL.SILVER.ORDERS_PARSED_DT AS p
)
SELECT
  ingested_at, load_id, source, record_id, payload_hash, metadata,
  order_id, customer_id, order_ts, amount, currency, raw_payload
FROM ranked
WHERE rn = 1;

CREATE OR REPLACE DYNAMIC TABLE PAYMENTS_SILVER
  TARGET_LAG = '3 minutes'
  WAREHOUSE  = ELT_WH
AS
WITH ranked AS (
  SELECT
    p.*,
    COALESCE(p.record_id, p.payload_hash) AS dedup_key,
    ROW_NUMBER() OVER (
      PARTITION BY COALESCE(p.record_id, p.payload_hash)
      ORDER BY p.ingested_at DESC
    ) AS rn
  FROM DQ_FIREWALL.SILVER.PAYMENTS_PARSED_DT AS p
)
SELECT
  ingested_at, load_id, source, record_id, payload_hash, metadata,
  payment_id, order_id, paid_ts, paid_amount, raw_payload
FROM ranked
WHERE rn = 1;
