-- =====================================================================
-- INFRASTRUCTURE SETUP
-- Database, Schemas, Warehouses, File Formats, Stages, and Rule Versioning
-- =====================================================================

-- -----------------------------
-- 1) DATABASE / SCHEMAS
-- -----------------------------
CREATE OR REPLACE DATABASE DQ_FIREWALL;

CREATE OR REPLACE SCHEMA DQ_FIREWALL.ADMIN;
CREATE OR REPLACE SCHEMA DQ_FIREWALL.BRONZE;
CREATE OR REPLACE SCHEMA DQ_FIREWALL.SILVER;
CREATE OR REPLACE SCHEMA DQ_FIREWALL.GOLD;
CREATE OR REPLACE SCHEMA DQ_FIREWALL.SERVE;

-- -----------------------------
-- 2) WAREHOUSES
-- -----------------------------
-- Warehouse for ELT processing (Dynamic Tables)
CREATE OR REPLACE WAREHOUSE ELT_WH
  WAREHOUSE_SIZE = 'SMALL'
  AUTO_SUSPEND = 60
  AUTO_RESUME = TRUE
  COMMENT = 'Warehouse for Dynamic Table processing (Bronze→Silver→Gold)';

-- Dedicated warehouse for querying Interactive Tables
-- Interactive Tables are optimized for sub-second query performance
-- This warehouse is sized for BI query workloads
CREATE OR REPLACE WAREHOUSE BI_INTERACTIVE_WH
  WAREHOUSE_SIZE = 'XSMALL'
  AUTO_SUSPEND = 30
  AUTO_RESUME = TRUE
  COMMENT = 'Dedicated warehouse for querying Interactive Tables in SERVE layer';

-- -----------------------------
-- 3) FILE FORMAT
-- -----------------------------
CREATE OR REPLACE FILE FORMAT DQ_FIREWALL.ADMIN.FF_NDJSON
  TYPE = JSON
  STRIP_OUTER_ARRAY = TRUE;

-- -----------------------------
-- 4) S3 STAGES
-- NOTE: Update 'SAI_POC_S3_INTEGRATION' with your storage integration name
-- -----------------------------
CREATE OR REPLACE STAGE DQ_FIREWALL.ADMIN.S3_ORDERS_STAGE
  URL = 's3://dq-firewall-data/orders/'
  STORAGE_INTEGRATION = SAI_POC_S3_INTEGRATION
  FILE_FORMAT = DQ_FIREWALL.ADMIN.FF_NDJSON;

CREATE OR REPLACE STAGE DQ_FIREWALL.ADMIN.S3_PAYMENTS_STAGE
  URL = 's3://dq-firewall-data/payments/'
  STORAGE_INTEGRATION = SAI_POC_S3_INTEGRATION
  FILE_FORMAT = DQ_FIREWALL.ADMIN.FF_NDJSON;

-- -----------------------------
-- 5) RULE VERSIONING SYSTEM
-- -----------------------------
CREATE OR REPLACE TABLE DQ_FIREWALL.ADMIN.DQ_RULESET (
  ruleset_name   STRING,
  rule_version   STRING,
  deployed_at    TIMESTAMP_LTZ DEFAULT CURRENT_TIMESTAMP(),
  notes          STRING
);

INSERT INTO DQ_FIREWALL.ADMIN.DQ_RULESET(ruleset_name, rule_version, notes)
SELECT 'DQ_FIREWALL_CORE', 'v1.0.1', 'Avoid reserved alias ROWS; prod template'
WHERE NOT EXISTS (
  SELECT 1 FROM DQ_FIREWALL.ADMIN.DQ_RULESET WHERE ruleset_name='DQ_FIREWALL_CORE' AND rule_version='v1.0.1'
);

CREATE OR REPLACE VIEW DQ_FIREWALL.ADMIN.CURRENT_RULESET AS
SELECT ruleset_name, rule_version
FROM DQ_FIREWALL.ADMIN.DQ_RULESET
QUALIFY ROW_NUMBER() OVER (PARTITION BY ruleset_name ORDER BY deployed_at DESC) = 1;