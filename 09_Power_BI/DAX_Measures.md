# DAX measures

Every measure in the semantic model, with its format string and a one-line definition. The expressions are the same as in the TMDL files under `Homebuilding_Analytics.SemanticModel/definition/tables/`.
Measures live on the fact table they summarize and are grouped in display folders.

## Sales

**Closings** (Sales, format `#,0`) - Contracts closed in the period (closing date).

```dax
Closings =
CALCULATE(COUNTROWS(Sales), Sales[IsClosed] = TRUE())
```

**Revenue** (Sales, format `$#,0`) - Net sales price of closed homes; revenue is recognized at closing.

```dax
Revenue =
CALCULATE(SUM(Sales[NetSalesPrice]), Sales[IsClosed] = TRUE())
```

**Gross Profit** (Sales, format `$#,0`) - Net sales price minus total job cost, closed homes only.

```dax
Gross Profit =
SUM(Sales[GrossProfit])
```

**Gross Margin %** (Sales, format `0.0%`) - Gross profit / revenue.

```dax
Gross Margin % =
DIVIDE([Gross Profit], [Revenue])
```

**Avg Closing Price** (Sales, format `$#,0`) - Average net price of closed homes.

```dax
Avg Closing Price =
DIVIDE([Revenue], [Closings])
```

**Gross Orders** (Orders, format `#,0`) - Contracts signed in the period (contract date).

```dax
Gross Orders =
CALCULATE(COUNTROWS(Sales), USERELATIONSHIP('Date'[DateKey], Sales[ContractDateKey]))
```

**Cancellations** (Orders, format `#,0`) - Contracts cancelled in the period (cancellation date).

```dax
Cancellations =
CALCULATE(COUNTROWS(Sales), Sales[IsCancelled] = TRUE(), USERELATIONSHIP('Date'[DateKey], Sales[CancellationDateKey]))
```

**Net Orders** (Orders, format `#,0`) - Gross orders minus cancellations in the same period.

```dax
Net Orders =
[Gross Orders] - [Cancellations]
```

**Cancellation Rate** (Orders, format `0.0%`) - Cancellations / gross orders.

```dax
Cancellation Rate =
DIVIDE([Cancellations] + 0, [Gross Orders])
```

**Order Value** (Orders, format `$#,0`) - Net price of contracts signed in the period.

```dax
Order Value =
CALCULATE(SUM(Sales[NetSalesPrice]), USERELATIONSHIP('Date'[DateKey], Sales[ContractDateKey]))
```

**Incentive %** (Pricing, format `0.00%`) - Incentives as a share of gross price, by contract date.

```dax
Incentive % =
CALCULATE(DIVIDE(SUM(Sales[IncentiveAmount]), SUM(Sales[GrossSalesPrice])), USERELATIONSHIP('Date'[DateKey], Sales[ContractDateKey]))
```

**Options % of Base** (Pricing, format `0.0%`) - Design options as a share of base price on contracts that did not cancel.

```dax
Options % of Base =
CALCULATE(DIVIDE(SUM(Sales[OptionsRevenue]), SUM(Sales[BasePrice])), Sales[IsCancelled] = FALSE(), USERELATIONSHIP('Date'[DateKey], Sales[ContractDateKey]))
```

**Data As Of Key** (Helpers, format `0`) - Latest contract date in the data (yyyymmdd); caps the backlog as-of date.

```dax
Data As Of Key =
CALCULATE(MAX(Sales[ContractDateKey]), REMOVEFILTERS())
```

**Backlog Units** (Orders, format `#,0`) - Signed contracts not yet closed or cancelled at the end of the period.

```dax
Backlog Units =
VAR AsOf = MIN(MAX('Date'[DateKey]), [Data As Of Key])
RETURN
    CALCULATE(
        COUNTROWS(Sales),
        REMOVEFILTERS('Date'),
        Sales[ContractDateKey] <= AsOf,
        OR(ISBLANK(Sales[CloseDateKey]), Sales[CloseDateKey] > AsOf),
        OR(ISBLANK(Sales[CancellationDateKey]), Sales[CancellationDateKey] > AsOf)
    )
```

