# Architecture and design

## Layers

Everything lives in one SQL Server database, `Homebuilding_Analytics`, split into schemas so each layer can be secured and reasoned about on its own.

```mermaid
flowchart LR
    GEN["gen<br/>data generator<br/>(T-SQL, seeded)"] --> SRC
    SRC["src<br/>source system<br/>25 tables, 3NF"] -->|"watermark extract<br/>etl.usp_ExtractTable"| STG
    STG["stg<br/>landing, all text<br/>truncate + load"] -->|"cleanse, type, validate,<br/>dedupe, MERGE<br/>etl.usp_LoadODSTable"| ODS
    ODS["ods<br/>typed, current state<br/>25 tables"] -->|"SCD1/SCD2 dims,<br/>fact MERGE<br/>etl.usp_LoadDW_*"| DW
    DW["dw<br/>star schema<br/>15 dims, 8 facts"] --> RPT
    RPT["rpt<br/>27 views"] --> PBI["Power BI<br/>import model"]
    RPT --> SQL["08_SQL_Analytics<br/>queries"]
    STG -.->|"rejects, duplicates"| DQ["dq<br/>rules, rejects,<br/>duplicates"]
    ETL["etl<br/>batches, steps,<br/>watermarks, errors"] -.-> SRC
```

| Schema | Purpose |
|---|---|
| `src` | The "operational system": a normalized homebuilder database with keys, check constraints and `ModifiedDate` triggers. Filled by the generator. |
| `gen` | Generator procedures, word lists and work tables. Not part of the pipeline. |
| `stg` | One landing table per source table, every column `nvarchar`, as a file or API extract would arrive. Truncated by each batch. |
| `ods` | Cleansed, typed, de-duplicated current state of every source table, with row hashes and batch audit columns. |
| `dw` | Star schema: 15 dimensions (3 of them SCD Type 2) and 8 fact tables. |
| `rpt` | Views for reporting. Power BI reads only these. |
| `etl` | Pipeline control: source table list, watermarks, batch and step logs, error log, cleansing functions. |
| `dq` | Validation rules, rejected rows (raw record as JSON), removed duplicates, and the list of issues injected for testing. |
| `audit` | DDL trigger log of every schema change. |
| `test`, `perf` | Test and performance harnesses and their results. |

## Source model (`src`)

Twenty-five tables. The core of it:

```mermaid
erDiagram
    Region ||--o{ Division : contains
    Division ||--o{ Community : has
    Division ||--o{ Employee : employs
    Division ||--o{ Vendor : "local vendors"
    Employee ||--o{ Employee : manages
    Community ||--o{ CommunityHomeModel : offers
    HomeModel ||--o{ CommunityHomeModel : "offered in"
    CommunityHomeModel ||--o{ Home : "built as"
    CommunityHomeModel ||--o{ HomePriceHistory : priced
    Employee ||--o{ SalesRepresentative : "is a"
    Community ||--o{ SalesRepresentative : "primary community"
    Customer ||--o{ SalesTransaction : signs
    Home ||--o{ SalesTransaction : "sold in"
    SalesRepresentative ||--o{ SalesTransaction : sells
    SalesTransaction ||--o| SalesCancellation : "may have"
    CancellationReason ||--o{ SalesCancellation : explains
    SalesTransaction ||--o{ CustomerPayment : receives
    PaymentType ||--o{ CustomerPayment : types
    SalesTransaction ||--o{ DesignSelection : includes
    DesignOption ||--o{ DesignSelection : selected
    DesignOptionCategory ||--o{ DesignOption : groups
    Home ||--o{ ConstructionMilestone : tracks
    MilestoneType ||--o{ ConstructionMilestone : defines
    Home ||--o{ ConstructionCost : "job cost"
    CostCategory ||--o{ ConstructionCost : categorizes
    Home ||--o{ PurchaseOrder : orders
    Vendor ||--o{ PurchaseOrder : receives
    Home ||--o{ HomeInventory : "status history"
```

A home can have more than one sales contract (a cancelled contract followed by a resale), which is why `Home` and `SalesTransaction` are separate and why the generator's validation checks that a resale is never signed before the earlier contract was cancelled. `HomeInventory` is a status history (one row per status period), which the warehouse turns into month-end snapshots.

Column-level detail for every table is in the [data dictionary](Data_Dictionary.md).

## Star schema (`dw`)

```mermaid
erDiagram
    DimDate ||--o{ FactSales : "contract / close / cancel date"
    DimCustomer ||--o{ FactSales : "SCD2"
    DimEmployee ||--o{ FactSales : "sales rep, SCD2"
    DimCommunity ||--o{ FactSales : "SCD2"
    DimDivision ||--o{ FactSales : ""
    DimHome ||--o{ FactSales : ""
    DimHomeModel ||--o{ FactSales : ""
    DimSaleProfile ||--o{ FactSales : "junk dimension"
    DimCancellationReason ||--o{ FactSales : ""
    DimHome ||--o{ FactConstructionCost : ""
    DimCostCategory ||--o{ FactConstructionCost : ""
    DimHome ||--o{ FactConstructionMilestone : ""
    DimMilestoneType ||--o{ FactConstructionMilestone : ""
    DimVendor ||--o{ FactPurchaseOrder : ""
    DimHome ||--o{ FactPurchaseOrder : ""
    DimHomeModel ||--o{ FactPriceChange : ""
    DimHome ||--o{ FactInventorySnapshot : ""
    DimInventoryStatus ||--o{ FactInventorySnapshot : ""
    DimCustomer ||--o{ FactPayment : ""
    DimPaymentType ||--o{ FactPayment : ""
    DimDesignOption ||--o{ FactDesignSelection : ""
```

