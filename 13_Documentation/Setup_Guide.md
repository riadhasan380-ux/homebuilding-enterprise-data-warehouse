# Recreating the project

## Requirements

- SQL Server 2022 or later. The ETL and generator use `GREATEST`/`LEAST`, and one SQL example uses `GENERATE_SERIES`, `DATE_BUCKET` and `IS DISTINCT FROM`, all added in SQL Server 2022. It has only been tested on SQL Server 2025 (Enterprise Evaluation on Windows, Developer on Linux); 2022 and Express editions were not tested. The database takes about 800 MB.
- SQL Server Management Studio (tested with SSMS 22), or `sqlcmd`.
- Power BI Desktop, only for the dashboard. The project folder uses the PBIR report format, so it needs a recent release; it was tested only with the Microsoft Store version installed on the laptop in December 2026.
- Permission to create a database on the instance.

Nothing else is installed or downloaded. The build doesn't read or write any files outside the database.

## 1. Get the files

Clone or download the repository, for example to `C:\Projects\Homebuilding-Enterprise-Analytics-DW`.

## 2. Build the database (one script)

1. Open `00_Build_All.sql` in SSMS.
2. Turn on SQLCMD mode: **Query → SQLCMD Mode**.
3. Change the `ProjectRoot` line at the top to the folder you cloned into:
   ```sql
   :setvar ProjectRoot "C:\Projects\Homebuilding-Enterprise-Analytics-DW"
   ```
4. Run it (F5). On the test laptop it took 11 to 16 minutes in two runs (data generation about 5–6 minutes, the first full load 5.5–9 minutes). In the Linux test VM the whole build took about 90 seconds.

The folder path may contain spaces; keep the quotes in the `:setvar` line. A full build and test run from a folder with spaces was done with `sqlcmd` on Linux, and the same `:setvar` / `:r` pattern was checked in SSMS on Windows with a small include file.

The script creates `Homebuilding_Analytics`, the 11 schemas, the source tables, generates the data, validates it, creates the staging/ODS/warehouse/reporting objects and the test framework, and finishes with the first full pipeline run. The output ends with a summary per layer; compare it with [`11_Testing_and_Validation/results/laptop_build_output.txt`](../11_Testing_and_Validation/results/laptop_build_output.txt).

**Safety.** `02_Database_Setup/01_Create_Database.sql` only drops `Homebuilding_Analytics` if the existing database carries this project's ownership marker (an extended property the script sets). If a database with that name exists without the marker, the script stops with an error instead of dropping it. No other database is touched.

With `sqlcmd` instead of SSMS, edit the same `:setvar` line (a `:setvar` in the script takes precedence over `-v` on the command line) and run:

```bat
sqlcmd -S localhost -E -C -I -b -i 00_Build_All.sql
```

## 3. Run the tests and demos

Open `00_Run_Tests_And_Demos.sql`, set `ProjectRoot` the same way, enable SQLCMD mode and run it. It:

1. makes a set of changes in the source system and runs an incremental load (`06_ETL_Pipelines/07_Incremental_Load_Demo.sql`),
2. runs the 103 data tests,
3. runs the 13 pipeline tests (these run real batches, including one that fails on purpose),
4. runs the performance comparisons,
5. runs the 46 business queries.

It took 2 to 5 minutes on the laptop and should end with 138 passed checks and none failed. The incremental demo can only run once per build (it refuses to run if its demo customer already exists); rebuild with `00_Build_All.sql` to run it again.

## 4. Open the dashboard

Open `09_Power_BI/Homebuilding_Analytics.pbip` (or the `.pbix`) in Power BI Desktop and click **Refresh**. If SQL Server isn't the default instance on `localhost`, change the `Server` parameter under **Transform data → Edit parameters** first. The refresh imports about 270k rows and took several minutes on the laptop. To check the dashboard against the database, run `11_Testing_and_Validation/03_Dashboard_KPI_Checks.sql` and compare its 41 values with the cards for 2026.

When Power BI connects to `localhost` it may ask about encryption support; choosing to connect without encryption is fine for a local instance.

## Optional extra checks

These are in `11_Testing_and_Validation/` and are run by hand after the build:

- `04_Negative_Data_Test.sql` breaks four things inside a transaction, runs the data tests (7 of 103 should fail) and rolls everything back.
- `05_Concurrency_Test.sql` needs two query windows: one holds the pipeline lock for 45 seconds while the other tries to start a run and should get error 50200.
- `06_ETL_Pipelines/08_Optional_SQL_Agent_Job.sql` creates a nightly SQL Agent job. It needs SQL Agent running and was tested only on the Linux VM.

## Running pieces individually

Every script can be run on its own in the order listed in `00_Build_All.sql`. Useful entry points once the database exists:

```sql
EXEC gen.usp_GenerateAll;                         -- regenerate source data (same seed = same data)
EXEC gen.usp_ValidateSourceData;                  -- 22 checks on the source data
EXEC etl.usp_RunPipeline @LoadType = 'Full';      -- reload everything
EXEC etl.usp_RunPipeline;                         -- incremental (the default)
EXEC test.usp_RunDataTests;
SELECT * FROM etl.vw_BatchSteps WHERE BatchID = (SELECT MAX(BatchID) FROM etl.BatchRun);
```

## Removing it

```sql
USE master;
ALTER DATABASE Homebuilding_Analytics SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
DROP DATABASE Homebuilding_Analytics;
```