**Backlog Value** (Orders, format `$#,0`) - Net price of the backlog at the end of the period.

```dax
Backlog Value =
VAR AsOf = MIN(MAX('Date'[DateKey]), [Data As Of Key])
RETURN
    CALCULATE(
        SUM(Sales[NetSalesPrice]),
        REMOVEFILTERS('Date'),
        Sales[ContractDateKey] <= AsOf,
        OR(ISBLANK(Sales[CloseDateKey]), Sales[CloseDateKey] > AsOf),
        OR(ISBLANK(Sales[CancellationDateKey]), Sales[CancellationDateKey] > AsOf)
    )
```

**Data As Of Date** (Helpers, format `yyyy-mm-dd`) - Latest contract date in the data as a date.

```dax
Data As Of Date =
VAR k = [Data As Of Key] RETURN DATE(INT(k / 10000), MOD(INT(k / 100), 100), MOD(k, 100))
```

**Revenue LY** (Time intelligence, format `$#,0`) - Revenue for the same days last year (capped at the data as-of date).

```dax
Revenue LY =
-- same calendar days last year, capped at the as-of date so a partial year compares fairly
VAR Periods = DATESBETWEEN('Date'[Date], MIN('Date'[Date]), MIN(MAX('Date'[Date]), [Data As Of Date]))
RETURN CALCULATE([Revenue], SAMEPERIODLASTYEAR(Periods))
```

**Revenue YoY %** (Time intelligence, format `0.0%`) - Revenue growth vs. same period last year.

```dax
Revenue YoY % =
DIVIDE([Revenue] - [Revenue LY], [Revenue LY])
```

**Revenue YTD** (Time intelligence, format `$#,0`) - Year-to-date revenue.

```dax
Revenue YTD =
TOTALYTD([Revenue], 'Date'[Date])
```

**Net Orders LY** (Time intelligence, format `#,0`) - Net orders for the same days last year (capped at the data as-of date).

```dax
Net Orders LY =
VAR Periods = DATESBETWEEN('Date'[Date], MIN('Date'[Date]), MIN(MAX('Date'[Date]), [Data As Of Date]))
RETURN CALCULATE([Net Orders], SAMEPERIODLASTYEAR(Periods))
```

**Net Orders YoY %** (Time intelligence, format `0.0%`) - Net order growth vs. same period last year.

```dax
Net Orders YoY % =
DIVIDE([Net Orders] - [Net Orders LY], [Net Orders LY])
```

**Closings LY** (Time intelligence, format `#,0`) - Closings for the same days last year (capped at the data as-of date).

```dax
Closings LY =
VAR Periods = DATESBETWEEN('Date'[Date], MIN('Date'[Date]), MIN(MAX('Date'[Date]), [Data As Of Date]))
RETURN CALCULATE([Closings], SAMEPERIODLASTYEAR(Periods))
```

**Closings YoY %** (Time intelligence, format `0.0%`) - Closings growth vs. the same days last year.

```dax
Closings YoY % =
DIVIDE([Closings] - [Closings LY], [Closings LY])
```

**Avg Days to Close** (Sales, format `#,0`) - Average days from contract to closing.

```dax
Avg Days to Close =
CALCULATE(AVERAGE(Sales[DaysToClose]), Sales[IsClosed] = TRUE())
```

**Closed Sq Ft** (Helpers, format `#,0`) - Square feet of closed homes.

```dax
Closed Sq Ft =
CALCULATE(SUMX(Sales, RELATED('Home Model'[SquareFeet])), Sales[IsClosed] = TRUE())
```

**Revenue per Sq Ft** (Pricing, format `$#,0.00`) - Revenue / square feet closed.

```dax
Revenue per Sq Ft =
DIVIDE([Revenue], [Closed Sq Ft])
```

**Cost per Sq Ft** (Pricing, format `$#,0.00`) - Job cost / square feet closed.

```dax
Cost per Sq Ft =
DIVIDE(SUM(Sales[HomeCost]), [Closed Sq Ft])
```

## Construction Cost

**Budget** (Construction, format `$#,0`) - Budgeted job cost.

