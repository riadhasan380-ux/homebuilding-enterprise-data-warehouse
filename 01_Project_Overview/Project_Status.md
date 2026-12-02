# Project status

What is built and has been run, what exists but hasn't been run, and what isn't done.

## Built, run and tested

| Component | Evidence |
|---|---|
| Database build from one script (`00_Build_All.sql`) | Run end to end on SQL Server 2025 on Windows (laptop) and on Linux (test VM). Output: `11_Testing_and_Validation/results/laptop_build_output.txt` |
| Source system: 25 tables, 33 FKs, 70 check constraints, 108 indexes, 25 `ModifiedDate` triggers | Build output |
| Fictional data generator: 246,152 source rows, seeded and reproducible | Same row counts on both machines; 22 validation checks pass |
| Staging, cleansing views, ODS with 27 validation rules | Data tests: 66 injected bad rows rejected, 1,294 injected duplicates removed |
| Full and incremental ETL with watermarks, logging, error handling, restart | Full load (batch 1) and incremental demo (batch 2) on the laptop; pipeline tests |
| Star schema: 15 dimensions (3 SCD Type 2), 8 facts, 58 fact foreign keys | Data tests (row counts, RI, SCD2 checks, reconciliation) |
| Reporting views (27) | Used by Power BI and the analysis queries |
| 138 automated checks (22 + 103 + 13) | 138 passed on the laptop, and again in the Linux VM after a clean rebuild from the final repository files; see [Test report](../13_Documentation/Test_Report.md) |
| Negative test of the data tests (`04_Negative_Data_Test.sql`) | Laptop and Linux VM; 4 faults, 7 of 103 tests failed as expected, everything rolled back |
| Concurrency guard, one pipeline run at a time (`05_Concurrency_Test.sql`) | Laptop (two SSMS windows) and Linux VM: second run blocked with error 50200, no batch row created |
| SQL Agent job (`06_ETL_Pipelines/08_Optional_SQL_Agent_Job.sql`) | Linux VM only, with Agent enabled: job created (script run twice), started, batch succeeded. Schedule and retry not exercised |
| Performance comparisons (5 pairs) | Laptop results in the [performance notes](../13_Documentation/Performance_Report.md) |
| SQL examples: fundamentals (24), intermediate (26), advanced (20) | Run without errors in the Linux VM; outputs in `11_Testing_and_Validation/results/` |
| Business questions (46) | Run on the laptop (inside `00_Run_Tests_And_Demos.sql`) and in the Linux VM with the same results |
| Power BI report, 7 pages, 54 measures | Opened from the PBIP in Power BI Desktop on the laptop, fully refreshed (schema and data) after the final rebuild, saved as PBIP and PBIX. All 41 KPI card values matched `03_Dashboard_KPI_Checks.sql` (output in `11_Testing_and_Validation/results/`); screenshots retaken from that refresh |

## Optional and untested on the laptop

- `06_ETL_Pipelines/08_Optional_SQL_Agent_Job.sql` (nightly job). SQL Agent is stopped on the Windows laptop, and starting it would mean changing a Windows service and the server configuration, so the job was not installed there. It was tested only on the Linux VM (see above).

## Not done / possible next steps

- Scheduling and alerting in a real environment (the Agent job's schedule, retries and notifications).
- Row-level security in Power BI (division managers seeing only their division).
- Publishing the report to the Power BI service.
- An SSIS or Azure Data Factory version of the pipeline for comparison.
- Automated tests for the Power BI measures (for example DAX queries compared with SQL results).
- Loads at larger volumes, and a simulation of many daily incremental loads.
- Carrying costs (interest, overhead) in job cost, and re-baselined PO schedules, so build time and vendor on-time metrics mean more.
