/* =============================================================================
   00_Run_Tests_And_Demos.sql - run after 00_Build_All.sql (SQLCMD Mode on).

   1. Incremental load demo: late source activity -> incremental batch, with
      SCD Type 2 changes, a closing, a new contract and a price change.
   2. Data tests (row counts, reconciliation, SCD integrity, data quality ...).
   3. Pipeline tests (no-change rerun, failure + restart, abandoned batch).
      Note: test 2 changes one pending contract's incentive in src by +$500.
   4. Performance comparisons.
   5. The 46 business analysis queries.

   The demo can only be applied once per generated data set (it checks).
   Results are in test.TestResult, perf.TestResult and the etl.* log tables.
   ============================================================================= */
:setvar ProjectRoot "C:\Projects\Homebuilding-Enterprise-Analytics-DW"
:on error exit

PRINT '--- 1. Incremental load demo';
:r $(ProjectRoot)\06_ETL_Pipelines\07_Incremental_Load_Demo.sql

PRINT '--- 2. Data tests';
USE Homebuilding_Analytics;
GO
EXEC test.usp_RunDataTests @Notes = N'After full load and incremental demo';
GO

PRINT '--- 3. Pipeline tests';
EXEC test.usp_RunPipelineTests;
GO

PRINT '--- 4. Performance tests';
EXEC perf.usp_RunPerformanceTests;
GO

PRINT '--- 5. Business analysis';
:r $(ProjectRoot)\08_SQL_Analytics\04_Business_Analysis_Queries.sql

PRINT '--- Done.';
