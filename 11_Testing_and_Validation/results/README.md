# Saved outputs

Text output from actual runs: copied from the SSMS results pane (text mode) on the laptop, or captured from `sqlcmd` on the Linux VM. In the laptop files, repeated spaces and the dashed lines under column headers were removed to keep them readable; nothing else was changed.

**Laptop**: SQL Server 2025 Enterprise Evaluation (17.0.1000.7) on Windows, SSMS 22. Final run on 2026-12-02.

| File | What |
|---|---|
| `laptop_build_output.txt` | `00_Build_All.sql`: generation summary, source validation (22 checks), object counts, first full load |
| `laptop_tests_and_demos_output.txt` | `00_Run_Tests_And_Demos.sql`: incremental demo, 103 data tests, 13 pipeline tests, performance comparisons, business queries |
| `laptop_negative_test_output.txt` | `04_Negative_Data_Test.sql`: data tests against deliberately broken data, rolled back (7 of 103 fail as expected) |
| `laptop_concurrency_test_output.txt` | `05_Concurrency_Test.sql`: two SSMS windows; the second pipeline run is blocked |
| `laptop_dashboard_kpi_checks_output.txt` | `03_Dashboard_KPI_Checks.sql`: the 41 KPI card values for 2026, compared with Power BI |

**Linux VM**: SQL Server 2025 Developer (17.0.5065.9), `sqlcmd`.

| File | What |
|---|---|
| `clean_clone_test_sandbox.txt` | The repository cloned into a new folder whose path contains spaces, built and tested from scratch (138 of 138) |
| `agent_job_test_sandbox.txt` | `08_Optional_SQL_Agent_Job.sql` with SQL Agent enabled: job created, started, batch succeeded |
| `business_queries_sandbox_output.txt` | `08_SQL_Analytics/04_Business_Analysis_Queries.sql` |
| `sql_fundamentals_sandbox_output.txt`, `sql_intermediate_sandbox_output.txt`, `sql_advanced_sandbox_output.txt` | The three SQL example scripts |
| `concurrency_test_sandbox.txt`, `negative_test_sandbox.txt` | Earlier runs of the concurrency and negative tests, from ad hoc scripts written before `04_` and `05_` existed. Kept for reference; the laptop files above come from the current scripts |
