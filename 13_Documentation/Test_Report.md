# Test report

All numbers below were copied from actual runs. Two environments were used:

- **Laptop**: SQL Server 2025 Enterprise Evaluation (17.0.1000.7) on Windows, scripts run from SSMS 22. This is the run the README quotes.
- **Sandbox**: SQL Server 2025 Developer on Linux, scripts run with `sqlcmd`. Used during development, for a clean-clone rebuild of the repository, and for the SQL Agent job (Agent is not running on the laptop).

Raw outputs are in [`11_Testing_and_Validation/results/`](../11_Testing_and_Validation/results/).

## How to run

```sql
-- After 00_Build_All.sql has finished (it ends with the first full load):
:r 00_Run_Tests_And_Demos.sql          -- SQLCMD mode in SSMS

-- Or one suite at a time:
EXEC gen.usp_ValidateSourceData;       -- 22 checks on the generated source data
EXEC test.usp_RunDataTests;            -- 103 checks on staging/ODS/warehouse
EXEC test.usp_RunPipelineTests;        -- 13 checks: idempotency, failure/restart, abandoned batch
SELECT * FROM test.vw_LatestResults;   -- results of the last run of each suite
```

`test.usp_RunPipelineTests` runs real pipeline batches (including one that fails on purpose), so run it on a copy you don't mind changing.

## Summary (laptop, final run on 2026-12-02)

The database was rebuilt from scratch with `00_Build_All.sql` (finished 16:05, 15 min 42 s in SSMS) and `00_Run_Tests_And_Demos.sql` was run straight after it (finished 16:13, 4 min 39 s). Outputs: `results/laptop_build_output.txt` and `results/laptop_tests_and_demos_output.txt`.

| Suite | Checks | Passed | Failed |
|---|---:|---:|---:|
| Source data validation (`gen.usp_ValidateSourceData`) | 22 | 22 | 0 |
| Data tests (`test.usp_RunDataTests`) | 103 | 103 | 0 |
| Pipeline tests (`test.usp_RunPipelineTests`) | 13 | 13 | 0 |
| **Total** | **138** | **138** | **0** |

The same 138 checks also passed on a clean copy of the repository in the sandbox (`results/clean_clone_test_sandbox.txt`), and the business-query output from the laptop run matches the sandbox output line for line once whitespace is normalized.

Data tests by category:

| Category | Checks | What they compare |
|---|---:|---|
| Row counts | 36 | src = ODS for all 25 tables; fact rows = ODS rows; current dimension members = ODS rows |
| Duplicates | 5 | customer numbers and emails, contract numbers, PO numbers, homes with two live contracts |
| Referential integrity | 6 | no disabled or untrusted FKs; 58 FKs on the facts; no `-1` keys where a value must exist |
| Reconciliation | 34 | money totals src vs warehouse (closed revenue, contract value, gross profit, budget/actual cost, PO amounts, payments, option revenue) plus a column-by-column `EXCEPT` of src vs ODS for all 25 tables |
| SCD Type 2 | 7 | one current version per member, no gaps or overlaps, history spans 1900-01-01 to 9999-12-31, every sale points at the version valid on its contract date |
| Data quality | 8 | rejected rows = injected bad rows (66), removed duplicates = injected duplicates (1,294), standardized phone/email/state/name formats |
| Business rules | 7 | backlog in the inventory snapshot = backlog in FactSales (267), no snapshot rows after closing, closed/cancelled/backlog flags mutually exclusive, gross − incentive = net |

A few of the reconciliation results, as they came out:

| Check | Source | Warehouse |
|---|---:|---:|
| Closed revenue | 2,738,962,350.00 | 2,738,962,350.00 |
| Gross profit on closed sales | 679,829,243.55 | 679,829,243.55 |
| Actual construction cost | 2,205,209,253.54 | 2,205,209,253.54 |
| Purchase order amount | 1,624,113,863.64 | 1,624,113,863.64 |
| Signed payment amount | 2,898,011,255.00 | 2,898,011,255.00 |

## Pipeline tests

| # | Test | Result |
|---|---|---|
| 1 | Rerun with no source changes: rows inserted/updated/deleted in ODS and warehouse = 0 | PASS |
| 2 | That rerun ends as Succeeded | PASS |
| 3 | Add a $500 incentive to a pending sale, then run with `@FailAtStep = 'DW:FactSales'`: the pipeline raises the error | PASS |
| 4 | Failed batch is marked Failed | PASS |
| 5 | Watermarks did not move | PASS |
| 6 | ODS already has the change (ODS step committed before the failure) | PASS |
| 7 | FactSales does not (the fact load rolled back) | PASS |
| 8 | Error written to `etl.ErrorLog` | PASS |
| 9 | Run again: batch Succeeded | PASS |
| 10 | FactSales now has the change | PASS |
| 11 | Total contract value src = FactSales after the restart | PASS |
| 12 | Watermarks advanced | PASS |
| 13 | A batch left in Running by a dead session is marked Abandoned by the next run | PASS |