```dax
Budget =
SUM('Construction Cost'[BudgetAmount])
```

**Actual Cost** (Construction, format `$#,0`) - Actual job cost posted.

```dax
Actual Cost =
SUM('Construction Cost'[ActualAmount])
```

**Cost Variance** (Construction, format `$#,0`) - Actual minus budget on final cost lines.

```dax
Cost Variance =
SUM('Construction Cost'[VarianceAmount])
```

**Cost Variance %** (Construction, format `0.00%`) - Variance / budget on final cost lines.

```dax
Cost Variance % =
DIVIDE([Cost Variance], CALCULATE([Budget], 'Construction Cost'[CostStatus] = "Final"))
```

## Purchase Orders

**PO Spend** (Purchasing, format `$#,0`) - Purchase order dollars.

```dax
PO Spend =
SUM('Purchase Orders'[POAmount])
```

**Variance PO Spend** (Purchasing, format `$#,0`) - Dollars on variance (extra) POs.

```dax
Variance PO Spend =
CALCULATE([PO Spend], 'Purchase Orders'[IsVariancePO] = TRUE())
```

**Variance % of Original** (Purchasing, format `0.00%`) - Variance PO dollars / original PO dollars.

```dax
Variance % of Original =
DIVIDE([Variance PO Spend], CALCULATE([PO Spend], 'Purchase Orders'[IsVariancePO] = FALSE()))
```

**PO On-Time %** (Purchasing, format `0.0%`) - Completed POs finished on or before the scheduled date.

```dax
PO On-Time % =
DIVIDE(CALCULATE(COUNTROWS('Purchase Orders'), 'Purchase Orders'[IsOnTime] = TRUE()), CALCULATE(COUNTROWS('Purchase Orders'), NOT ISBLANK('Purchase Orders'[IsOnTime])))
```

**Avg Days Late** (Purchasing, format `0.0`) - Average actual minus scheduled completion (days).

```dax
Avg Days Late =
AVERAGE('Purchase Orders'[CompletionDaysLate])
```

## Milestones

**Milestones Completed** (Construction, format `#,0`) - Milestones reached.

```dax
Milestones Completed =
CALCULATE(COUNTROWS(Milestones), Milestones[IsCompleted] = TRUE())
```

**Avg Delay Days** (Construction, format `0.0`) - Average cumulative slip vs. plan at completed milestones.

```dax
Avg Delay Days =
CALCULATE(AVERAGE(Milestones[DelayDays]), Milestones[IsCompleted] = TRUE())
```

**Late Milestone %** (Construction, format `0.0%`) - Completed milestones reached after the planned date.

```dax
Late Milestone % =
DIVIDE(CALCULATE(COUNTROWS(Milestones), Milestones[IsLate] = TRUE()), [Milestones Completed])
```

**New Delays** (Construction, format `#,0`) - Milestones where a new delay cause was logged.

```dax
New Delays =
CALCULATE(COUNTROWS(Milestones), KEEPFILTERS(NOT ISBLANK(Milestones[DelayReason])))
```

**Avg Build Days** (Construction, format `0.0`) - Start-to-completion days, for homes completed in the period.

```dax
Avg Build Days =
AVERAGEX(
    FILTER(Milestones, Milestones[IsCompleted] = TRUE() && RELATED('Milestone Type'[SequenceNumber]) = 80),
    RELATED(Home[BuildDays])
)
```

## Inventory Snapshot

**Homes in Inventory** (Inventory, format `#,0`) - Homes not yet closed at the last month-end in the period (semi-additive).

```dax
Homes in Inventory =
VAR LastSnap = MAX('Inventory Snapshot'[SnapshotDateKey])
RETURN CALCULATE(SUM('Inventory Snapshot'[HomeCount]), 'Inventory Snapshot'[SnapshotDateKey] = LastSnap)
```

**Unsold Homes** (Inventory, format `#,0`) - Lots and spec homes without a buyer at the last month-end.

```dax
Unsold Homes =
VAR LastSnap = MAX('Inventory Snapshot'[SnapshotDateKey])
RETURN CALCULATE(SUM('Inventory Snapshot'[HomeCount]), 'Inventory Snapshot'[SnapshotDateKey] = LastSnap, 'Inventory Snapshot'[IsUnsold] = TRUE())
```

