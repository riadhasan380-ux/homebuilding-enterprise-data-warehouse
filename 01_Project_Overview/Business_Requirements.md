# Business requirements

## The company (fictional)

A homebuilder operating in 20 divisions across five regions (Texas, Southeast, Florida, Mountain West, Midwest & Plains). Each division runs several communities, each community offers a set of floor plans, and homes are sold either before construction starts (presale), while being built or after completion (spec), or as model homes at the end of a community. Construction is done by trade vendors under purchase orders, with job costs tracked against budget by cost category.

All names, addresses, people and numbers are generated. Nothing comes from a real company.

## The problem

The operational system answers "what is the status of this home or this contract" well, but not "how are we doing". Division presidents, sales, construction and purchasing each pull their own extracts and the numbers don't agree, mainly because they count different things on different dates (an order on the contract date, revenue on the closing date, a cancellation when it happens). History is also lost: when a sales rep transfers or a buyer moves, the operational record is overwritten.

## What the project has to deliver

1. **One copy of the data with agreed definitions.** Orders by contract date, revenue and margin at closing, cancellations by cancellation date, backlog as signed but not closed or cancelled.
2. **History.** Changes to customers, employees and communities kept as SCD Type 2, so results stay with the division, community and rep as they were at the time of the sale.
3. **A repeatable load.** Full and incremental loads that can be rerun safely, recover from a failure without manual cleanup, and leave a log of what happened.
4. **Data quality.** Bad records rejected with a reason, duplicates removed, formats standardized, and the source and warehouse reconciled.
5. **Answers to the questions below**, in SQL and in a dashboard.

## Questions by area

| Area | Questions |
|---|---|
| Sales | How are orders, cancellations, closings, revenue and margin trending? Is there a selling season? Which communities and reps lead? What's in backlog and when will it close? |
| Pricing | How have base prices and incentives moved? Do spec homes that sit longer cost more to sell? How much do options and lot premiums add? |
| Cancellations | Who cancels, why, and how soon after signing? How much of the deposit is kept? |
| Margin and cost | Why do divisions and plans differ in margin? Where do costs run over budget? Why are variance POs issued? |
| Construction | How long do builds take? Where do schedules slip, and why? |
| Vendors | Who are the biggest vendors, which are late or over budget, where is spend concentrated, and who is working with expired insurance? |
| Inventory | How many unsold homes are there, how old are they, and how many months of supply does each division have? |
| Customers | How is the buyer mix changing? Which lead sources produce contracts that close? |

The 46 questions answered are listed in [`13_Documentation/Business_Insights_Report.md`](../13_Documentation/Business_Insights_Report.md).

## Scope

In scope: source system design, fictional data generation, staging, ODS, star schema, ETL with logging and data quality, reporting views, SQL analysis, a Power BI report, and tests.

Out of scope: real data, security roles and row-level security, a production scheduler, cloud deployment, and source systems other than the one modeled here (accounting, CRM, scheduling software).

## Definitions

| Term | Definition |
|---|---|
| Gross order | A signed sales contract, counted on the contract date. |
| Cancellation | A contract cancelled, counted on the cancellation date. |
| Net order | Gross orders minus cancellations in the same period. |
| Closing | A contract that closed (title transferred), counted on the closing date. |
| Revenue | Net sales price of closed contracts (gross price − incentives), recognized at closing. |
| Gross margin | (Revenue − total job cost) / revenue, closed homes only. |
| Backlog | Contracts signed but not closed or cancelled at a point in time. |
| Spec home | A home started without a buyer. |
| Months of supply | Unsold started homes divided by average monthly net orders over the last three months. |
| Variance PO | A purchase order issued on top of the original PO for the same work (scope change, price increase, rework, design change, weather). |
