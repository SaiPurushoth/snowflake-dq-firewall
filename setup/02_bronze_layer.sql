-- =====================================================================
-- BRONZE LAYER
-- Raw data tables with change tracking and Snowpipe ingestion
-- =====================================================================

USE SCHEMA DQ_FIREWALL.BRONZE;
USE WAREHOUSE ELT_WH;

-- -----------------------------
-- 1) RAW TABLES
-- -----------------------------
CREATE OR REPLACE TABLE ORDERS_RAW (
  ingested_at   TIMESTAMP_LTZ DEFAULT CURRENT_TIMESTAMP(),
  load_id       STRING,
  source        STRING,
  record_id     STRING,
  payload       VARIANT,
  payload_hash  STRING,
  metadata      VARIANT
);

CREATE OR REPLACE TABLE PAYMENTS_RAW (
  ingested_at   TIMESTAMP_LTZ DEFAULT CURRENT_TIMESTAMP(),
  load_id       STRING,
  source        STRING,
  record_id     STRING,
  payload       VARIANT,
  payload_hash  STRING,
  metadata      VARIANT
);

-- Enable change tracking for downstream Dynamic Tables
ALTER TABLE ORDERS_RAW   SET CHANGE_TRACKING = TRUE;
ALTER TABLE PAYMENTS_RAW SET CHANGE_TRACKING = TRUE;

-- -----------------------------
-- 2) SNOWPIPE AUTO-INGESTION
-- -----------------------------
CREATE OR REPLACE PIPE DQ_FIREWALL.ADMIN.ORDERS_PIPE
  AUTO_INGEST = TRUE
AS
COPY INTO DQ_FIREWALL.BRONZE.ORDERS_RAW (load_id, source, record_id, payload, payload_hash, metadata)
FROM (
  SELECT
    METADATA$FILENAME::STRING AS load_id,
    'orders_s3'               AS source,
    $1:record_id::STRING      AS record_id,
    $1                        AS payload,
    SHA2(TO_VARCHAR($1), 256) AS payload_hash,
    OBJECT_CONSTRUCT(
      'filename', METADATA$FILENAME,
      'row_number', METADATA$FILE_ROW_NUMBER
    ) AS metadata
  FROM @DQ_FIREWALL.ADMIN.S3_ORDERS_STAGE
)
FILE_FORMAT = (FORMAT_NAME = DQ_FIREWALL.ADMIN.FF_NDJSON);

CREATE OR REPLACE PIPE DQ_FIREWALL.ADMIN.PAYMENTS_PIPE
  AUTO_INGEST = TRUE
AS
COPY INTO DQ_FIREWALL.BRONZE.PAYMENTS_RAW (load_id, source, record_id, payload, payload_hash, metadata)
FROM (
  SELECT
    METADATA$FILENAME::STRING AS load_id,
    'payments_s3'             AS source,
    $1:record_id::STRING      AS record_id,
    $1                        AS payload,
    SHA2(TO_VARCHAR($1), 256) AS payload_hash,
    OBJECT_CONSTRUCT(
      'filename', METADATA$FILENAME,
      'row_number', METADATA$FILE_ROW_NUMBER
    ) AS metadata
  FROM @DQ_FIREWALL.ADMIN.S3_PAYMENTS_STAGE
)
FILE_FORMAT = (FORMAT_NAME = DQ_FIREWALL.ADMIN.FF_NDJSON);

-- -----------------------------
-- 3) INITIAL PIPE REFRESH
-- -----------------------------
ALTER PIPE DQ_FIREWALL.ADMIN.ORDERS_PIPE REFRESH;
ALTER PIPE DQ_FIREWALL.ADMIN.PAYMENTS_PIPE REFRESH;
