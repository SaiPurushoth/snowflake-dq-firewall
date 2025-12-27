# Architecture Documentation

## Overview

The Snowflake Data Quality (DQ) Analytics project implements a production-ready data quality firewall using Snowflake's modern table types and features. This document provides detailed technical information about the architecture, design decisions, and implementation patterns.

## System Architecture

### Data Flow

```
┌─────────────┐
│  S3 Bucket  │
│  (NDJSON)   │
└──────┬──────┘
       │
       ▼
┌─────────────┐
│  Snowpipe   │ (Auto-ingest)
└──────┬──────┘
       │
       ▼
┌─────────────────────────────────────────────────────────────┐
│                     BRONZE LAYER                            │
│  - ORDERS_RAW: Raw JSON payloads with metadata              │
│  - PAYMENTS_RAW: Raw JSON payloads with metadata            │
│  - Change tracking enabled                                   │
└──────┬──────────────────────────────────────────────────────┘
       │
       ▼
┌─────────────────────────────────────────────────────────────┐
│                     SILVER LAYER                            │
│  - ORDERS_PARSED_DT: Parsed fields from JSON                │
│  - PAYMENTS_PARSED_DT: Parsed fields from JSON              │
│  - ORDERS_SILVER: Deduplicated orders                       │
│  - PAYMENTS_SILVER: Deduplicated payments                   │
│  - Dynamic Tables (3-minute lag)                            │
└──────┬──────────────────────────────────────────────────────┘
       │
       ▼
┌─────────────────────────────────────────────────────────────┐
│                     GOLD LAYER                              │
│  VALIDATION FIREWALL:                                       │
│  - ORDERS_VALID: Passed all DQ rules                        │
│  - ORDERS_QUARANTINE: Failed DQ rules                       │
│  - PAYMENTS_VALID: Passed all DQ rules                      │
│  - PAYMENTS_QUARANTINE: Failed DQ rules                     │
│                                                             │
│  ANALYTICAL TABLES:                                         │
│  - REVENUE_FACT: Order-payment reconciliation               │
│  - DQ_SUMMARY_DAILY: Aggregated DQ metrics                  │
│  - DQ_SUMMARY_BY_REASON_DAILY: Failure breakdown            │
│  - Dynamic Tables (3-10 minute lag)                         │
└──────┬──────────────────────────────────────────────────────┘
       │
       ▼
┌─────────────────────────────────────────────────────────────┐
│                     SERVE LAYER                             │
│  - KPI_REVENUE_DAILY_90D: Rolling 90-day revenue            │
│  - DQ_HEALTH_DAILY_90D: Rolling 90-day DQ health            │
│  - DQ_TOP_REASONS_30D: Rolling 30-day failure reasons       │
│  - Interactive Tables (optimized for BI queries)            │
└─────────────────────────────────────────────────────────────┘
```

## Layer Details

### 1. ADMIN Schema

**Purpose**: Central configuration and metadata management

**Components**:
- **File Formats**: NDJSON format definition
- **Stages**: S3 stage configurations for orders and payments
- **Pipes**: Snowpipe definitions for auto-ingestion
- **DQ_RULESET**: Version control for data quality rules
- **CURRENT_RULESET**: View showing active rule versions

**Key Features**:
- Centralized configuration management
- Rule versioning for audit trail
- Storage integration configuration

### 2. BRONZE Layer

**Purpose**: Raw data landing zone with minimal transformation

**Tables**:
- `ORDERS_RAW`
- `PAYMENTS_RAW`

**Schema**:
```sql
ingested_at   TIMESTAMP_LTZ  -- Ingestion timestamp
load_id       STRING         -- Source file identifier
source        STRING         -- Data source identifier
record_id     STRING         -- Business record identifier
payload       VARIANT        -- Raw JSON payload
payload_hash  STRING         -- SHA256 hash for deduplication
metadata      VARIANT        -- File metadata (filename, row number)
```

**Features**:
- Change tracking enabled for Dynamic Table downstream
- Immutable raw data preservation
- File-level lineage tracking
- Hash-based deduplication key

### 3. SILVER Layer

**Purpose**: Parsed, typed, and deduplicated data

**Dynamic Tables**:
1. **ORDERS_PARSED_DT** / **PAYMENTS_PARSED_DT**
   - Parse JSON fields to typed columns
   - Use TRY_TO_TIMESTAMP_TZ for safe timestamp conversion
   - Preserve raw payload for debugging

2. **ORDERS_SILVER** / **PAYMENTS_SILVER**
   - Deduplicate using `record_id` or `payload_hash`
   - Keep latest version based on `ingested_at`
   - Window function for ranking

**Target Lag**: 3 minutes

**Design Decisions**:
- Two-step parsing → deduplication for clarity
- Preserve raw payload for root cause analysis
- Fallback deduplication key (record_id → payload_hash)

### 4. GOLD Layer

**Purpose**: Quality-validated data with firewall mechanism

#### Quarantine Pattern

Each entity (orders, payments) is split into:
- **VALID**: Records passing all DQ rules
- **QUARANTINE**: Records failing any DQ rule

