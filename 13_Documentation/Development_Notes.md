# Development notes

Problems that came up while building and testing this, and what was changed because of them. These all happened; the error numbers are the ones SQL Server actually returned.

## Environment

**No SSIS, SQL Agent stopped.** The target laptop has SQL Server 2025 Enterprise Evaluation, but no SSIS service, no Visual Studio/SSDT, and SQL Agent is set to manual and stopped (Agent XPs disabled). The pipeline was written as T-SQL procedures with a single entry point. An Agent job script is included but not installed.

**Files vs. the service account.** The plan was to generate CSV files and `BULK INSERT` them, but the SQL Server service account can't read files on a user's desktop by default. Generating the data inside the database removed the problem, and made the whole build one script.

## Data generation

**Slow random numbers.** A scalar hash-based `gen.fn_Rand` took about 8.7 s for 100k rows × 7 calls (about 12 µs per hash) on the 2-core test VM. `gen.tvf_Rand8` returns eight uniform numbers from one `SHA2_256` hash and is used where a row needs several random draws.

**Msg 220, arithmetic overflow on `smallint`.** `CAST(n AS smallint)` on a 100k-row numbers table failed even though a join filter limited `n` to small values. SQL Server evaluated the cast before applying the filter. Bounding the numbers in a derived table so the cast can never see an out-of-range value fixed it. Lesson: a `WHERE` clause doesn't guarantee evaluation order.

**Msg 8111 inside procedures only.** `ALTER TABLE ... ADD PRIMARY KEY` on a work table built with `SELECT ... INTO` failed with "Cannot define PRIMARY KEY constraint on nullable column" when run inside a procedure, but not when the same statements were run by hand. Replaced with `CREATE UNIQUE CLUSTERED INDEX`, which has no NOT NULL requirement.

**Calibrating the generator.** The first full runs produced unrealistic data:
- orders collapsed after 2021 (1,843 → 558 a year) because communities sold out faster than new ones opened; absorption was slowed and community openings were spread out to 2026;
- 46% of purchase orders were variance POs; cost sensitivity was lowered and the VPO threshold raised to max($500, 2%), giving about 24%;
- gross margins came out at 29–36%; construction and lot costs were raised about 15% to land at 19–28%;
- some earnest-money payment dates fell after the snapshot date for contracts signed in the last days of November; they are now capped at the as-of date.

**Missing milestones.** After the first full run `ConstructionMilestone` had zero rows: the schedule was calculated in a work table and never published. Added the insert and a validation check ("started home without exactly 8 milestones").

**Bad audit dates in the source.** While writing the incremental demo, two generator bugs showed up: scheduled payments had `CreatedDate` equal to their future due date (so later than `ModifiedDate`, and in the future), and 5,985 permit cost lines were created after their posting date. Both would have confused a watermark-based extract. Fixed in the generator, and validation checks 21 and 22 were added so they can't come back.

## Pipeline

**Restart lost changes (design bug caught by a test).** Fact loads originally processed "ODS rows changed in this batch". The failure/restart test showed the problem: a batch that fails after the ODS step has already updated the ODS, so the rerun sees no changes and the warehouse never gets them. Fact loads now process ODS rows changed since the last *successful* batch.

**SCD attribute in the wrong type.** `DimEmployee.PrimaryCommunityName` started as Type 1. The sales-rep transfer in the incremental demo showed the old (Houston) version of the rep pointing at the new Dallas community, which made the history inconsistent. It moved to the Type 2 attribute set.

**Misleading step counts.** The reference-dimension step ran six `MERGE` statements with one counter and logged inserts as updates. It now counts with `OUTPUT $action`.

**Msg 8156, duplicate column `RowHash`.** `SELECT x.*` from an ODS table already includes `RowHash`, and the query added another. Listed the columns explicitly.

**Msg 8124 in the monthly KPI view.** The first version computed each measure with a `CROSS APPLY` containing `SUM(CASE ... outer column ...)`, which SQL Server rejects ("aggregate with an outer reference"). It was rewritten as one pre-aggregated CTE per event type (orders, cancellations, closings, backlog) joined to a month × division grid, which is also easier to read.

**Testing the concurrency guard.** `sp_getapplock` is re-entrant within a session, so the guard can't be tested from one query window. It was tested with two `sqlcmd` sessions in the Linux VM: the second got `Msg 50200` and no batch row was created.

## Tests and performance harness

**Msg 529 in the test logger.** `test.usp_Record` formatted `sql_variant` values with a `CASE`; a branch converting to `datetime2` raised Msg 529 for `bigint` values even though that branch wasn't selected. Rewritten with `IF/ELSE`.

**Plans missing from the cache.** The performance harness found no `dm_exec_query_stats` rows for the cheapest variants. Unparameterized `sp_executesql` batches are cached as ad hoc plans, and zero-cost ad hoc plans aren't cached. Passing a dummy parameter makes them prepared plans, which are cached.

**Tests that couldn't fail.** A negative run (four deliberate faults inside a rolled-back transaction) was used to make sure the data tests actually fail when the data is wrong. All four faults were caught by at least one test. It was later saved as `11_Testing_and_Validation/04_Negative_Data_Test.sql`, along with `05_Concurrency_Test.sql` for the two-session lock test.

**KPI check script rounding.** The first version of `03_Dashboard_KPI_Checks.sql` collected values in a `VALUES` list, and SQL Server promoted every value to the type with the largest scale, `decimal(…, 2)`, so percentages came out rounded to whole percents before formatting. Casting each value to `float` fixed it.

## Power BI

**A filter that overrode the axis.** `New Delays = CALCULATE(COUNTROWS(Milestones), NOT ISBLANK(Milestones[DelayReason]))` showed the same total for every delay cause. A boolean filter on a column replaces the existing filter on that column, including the one coming from the chart axis. Wrapping it in `KEEPFILTERS` fixed it.

**`LastDate` as a variable name.** A measure with `VAR LastDate = ...` failed with "The syntax for 'LastDate' is incorrect" because `LASTDATE` is a DAX function. Renamed the variable.

**Cancellations without a date filter.** Early on, the Cancellations measure counted every row when no cancellation date applied, which made Net Orders 0 and the cancellation rate 100%. It now filters `Sales[IsCancelled] = TRUE()` along with the cancellation-date relationship.

**Column types after a schema refresh.** The PBIP was written with money columns as fixed decimal. After the warehouse was rebuilt, a full "schema and data" refresh in Power BI Desktop re-read the column types from SQL Server and saved them as decimal number (double), with default summarization set to sum. The saved files are the ones Power BI wrote. All measures use explicit DAX, and the KPI cards still matched the SQL check script to the cent, so this was left as is. Forcing `Currency.Type` in each Power Query step would keep fixed decimal through future schema refreshes.

**Smaller fixes from reviewing the pages:** a blank instead of 0% for reps with no cancellations (`DIVIDE([Cancellations] + 0, ...)`), age bands sorting alphabetically (added a sort column in Power Query), tables and cards truncated at the default sizes, and a 27-quarter axis that needed a scroll bar (switched to a continuous monthly date axis).

## Known limitations

- PO "on-time" uses the schedule date set when the PO was issued, which is never re-baselined after earlier delays, so later trades look worse than they are. Documented on the dashboard and in the analysis rather than changed in the generator.
- Job cost has no carrying-cost or overhead category, so slower builds don't cost margin in this data.
- The incremental demo changes one set of records once; there is no long-running simulation of daily loads.
- The Power BI KPI cards are checked against `11_Testing_and_Validation/03_Dashboard_KPI_Checks.sql` by eye, not by an automated test.
