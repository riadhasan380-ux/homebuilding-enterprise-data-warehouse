# Performance notes

Script: [`10_Performance_Optimization/01_Performance_Tests.sql`](../10_Performance_Optimization/01_Performance_Tests.sql). Run it with:

```sql
EXEC perf.usp_RunPerformanceTests;
SELECT * FROM perf.TestResult ORDER BY TestResultID;
```

## Method

`perf.usp_Measure` runs a statement 10 times through `sp_executesql` and reads the averages from `sys.dm_exec_query_stats` (matched by a GUID comment added to the statement), plus the operator list from the cached plan XML. Each test compares two versions of the same query that return the same result. Indexes created for a test are dropped at the end, so the database is left as the build created it.

A detail that took a while to find: the cheapest variants never showed up in the plan cache. Unparameterized `sp_executesql` batches are cached as ad hoc plans, and zero-cost ad hoc plans aren't cached at all. Passing a dummy `@RunNo` parameter makes them prepared plans, which are cached.

Timings are warm-cache averages on a laptop. They vary a lot between runs: the final run below was about twice as slow as an earlier run on the same laptop the same day, while the logical reads were identical apart from one page. The logical reads are the better number to compare, and the ratios between variants held up across both runs.

## Results (laptop, 2026-12-02)

| Test | Variant | Earlier run: avg ms | Final run: avg ms | Logical reads | Key plan operators |
|---|---|---:|---:|---:|---|
| 1. Date filter on ods.SalesTransaction | `WHERE YEAR(ContractDate) = 2025` | 5.8 | 13.6 | 63 | Index Scan |
| | `ContractDate >= '2025-01-01' AND < '2026-01-01'` | 1.3 | 3.8 | 22 | Index Seek |
| 2. Vendor on-time by trade, 2025 POs | no index on IssueDateKey | 44.5 | 89.2 | 822 | Clustered Index Scan |
| | covering index on IssueDateKey | 17.6 | 58.0 | 58 / 57 | Index Seek |
| 3. Milestone delay aggregation | rowstore only | 148.6 | 300.4 | 628 | Hash Match (row mode) |
| | nonclustered columnstore | 17.7 | 31.6 | 144 | Index Scan, Hash Match (batch mode) |
| 4. Current price per community/plan | correlated `MAX()` subquery | 33.5 | 66.3 | 931 | Stream Aggregate, Hash Match |
| | `ROW_NUMBER()` window | 34.2 | 65.7 | 895 | Segment, Sequence Project, Sort |
| 5. `dw.fn_DateKey` over 17k payments | UDF inlining disabled (query hint) | 291.6 | 643.4 | 341 | |
| | UDF inlined (default) | 30.1 | 57.9 | 341 | |

CPU time was within 1 ms of elapsed time for every row; full output in `11_Testing_and_Validation/results/laptop_tests_and_demos_output.txt`.

## Takeaways

1. **Sargable date filters.** Wrapping the column in `YEAR()` turns a seek into a scan. The range version was 3.5–4.5x faster in the two runs and reads a third of the pages. The ETL filters on watermark and key ranges. A few analysis queries still use `YEAR()` against `rpt.vw_MonthlyDivisionKPIs`, which returns 1,660 rows, where it makes no measurable difference.
2. **Covering index for a common filter.** The vendor scorecard filters purchase orders by issue date. A nonclustered index on `IssueDateKey` that includes the columns the query needs cut reads from 822 to 58 pages. It is created only inside the test because the warehouse is small; on a larger fact table it would be worth keeping.
3. **Columnstore for scans and aggregates.** The milestone delay query aggregates every row of a 48k-row fact. A nonclustered columnstore index let SQL Server use batch mode and made the query 8–10x faster (149 → 18 ms in one run, 300 → 32 ms in the other). This is the biggest gain in the set and the one most relevant to Power BI-style queries.
4. **Not every rewrite helps.** The `ROW_NUMBER()` version of "latest price per community and plan" is often recommended over a correlated `MAX()`. On this table they cost the same. The test stays in as a reminder to measure instead of assuming.
5. **Scalar UDF inlining (SQL Server 2019+).** `dw.fn_DateKey` is written so it can be inlined. With inlining disabled by hint it ran 10–11x slower over 17k rows. The same function is used heavily in the fact loads.

## Pipeline timings

| Run | Laptop, earlier run | Laptop, final run | Sandbox (2 vCPU Linux VM) |
|---|---:|---:|---:|
| Whole build (`00_Build_All.sql`) | 11 min 17 s | 15 min 42 s | 90 s (clean clone) |
| Source data generation (246,152 rows) | 303 s | 346 s | 38–47 s |
| First full load (extract → ODS → warehouse) | 337.9 s | 543.3 s | 48.0–58.5 s |
| of which the ODS step | 271.6 s | 394.9 s | about 43 s |
| Incremental demo (274 rows extracted) | 19.1 s | 61.5 s | |
| Incremental reruns in the pipeline tests | 3.0–4.7 s | 6.7–9.9 s | |

The laptop was much slower than the sandbox for the same scripts, and also varied a lot between its own runs. The ODS load (hash-compare `MERGE` on 25 tables plus the data-quality rules) is the heaviest step everywhere, but every step was several times slower on the laptop, including data generation, which points at the machine (it had other applications open, including Power BI Desktop during the final run) rather than one query. The laptop runs were not profiled further.

## Not measured

- No test with more data than the generated set (~250k source rows, ~270k fact rows).
- Index maintenance and statistics updates are left to SQL Server defaults; there is no maintenance job.
- Power BI query performance was not measured beyond noting that a full refresh (schema and data) of the import model took several minutes on the laptop.