**Quarantine Schema Enhancement**:
```sql
rule_version   STRING         -- DQ rule version applied
dq_severity    STRING         -- Error severity level
detected_at    TIMESTAMP      -- Detection timestamp
dq_reasons     ARRAY          -- List of failed rules
```

#### Data Quality Rules

**Orders**:
- ✅ `order_id` NOT NULL
- ✅ `customer_id` NOT NULL
- ✅ `order_ts` NOT NULL (valid timestamp)
- ✅ `amount` NOT NULL AND > 0
- ✅ `currency` NOT NULL

**Payments**:
- ✅ `payment_id` NOT NULL
- ✅ `order_id` NOT NULL
- ✅ `paid_ts` NOT NULL (valid timestamp)
- ✅ `paid_amount` NOT NULL AND > 0
- ✅ `order_id` exists in `ORDERS_VALID` (referential integrity)

#### Analytical Tables

**REVENUE_FACT**:
- Joins orders with payments
- Aggregates paid amounts per order
- Handles partial payments

**DQ_SUMMARY_DAILY**:
- Daily aggregation of valid vs quarantined records
- Separate counts for orders and payments

**DQ_SUMMARY_BY_REASON_DAILY**:
- Breakdown of failures by specific DQ reason
- Uses LATERAL FLATTEN to explode array
- Enables root cause analysis

### 5. SERVE Layer

**Purpose**: BI-optimized tables for fast queries

**Interactive Tables**:
- Auto-maintained materialized views
- Clustered for query performance
- Rolling time windows (30/90 days)

**Tables**:
1. **KPI_REVENUE_DAILY_90D**: Revenue metrics
2. **DQ_HEALTH_DAILY_90D**: DQ health metrics with quarantine rates
3. **DQ_TOP_REASONS_30D**: Top failure reasons

**Benefits**:
- Sub-second query performance
- No manual maintenance required
- Automatic incremental updates

## Technology Choices

### Dynamic Tables

**Why Dynamic Tables?**
- Automatic incremental refresh
- Declarative dependency management
- Built-in change tracking
- No manual orchestration required
- Cost-effective (only processes changes)

**Target Lag Strategy**:
- Silver: 3 minutes (near real-time parsing)
- Gold: 3 minutes (immediate quarantine detection)
- Gold DQ summaries: 10 minutes (acceptable for reporting)

### Interactive Tables

**Why Interactive Tables?**
- Optimized for BI query patterns
- Automatic clustering and optimization
- Fast query performance (cached)
- Ideal for rolling time windows
- No query complexity for end users

### Snowpipe

**Why Snowpipe?**
- Event-driven ingestion
- Low latency (minutes)
- Automatic scaling
- Cost-effective for streaming data
- S3 event notification integration

## Design Patterns

### 1. Quarantine Pattern

```sql
-- Split data into VALID and QUARANTINE
WHERE <all_rules_pass>  → VALID table
WHERE <any_rule_fails>  → QUARANTINE table
```

**Benefits**:
- Clean data isolation
- Detailed failure tracking
- Historical failure analysis
- No impact on downstream consumers

### 2. Hash-based Deduplication

```sql
SHA2(TO_VARCHAR(payload), 256) AS payload_hash
COALESCE(record_id, payload_hash) AS dedup_key
```

**Benefits**:
- Fallback when record_id missing
- Content-based deduplication
- Deterministic hash function

### 3. Rule Versioning

```sql
INSERT INTO DQ_RULESET(ruleset_name, rule_version, notes)
VALUES ('DQ_FIREWALL_CORE', 'v1.0.1', 'Description');
```

**Benefits**:
- Track rule changes over time
- Audit trail for DQ decisions
- A/B testing of rules
- Rollback capability

### 4. Array-based Error Tracking

```sql
ARRAY_CONSTRUCT_COMPACT(
  IFF(condition1, 'ERROR_CODE_1', NULL),
  IFF(condition2, 'ERROR_CODE_2', NULL)
) AS dq_reasons
```

**Benefits**:
- Multiple failures per record
- Easy to analyze with FLATTEN
- Compact storage
- Clear error messages

## Warehouses

### ELT_WH (SMALL)
- **Purpose**: Data transformation, DQ processing, and Interactive Table maintenance
- **Usage**: 
  - Bronze → Silver → Gold (Dynamic Tables processing)
  - Creating and maintaining Interactive Tables in Serve layer
- **Size**: SMALL (suitable for moderate workloads)
- **Auto-suspend**: 60 seconds
- **Cost optimization**: Suspends quickly after idle

### BI_INTERACTIVE_WH (XSMALL)
- **Purpose**: Dedicated warehouse for querying Interactive Tables
- **Usage**: 
  - BI queries on Serve layer (Interactive Tables)
  - Dashboard and reporting queries
  - Optimized for read-only analytical workloads
- **Size**: XSMALL (sufficient for pre-aggregated Interactive Tables)
- **Auto-suspend**: 30 seconds
- **Cost optimization**: Aggressive auto-suspend for cost savings
- **Best Practice**: Separate query warehouse from maintenance warehouse for optimal performance

### Warehouse Separation Pattern