Tests 9–10 are the reason fact loads read "ODS rows changed since the last *successful* batch" rather than "rows changed in this batch". The first version used the latter, and the restart would have skipped the change because the ODS row was already up to date.

## Incremental load demo

`06_ETL_Pipelines/07_Incremental_Load_Demo.sql` makes a set of realistic changes in the source system dated 2026-11-30 and runs an incremental batch. Laptop result (batch 2, 61.5 s in the final run; 19.1 s in an earlier run on the same laptop):

| Layer | Read | Inserted | Updated | Deleted |
|---|---:|---:|---:|---:|
| Extract | 274 | 274 | | |
| ODS | 274 | 7 | 9 | |
| DW dimensions | 13,104 | 1 | 2 | |
| DW facts | 21 | 5,011 | 2 | 5,008 |

The 274 extracted rows are larger than the 16 real changes because of the 5-minute overlap on each watermark (rows near the old high watermark are read again and dropped by the hash compare). The 5,008 deletes are the inventory snapshot being rebuilt from the earliest changed month (2026-04-30) to 2026-11-30.

SCD Type 2 results after the demo:

| Member | Old version | New version | Facts on old version |
|---|---|---|---:|
| Customer 5630 (moved into the home she bought) | McDonough, to 2026-12-02 16:09 | Alpharetta, current | 1 (her sale) |
| Community Oak Crossing (HOA fee change) | $90, to 2026-12-02 16:09 | $105, current | 30 |
| Sales rep Madison Kennedy (transferred) | Houston, to 2026-12-02 16:09 | Dallas-Fort Worth, current | 58 |

The customer's phone number correction was a Type 1 change and was applied to both versions.

## Concurrency, negative and dashboard checks (laptop)

These three scripts are in `11_Testing_and_Validation/` and were run in SSMS on the laptop after the main tests. Each was first run in the sandbox with the same result.

**Concurrency guard** (`05_Concurrency_Test.sql`, output in `results/laptop_concurrency_test_output.txt`). Window 1 took the pipeline's application lock at 16:19:46.5 and held it for 45 seconds. Window 2 started `etl.usp_RunPipeline` at 16:19:53 and got error 50200 `Another pipeline run is in progress.`; the highest BatchID was 7 before and after, so no batch row was created. Window 1 released the lock at 16:20:31.6. This needs two sessions because `sp_getapplock` is re-entrant within one session.

**Negative test** (`04_Negative_Data_Test.sql`, output in `results/laptop_negative_test_output.txt`). To check that the data tests can actually fail, four faults are made inside a transaction, `test.usp_RunDataTests` runs, and everything is rolled back:

| Fault | Tests that failed |
|---|---|
| +$1,000 on one closed sale in FactSales only | closed revenue, total contract value, gross − incentive = net |
| City changed on one source customer, not loaded | src vs ODS column compare for Customer |
| An expired customer version extended by one day | SCD2 gaps or overlaps |
| One FactPayment row deleted | FactPayment row count, signed payment amount |

7 of 103 tests failed, every fault was caught by at least one test, and afterwards there were 0 open transactions and 0 saved test runs from the rolled-back attempt. A first attempt at the SCD2 fault (setting an expired row back to current) was rejected by the filtered unique index `UX_DimCustomer_Current`, so that case is prevented by the schema rather than detected by a test.

**Error recovery** is covered by the pipeline tests above (simulated failure in the FactSales step, then a restart, plus a batch left in Running by a dead session). All 12 of those checks passed in the final laptop run.

**Dashboard KPIs** (`03_Dashboard_KPI_Checks.sql`, output in `results/laptop_dashboard_kpi_checks_output.txt`). The script recomputes every KPI card on the seven report pages for 2026 from the `rpt` views, using the same rules as the DAX measures (closing date for revenue and margin, contract date for orders, data through 2026-11-30, prior-year comparison over the same days). The 41 values were compared with the cards in Power BI Desktop after a full refresh of the rebuilt database; see the Power BI section of the README.

## Not tested

- The SQL Agent job (`06_ETL_Pipelines/08_Optional_SQL_Agent_Job.sql`) was created and started only in the sandbox, with Agent enabled (`results/agent_job_test_sandbox.txt`): the script ran twice without error, the job ran batch 8 successfully, and the data tests passed afterwards. Its retry setting and the 02:30 schedule were not exercised. It was not installed on the laptop, where SQL Agent is stopped.
- The Power BI cards were compared with `03_Dashboard_KPI_Checks.sql` by eye. Charts and tables other than the scorecard totals were not checked value by value.
- No test covers more than one year of incremental runs or data volumes beyond the ~250k generated source rows.