**Unsold Started Homes** (Inventory, format `#,0`) - Spec homes under construction or completed without a buyer.

```dax
Unsold Started Homes =
VAR LastSnap = MAX('Inventory Snapshot'[SnapshotDateKey])
RETURN CALCULATE(SUM('Inventory Snapshot'[HomeCount]), 'Inventory Snapshot'[SnapshotDateKey] = LastSnap,
    'Inventory Status'[InventoryStatus] IN {"Spec - Under Construction", "Spec - Completed"})
```

**Completed Unsold Specs** (Inventory, format `#,0`) - Finished spec homes without a buyer.

```dax
Completed Unsold Specs =
VAR LastSnap = MAX('Inventory Snapshot'[SnapshotDateKey])
RETURN CALCULATE(SUM('Inventory Snapshot'[HomeCount]), 'Inventory Snapshot'[SnapshotDateKey] = LastSnap, 'Inventory Snapshot'[IsCompletedUnsold] = TRUE())
```

**Aged Specs 90+ Days** (Inventory, format `#,0`) - Completed unsold specs finished more than 90 days earlier.

```dax
Aged Specs 90+ Days =
VAR LastSnap = MAX('Inventory Snapshot'[SnapshotDateKey])
RETURN CALCULATE(SUM('Inventory Snapshot'[HomeCount]), 'Inventory Snapshot'[SnapshotDateKey] = LastSnap,
    'Inventory Snapshot'[IsCompletedUnsold] = TRUE(), 'Inventory Snapshot'[DaysSinceCompletion] > 90)
```

**Months of Supply** (Inventory, format `0.0`) - Unsold started homes / average monthly net orders over the last 3 months.

```dax
Months of Supply =
VAR LastSnap = MAX('Inventory Snapshot'[SnapshotDateKey])
VAR SnapDate = DATE(INT(LastSnap / 10000), MOD(INT(LastSnap / 100), 100), MOD(LastSnap, 100))
VAR NetOrders3M = CALCULATE([Net Orders], DATESINPERIOD('Date'[Date], SnapDate, -3, MONTH))
RETURN DIVIDE([Unsold Started Homes], NetOrders3M / 3)
```

## Payments

**Cash Received** (Payments, format `$#,0`) - Completed payments, refunds netted out.

```dax
Cash Received =
CALCULATE(SUM(Payments[SignedAmount]), Payments[PaymentStatus] = "Completed")
```

**Scheduled Receivables** (Payments, format `$#,0`) - Payments scheduled but not yet due/received.

```dax
Scheduled Receivables =
CALCULATE(SUM(Payments[Amount]), Payments[PaymentStatus] = "Scheduled", REMOVEFILTERS('Date'))
```

**Overdue Amount** (Payments, format `$#,0`) - Payments past due and not received.

```dax
Overdue Amount =
CALCULATE(SUM(Payments[Amount]), Payments[PaymentStatus] = "Overdue", REMOVEFILTERS('Date'))
```

## Price Changes

**Price Change Count** (Pricing, format `#,0`) - Base-price changes (excluding initial prices).

```dax
Price Change Count =
CALCULATE(COUNTROWS('Price Changes'), 'Price Changes'[IsInitialPrice] = FALSE())
```

**Price Increases** (Pricing, format `#,0`) - Base-price increases.

```dax
Price Increases =
CALCULATE(COUNTROWS('Price Changes'), 'Price Changes'[PriceChangeAmount] > 0)
```

**Price Reductions** (Pricing, format `#,0`) - Base-price reductions.

```dax
Price Reductions =
CALCULATE(COUNTROWS('Price Changes'), 'Price Changes'[PriceChangeAmount] < 0)
```

**Avg Price Change %** (Pricing, format `0.00%`) - Average size of a base-price change.

```dax
Avg Price Change % =
CALCULATE(AVERAGE('Price Changes'[PriceChangePct]), 'Price Changes'[IsInitialPrice] = FALSE())
```