**Critical Design Decision:**
```sql

-- Separate warehouses for different operations
USE WAREHOUSE ELT_WH;
CREATE INTERACTIVE TABLE ...  -- Use ELT warehouse for maintenance

USE WAREHOUSE BI_INTERACTIVE_WH;
SELECT * FROM INTERACTIVE_TABLE; -- Use BI warehouse for queries
```

**Why Separate Warehouses?**
1. **Performance Isolation**: Maintenance operations don't impact query performance
2. **Cost Optimization**: Different sizing for different workloads
3. **Resource Management**: Maintenance may need more compute temporarily
4. **Query Consistency**: BI queries get consistent, predictable performance

## Monitoring Strategy

### Key Metrics

1. **Quarantine Rate**: Percentage of records failing DQ
2. **Lag Time**: Time between ingestion and availability
3. **Rule Coverage**: Percentage of data validated
4. **Pipeline Health**: Snowpipe and Dynamic Table status

### Alert Thresholds

- Quarantine rate > 5%: Investigate data source
- Quarantine rate > 20%: Critical alert
- Dynamic Table lag > 2x target: Check warehouse capacity
- Snowpipe errors: Immediate attention required

## Security Considerations

### Data Access Control

```sql
-- Schema-level access
GRANT USAGE ON SCHEMA BRONZE TO ROLE data_engineer;
GRANT SELECT ON ALL TABLES IN SCHEMA SERVE TO ROLE analyst;

-- Row-level security (if needed)
CREATE ROW ACCESS POLICY customer_isolation
  AS (customer_id STRING) RETURNS BOOLEAN ->
  CURRENT_ROLE() = 'ADMIN' OR customer_id = CURRENT_USER();
```

### Sensitive Data

- Use Snowflake Dynamic Data Masking for PII
- Store credentials in external secret managers
- Use AWS IAM for S3 access (not keys)
- Enable audit logging for compliance

## Performance Optimization

### Clustering

```sql
-- Serve layer tables clustered by date
CLUSTER BY (order_date)
CLUSTER BY (event_date)
```

### Partitioning

- Dynamic Tables automatically partition by change tracking
- Interactive Tables optimize based on access patterns
- Manual clustering on frequently filtered columns

### Query Optimization

- Use Serve layer for BI (pre-aggregated)
- Filter on clustered columns
- Leverage materialization (Dynamic/Interactive Tables)
- Monitor query profiles for optimization

## Cost Management

### Credits Usage

| Component | Estimated Daily Credits |
|-----------|------------------------|
| Snowpipe | 0.1 - 0.5 |
| ELT_WH | 1.0 - 3.0 |
| BI_WH | 0.1 - 0.5 |
| Storage | Pay per TB/month |

### Optimization Tips

1. **Target Lag**: Increase if near-real-time not required
2. **Warehouse Size**: Right-size based on workload
3. **Auto-suspend**: Aggressive settings for cost savings
4. **Time Windows**: Limit Serve tables to necessary days
5. **Archive**: Move old quarantine data to cheaper storage

## Disaster Recovery

### Backup Strategy

- Time Travel: 1-90 days (configurable)
- Fail-safe: 7-day recovery window
- Database cloning for testing
- Export critical data to S3

### Recovery Procedures

1. **Data Loss**: Use Time Travel to restore
2. **Pipeline Failure**: Refresh Snowpipes
3. **Bad Data**: Reprocess from Bronze layer
4. **Schema Change**: Version controlled deployment

## Future Enhancements

### Potential Improvements

1. **Machine Learning DQ**: Anomaly detection using Snowpark ML
2. **Real-time Alerting**: Stream to external monitoring (Datadog, PagerDuty)
3. **Auto-remediation**: Fix common issues automatically
4. **Data Lineage**: Integrate with DataHub or Atlan
5. **Custom DQ Rules**: User-defined validation functions
6. **Multi-source**: Extend to additional data sources

### Scalability

- Current design scales to millions of records/day
- Horizontal scaling via warehouse sizing
- Add more Dynamic Tables for new entities
- Partition large tables if needed

## Troubleshooting Guide

### Common Issues

**Issue**: High quarantine rate
- **Check**: `DQ_TOP_REASONS_30D` for root cause
- **Action**: Fix data source or adjust rules

**Issue**: Dynamic Table lag increasing
- **Check**: Warehouse size and query profiles
- **Action**: Increase warehouse size or optimize queries

**Issue**: Snowpipe not ingesting
- **Check**: S3 event notifications and pipe status
- **Action**: Refresh pipe, verify S3 integration

**Issue**: Duplicate records in VALID tables
- **Check**: Deduplication logic in Silver layer
- **Action**: Verify `record_id` or `payload_hash` uniqueness

## References

- [Snowflake Dynamic Tables](https://docs.snowflake.com/en/user-guide/dynamic-tables-about)
- [Snowflake Interactive Tables](https://docs.snowflake.com/en/user-guide/interactive-tables-about)
- [Snowpipe Documentation](https://docs.snowflake.com/en/user-guide/data-load-snowpipe)
- [Data Quality Best Practices](https://www.snowflake.com/blog/data-quality-best-practices/)