(Every fact also has date, division and community keys; the diagram leaves most of those lines out to stay readable. There are 58 foreign keys on the fact tables in total.)

| Fact | Grain | Type |
|---|---|---|
| FactSales | one row per sales contract | accumulating snapshot: updated when the contract closes or cancels |
| FactConstructionCost | one row per home and cost category | budget, committed and actual |
| FactConstructionMilestone | one row per home and milestone | accumulating snapshot: planned vs. actual dates, delay, cause |
| FactPurchaseOrder | one row per PO | transaction |
| FactPriceChange | one row per base-price change for a community/plan | transaction, with previous price from `LAG()` |
| FactInventorySnapshot | one row per home per month-end until it closes | periodic snapshot |
| FactPayment | one row per customer payment | transaction (refunds negative in `SignedAmount`) |
| FactDesignSelection | one row per option selected | transaction |

## Design decisions

**T-SQL stored procedures instead of SSIS.** The laptop has SQL Server 2025 but no SSIS service and no Visual Studio/SSDT, and SQL Agent is stopped. Rather than install more software, the pipeline is a set of stored procedures with one entry point (`etl.usp_RunPipeline`). The pieces map directly to what an SSIS package would have: an extract data flow per table, a lookup/conditional split for rejects, a slowly changing dimension step, and an Execute SQL task for the control tables. An Agent job script is included but was not installed.

**Data generated inside the database.** The first plan was to generate CSV files and `BULK INSERT` them. That needs the SQL Server service account to read files on the user's desktop, which it normally can't. Generating with set-based T-SQL avoided the permission problem and made the whole build a single SSMS run. The generator is seeded (`gen.Config`, seed 20261201), so every build produces the same 246,152 rows.

**Staging is all text.** Values arrive as strings, so a bad date or a `$1,234` amount can be rejected and logged row by row instead of failing the whole insert. The cleansing views standardize what can be fixed (phone formats, state names, casing, currency symbols) and leave unparseable values alone so the type check catches them.

**Metadata-driven loads.** One extract procedure and one ODS load procedure handle all 25 tables, reading columns, keys, foreign keys and unique indexes from the system catalog. Adding a column to a source table needs no ETL change. The trade-off is dynamic SQL, which is harder to read and debug than 25 hand-written procedures would be. When a load fails, the error lands in `etl.ErrorLog` with the `StepRunID` of the step (and so the target table) that failed, and the generated statement can be printed by adding a `PRINT` before the `sp_executesql` call.

**Watermarks with an overlap, committed at the end.** Each table's extract reads `ModifiedDate > (last watermark − 5 minutes)`. The overlap catches a row whose transaction started before the previous extract but committed after it. Re-reading is harmless because the ODS `MERGE` skips rows whose hash hasn't changed. New watermarks are only written when the whole batch succeeds, so a failed batch is simply re-extracted.

**Fact loads read "changed since the last successful batch".** The first version used "changed in this batch". The restart test showed why that's wrong: if a batch fails after the ODS step, the rerun finds the ODS rows already up to date, and the warehouse never gets the change.

**SCD Type 2 for customers, employees and communities.** Customer address and buyer type, employee title/division/manager/primary community, and community lot count, HOA fee and status keep history. Names, emails and phone numbers are Type 1 (corrections, not history). Fact rows look up the version that was valid at the end of the business date of the event, so a sale stays with the sales rep's old division after a transfer. New members get a first version starting 1900-01-01 so older facts still resolve. A filtered unique index on `IsCurrent = 1` makes two current versions impossible.

**Unknown members.** Every dimension has a `-1` row. Facts never have NULL foreign keys; a missing or future date points at `-1`, and the `rpt` views turn those back into NULL for reporting.

**Revenue at closing.** Orders are counted on the contract date, revenue and margin on the closing date, cancellations on the cancellation date. Power BI uses inactive relationships with `USERELATIONSHIP` for the contract and cancellation dates.

**Inventory snapshot rebuilt from the earliest changed month.** A status change dated in the past changes every month-end snapshot after it. The snapshot load deletes and rebuilds from the earliest affected month-end to the latest business date, which in the incremental demo was April to November 2026 (5,008 rows replaced).

**Concurrency guard.** `sp_getapplock` gives one pipeline run at a time. A batch still marked Running when the lock is acquired must belong to a session that died, so it is marked Abandoned.

## Power BI model

The report is saved as a Power BI Project (PBIP: TMDL model and PBIR report files, which diff cleanly in git) and as a `.pbix`. It imports from the `rpt` views; the server and database are Power Query parameters (`Server` = `localhost`, `Database` = `Homebuilding_Analytics`), so pointing it at another instance is one change in *Transform data → Edit parameters*.

- 21 tables (14 dimensions, 7 facts), 46 relationships, 54 measures in display folders. DAX for every measure is in [`09_Power_BI/DAX_Measures.md`](../09_Power_BI/DAX_Measures.md).
- Auto date/time is off and `Date` is marked as the date table.
- Year-over-year measures compare with the same days of the previous year, capped at the data's as-of date (2026-11-30), so 2026 is compared with January–November 2025 rather than all of 2025.
- Inventory measures are semi-additive: they take the last snapshot date in the filter context instead of summing month-ends.
