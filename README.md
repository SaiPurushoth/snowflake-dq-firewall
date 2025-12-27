# Snowflake Data Quality Analytics

A production-ready data quality firewall implementation for Snowflake that validates and monitors data quality across your data pipeline.

## 📋 Overview

This project implements a **Bronze-Silver-Gold** data architecture with built-in data quality checks and monitoring:

- **Bronze Layer**: Raw data ingestion from S3 with change tracking
- **Silver Layer**: Parsed, deduplicated data using Dynamic Tables
- **Gold Layer**: Quality-validated data with quarantine mechanism
- **Serve Layer**: Aggregated KPIs and DQ metrics using Interactive Tables

## 🎯 Built on Modern Snowflake Technologies

### 🔄 Dynamic Tables (Silver & Gold Layers)

**Auto-refreshing tables that process only changed data** - no orchestration needed

- Automatically parse, deduplicate, and validate data
- Incremental refresh (only processes changes)
- Set refresh frequency with `TARGET_LAG` (e.g., 3 minutes)
- **Result**: No Airflow/dbt required for data transformations

### ⚡ Interactive Tables + Dedicated BI Warehouse (Serve Layer)

**Lightning-fast tables optimized for BI dashboards** - sub-second queries

- Pre-aggregated KPIs ready for visualization
- Auto-maintained and auto-clustered
- **Created** using `ELT_WH` (for maintenance operations)
- **Queried** using dedicated `BI_INTERACTIVE_WH` (optimized for BI workloads)
- **Result**: Connect Tableau/PowerBI directly for instant insights

## 🏗️ Architecture

```
S3 → Snowpipe → Bronze (Raw) → Silver (Dynamic Tables) → Gold (Dynamic Tables) → Serve (Interactive Tables)
                                   Parsed/Dedup           Validated/Quarantine      BI-Ready KPIs
```

### Key Features

- ✅ **Dynamic Tables**: Zero-orchestration incremental processing
- ✅ **Interactive Tables**: Sub-second BI query performance
- ✅ Automated data ingestion via Snowpipe
- ✅ Real-time data quality validation
- ✅ Intelligent quarantine mechanism for invalid records
- ✅ Version-controlled DQ rules
- ✅ Continuous DQ health metrics and trend analysis

## 🚀 Quick Start

### Prerequisites

- Snowflake account with appropriate permissions
- S3 bucket with data files (NDJSON format)
- Storage Integration configured in Snowflake

### Setup

1. **Configure S3 Integration** (if not already done):

   ```sql
   -- Update the storage integration name in setup/01_infrastructure.sql
   -- Replace 'SAI_POC_S3_INTEGRATION' with your integration name
   ```

2. **Deploy the Database**:

   ```sql
   -- Run in order:
   snowsql -f setup/01_infrastructure.sql
   snowsql -f setup/02_bronze_layer.sql
   snowsql -f setup/03_silver_layer.sql
   snowsql -f setup/04_gold_layer.sql
   snowsql -f setup/05_serve_layer.sql
   ```

3. **Verify Setup**:

   ```sql
   -- Check pipe status
   SELECT * FROM TABLE(INFORMATION_SCHEMA.PIPE_USAGE_HISTORY(
     DATE_RANGE_START => DATEADD('hour', -1, CURRENT_TIMESTAMP())
   ));

   -- View DQ health
   SELECT * FROM DQ_FIREWALL.SERVE.DQ_HEALTH_DAILY_90D
   ORDER BY event_date DESC LIMIT 10;
   ```

## 📊 Data Quality Rules

The firewall validates the following rules:

### Orders Table

- ✅ `order_id` must be present
- ✅ `customer_id` must be present
- ✅ `order_ts` must be a valid timestamp
- ✅ `amount` must be present and > 0
- ✅ `currency` must be present

### Payments Table

- ✅ `payment_id` must be present
- ✅ `order_id` must be present and exist in valid orders
- ✅ `paid_ts` must be a valid timestamp
- ✅ `paid_amount` must be present and > 0

Failed records are automatically moved to quarantine tables with detailed error reasons.

## 📁 Project Structure

```
.
├── README.md                      # This file
├── setup/
│   ├── 01_infrastructure.sql      # Database, schemas, warehouses, stages
│   ├── 02_bronze_layer.sql        # Raw tables and Snowpipe setup
│   ├── 03_silver_layer.sql        # Parsed and deduplicated tables
│   ├── 04_gold_layer.sql          # Validated data and quarantine
│   └── 05_serve_layer.sql         # KPI and DQ metric tables
├── queries/
│   └── monitoring.sql             # Operational queries for monitoring
└── docs/
    └── architecture.md            # Detailed architecture documentation
```

## 🔍 Key Tables

### Serve Layer (Ready for BI Tools)

- `KPI_REVENUE_DAILY_90D` - Daily revenue metrics (90-day rolling)
- `DQ_HEALTH_DAILY_90D` - Data quality health metrics
- `DQ_TOP_REASONS_30D` - Top DQ failure reasons

### Gold Layer (Validated Data)

- `ORDERS_VALID` / `PAYMENTS_VALID` - Clean, validated records
- `ORDERS_QUARANTINE` / `PAYMENTS_QUARANTINE` - Failed validations
- `REVENUE_FACT` - Order-payment reconciliation
- `DQ_SUMMARY_DAILY` - Aggregated DQ statistics
- `DQ_SUMMARY_BY_REASON_DAILY` - DQ failures by reason

## 📈 Monitoring Queries

```sql
-- View quarantine rate trend
SELECT
  event_date,
  orders_quarantine_rate,
  payments_quarantine_rate
FROM DQ_FIREWALL.SERVE.DQ_HEALTH_DAILY_90D
ORDER BY event_date DESC
LIMIT 30;

-- Top DQ issues in last 30 days
SELECT
  dq_reason,
  SUM(row_count) AS total_failures
FROM DQ_FIREWALL.SERVE.DQ_TOP_REASONS_30D
GROUP BY dq_reason
ORDER BY total_failures DESC;

-- Recent quarantined records
SELECT
  order_id,
  customer_id,
  dq_reasons,
  detected_at
FROM DQ_FIREWALL.GOLD.ORDERS_QUARANTINE
ORDER BY detected_at DESC
LIMIT 100;
```

## 🔧 Configuration

### Updating DQ Rules

1. Modify validation logic in `setup/04_gold_layer.sql`
2. Update the rule version:
   ```sql
   INSERT INTO DQ_FIREWALL.ADMIN.DQ_RULESET(ruleset_name, rule_version, notes)
   VALUES ('DQ_FIREWALL_CORE', 'v1.0.2', 'Added new validation rule');
   ```
3. Redeploy the affected Dynamic Tables

### Adjusting Refresh Intervals

```sql
-- Change target lag for faster/slower updates
ALTER DYNAMIC TABLE DQ_FIREWALL.SILVER.ORDERS_SILVER
SET TARGET_LAG = '1 minute';
```

## 💡 Best Practices

1. **Monitor Quarantine Rates**: Set up alerts when quarantine rates exceed thresholds
2. **Review DQ Reasons**: Regularly analyze `DQ_TOP_REASONS_30D` to identify data issues
3. **Warehouse Sizing**: Adjust warehouse sizes based on data volume
4. **Rule Versioning**: Always update rule versions when changing validation logic
5. **Cost Optimization**: Use appropriate target lags for Dynamic Tables

## 📝 License

This project is provided as-is for educational and production use.

## 🤝 Contributing

Contributions are welcome! Please feel free to submit issues or pull requests.

## 📧 Support

For questions or issues, please open a GitHub issue or contact
