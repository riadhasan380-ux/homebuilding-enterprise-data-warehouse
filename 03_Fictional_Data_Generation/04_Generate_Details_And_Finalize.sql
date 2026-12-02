/* =============================================================================
   Script  : 03_Fictional_Data_Generation/04_Generate_Details_And_Finalize.sql
   Purpose : Detail-level source data and final consistency pass.
               gen.usp_Gen09_DesignSelections   buyer/builder options, then contract options and incentives
               gen.usp_Gen10_CostsAndPOs        job-cost budgets vs. actuals, original and variance POs
               gen.usp_Gen11_Payments           deposits, closing funds, refunds; cancellation refund amounts
               gen.usp_Gen12_Inventory          inventory status history (incl. price reductions on aging specs)
               gen.usp_Gen13_Finalize           community status, current list prices, rep attrition, ModifiedDate
               gen.usp_GenerateAll              runs every step in order
   ============================================================================= */
USE Homebuilding_Analytics;
GO
SET NOCOUNT ON;
GO

/* ============================================================================
   Gen09 - design selections
   Buyers of presale homes visit the design studio 2-6 weeks after signing.
   Spec buyers who sign before drywall can still add a couple of finish items.
   The builder picks options for spec and model homes (models are loaded up).
   ============================================================================ */
CREATE OR ALTER PROCEDURE gen.usp_Gen09_DesignSelections
    @Seed int
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @t0 datetime2(3) = SYSDATETIME(),
            @End date = (SELECT CAST(ConfigValue AS date) FROM gen.Config WHERE ConfigKey = 'DataEndDate');

    -- cumulative popularity weights for weighted sampling
    SELECT o.OptionID, dc.CategoryCode, o.UnitOfMeasure, o.StandardPrice, o.StandardCost, o.IsStructural, w.Weight,
           SUM(w.Weight) OVER (ORDER BY o.OptionID ROWS UNBOUNDED PRECEDING) - w.Weight AS CumLow,
           SUM(w.Weight) OVER (ORDER BY o.OptionID ROWS UNBOUNDED PRECEDING)            AS CumHigh,
           SUM(w.Weight) OVER () AS TotalWeight
    INTO #opt
    FROM src.DesignOption o
    JOIN gen.OptionWeight w ON w.OptionID = o.OptionID
    JOIN src.DesignOptionCategory dc ON dc.OptionCategoryID = o.OptionCategoryID;

    -- spec buyers after the fact can only pick from finish-type categories
    SELECT o.OptionID, o.Weight,
           SUM(o.Weight) OVER (ORDER BY o.OptionID ROWS UNBOUNDED PRECEDING) - o.Weight AS CumLow,
           SUM(o.Weight) OVER (ORDER BY o.OptionID ROWS UNBOUNDED PRECEDING)            AS CumHigh,
           SUM(o.Weight) OVER () AS TotalWeight
    INTO #optLate
    FROM #opt o WHERE o.CategoryCode IN ('APP','TEC','ELE','OUT');

    /* Selection "requests": who is choosing, when, and how many options */
    SELECT k.SalesID, k.HomeID, CAST('Buyer' AS varchar(7)) AS SelectedBy, k.SaleType,
           DATEADD(DAY, 14 + CAST(r.U1 * 30 AS int), k.ContractDate) AS ApptDate,
           CASE WHEN k.SaleType = 'Presale'
                THEN CAST(ROUND((sp.BuyerOptionsMin + r.U2 * (sp.BuyerOptionsMax - sp.BuyerOptionsMin)) * k.RepSkill, 0) AS int)
                ELSE CAST(FLOOR(r.U2 * 3) AS int) END AS NumOptions,
           k.CancelDate, h.ProjectedCompletion
    INTO #req
    FROM gen.wrk_Contract k
    JOIN gen.wrk_Home h ON h.HomeID = k.HomeID
    JOIN gen.SeriesProfile sp ON sp.Series = h.Series
    LEFT JOIN gen.wrk_Milestone dw ON dw.HomeID = k.HomeID AND dw.MilestoneTypeID = 6
    CROSS APPLY gen.tvf_Rand8(@Seed, 9001, k.SalesID) r
    WHERE k.SaleType = 'Presale'
       OR (k.SaleType = 'Spec' AND dw.ProjectedDate > DATEADD(DAY, 21, k.ContractDate));

    INSERT #req (SalesID, HomeID, SelectedBy, SaleType, ApptDate, NumOptions, CancelDate, ProjectedCompletion)
    SELECT NULL, h.HomeID, 'Builder', CASE WHEN h.IsModel = 1 THEN 'Model' ELSE 'Spec' END,
           DATEADD(DAY, -10, h.ActualStart),
           CASE WHEN h.IsModel = 1 THEN 12 + CAST(r.U1 * 7 AS int) ELSE 3 + CAST(r.U1 * 3 AS int) END,
           NULL, h.ProjectedCompletion
    FROM gen.wrk_Home h
    CROSS APPLY gen.tvf_Rand8(@Seed, 9002, h.HomeID) r
    WHERE (h.IsSpec = 1 OR h.IsModel = 1) AND h.ActualStart IS NOT NULL;

    -- drop requests that never happened by the snapshot date or happened after a cancellation
    DELETE FROM #req WHERE ApptDate > @End OR (CancelDate IS NOT NULL AND ApptDate >= CancelDate) OR NumOptions <= 0;

    /* Weighted sampling without replacement: draw 2x candidates, keep the first
       distinct options up to NumOptions. */
    WITH draws AS (
        SELECT q.SalesID, q.HomeID, q.SelectedBy, q.SaleType, q.ApptDate, q.NumOptions, q.CancelDate, q.ProjectedCompletion,
               d.n AS DrawNo,
               gen.fn_Rand(@Seed, 9003, CAST(ISNULL(q.SalesID, 0) AS bigint) * 100000000 + CAST(q.HomeID AS bigint) * 1000
                                        + d.n * 10 + CASE q.SelectedBy WHEN 'Buyer' THEN 1 ELSE 2 END) AS u
        FROM #req q
        JOIN (SELECT n FROM gen.Numbers WHERE n BETWEEN 1 AND 40) d ON d.n <= q.NumOptions * 2
    ), mapped AS (
        SELECT dr.*, COALESCE(ol.OptionID, oa.OptionID) AS OptionID
        FROM draws dr
        OUTER APPLY (SELECT TOP (1) x.OptionID FROM #optLate x
                     WHERE dr.SaleType = 'Spec' AND dr.SelectedBy = 'Buyer' AND dr.u * x.TotalWeight < x.CumHigh
                     ORDER BY x.CumHigh) ol
        OUTER APPLY (SELECT TOP (1) x.OptionID FROM #opt x
                     WHERE NOT (dr.SaleType = 'Spec' AND dr.SelectedBy = 'Buyer')
                       AND NOT (dr.SaleType = 'Spec' AND dr.SelectedBy = 'Builder' AND x.IsStructural = 1)
                       AND dr.u * x.TotalWeight < x.CumHigh
                     ORDER BY x.CumHigh) oa
    ), distinctPick AS (
        SELECT m.*, ROW_NUMBER() OVER (PARTITION BY m.HomeID, m.SelectedBy, m.SalesID, m.OptionID ORDER BY m.DrawNo) AS DupRank
        FROM mapped m WHERE m.OptionID IS NOT NULL
    ), ranked AS (
        SELECT p.*, ROW_NUMBER() OVER (PARTITION BY p.HomeID, p.SelectedBy, p.SalesID ORDER BY p.DrawNo) AS PickNo
        FROM distinctPick p WHERE p.DupRank = 1
    )
    SELECT r.SalesID, r.HomeID, r.SelectedBy, r.OptionID, r.ApptDate, r.CancelDate, r.ProjectedCompletion,
           rr.U1 AS rCO, rr.U2 AS rCODays, rr.U3 AS rQty
    INTO #pick
    FROM ranked r
    CROSS APPLY gen.tvf_Rand8(@Seed, 9004, CAST(r.HomeID AS bigint) * 1000 + r.OptionID + CASE r.SelectedBy WHEN 'Buyer' THEN 0 ELSE 500 END) rr
    WHERE r.PickNo <= r.NumOptions;

    /* Change orders: ~9% of buyer picks are added 3-10 weeks after the appointment */
    SELECT p.*,
           CASE WHEN p.SelectedBy = 'Buyer' AND p.rCO < 0.09
                     AND DATEADD(DAY, 20 + CAST(p.rCODays * 55 AS int), p.ApptDate) <= @End
                     AND DATEADD(DAY, 20 + CAST(p.rCODays * 55 AS int), p.ApptDate) < DATEADD(DAY, -30, p.ProjectedCompletion)
                     AND (p.CancelDate IS NULL OR DATEADD(DAY, 20 + CAST(p.rCODays * 55 AS int), p.ApptDate) < p.CancelDate)
                THEN 1 ELSE 0 END AS IsChangeOrder
    INTO #pick2 FROM #pick p;

    INSERT src.DesignSelection (SelectionID, HomeID, SalesID, OptionID, SelectionDate, Quantity, UnitPrice, UnitCost,
                                SelectedBy, IsChangeOrder, CreatedDate, ModifiedDate)
    SELECT ROW_NUMBER() OVER (ORDER BY x.SelectionDate, x.HomeID, x.OptionID, x.SelectedBy),
           x.HomeID, x.SalesID, x.OptionID, x.SelectionDate, x.Quantity, x.UnitPrice, x.UnitCost, x.SelectedBy, x.IsChangeOrder,
           DATEADD(MINUTE, 660 + x.OptionID, CAST(x.SelectionDate AS datetime2(3))),
           DATEADD(MINUTE, 660 + x.OptionID, CAST(x.SelectionDate AS datetime2(3)))
    FROM (
        SELECT p.HomeID, p.SalesID, p.OptionID, p.SelectedBy, p.IsChangeOrder,
               CASE WHEN p.IsChangeOrder = 1 THEN DATEADD(DAY, 20 + CAST(p.rCODays * 55 AS int), p.ApptDate) ELSE p.ApptDate END AS SelectionDate,
               CAST(CASE WHEN o.UnitOfMeasure = 'Each' THEN 2 + FLOOR(p.rQty * 9) ELSE 1 END AS smallint) AS Quantity,
               -- option prices follow the market (80% of the home price index) and the region (40% of its index)
               CAST(ROUND(o.StandardPrice * (1 + (mm.PriceIndex - 1) * 0.8) * sp.OptionPriceFactor
                          * (1 + (dp.PriceIndex - 1) * 0.4) / 5.0, 0) * 5 AS decimal(10,2)) AS UnitPrice,
               CAST(ROUND(o.StandardCost * mm.CostIndex * sp.OptionPriceFactor * (1 + (dp.CostIndex - 1) * 0.5), 2) AS decimal(10,2)) AS UnitCost
        FROM #pick2 p
        JOIN #opt o ON o.OptionID = p.OptionID
        JOIN gen.wrk_Home h ON h.HomeID = p.HomeID
        JOIN gen.SeriesProfile sp ON sp.Series = h.Series
        JOIN gen.DivisionProfile dp ON dp.DivisionID = h.DivisionID
        JOIN gen.MarketMonth mm ON mm.MonthStart = DATEFROMPARTS(YEAR(p.ApptDate), MONTH(p.ApptDate), 1)
    ) x;

    /* Contract options amount: buyer selections + (for spec/model sales) the builder's options */
    UPDATE s
    SET OptionsAmount = ISNULL(b.Amt, 0) + CASE WHEN s.SaleType IN ('Spec','Model') THEN ISNULL(bl.Amt, 0) ELSE 0 END,
        ModifiedDate  = s.ModifiedDate                     -- keep the generator's timestamp (bypasses the stamping trigger)
    FROM src.SalesTransaction s
    OUTER APPLY (SELECT SUM(ds.ExtendedPrice) AS Amt FROM src.DesignSelection ds WHERE ds.SalesID = s.SalesID) b
    OUTER APPLY (SELECT SUM(ds.ExtendedPrice) AS Amt FROM src.DesignSelection ds
                 WHERE ds.HomeID = s.HomeID AND ds.SelectedBy = 'Builder' AND ds.SelectionDate <= s.ContractDate) bl;

    /* Incentives: market-driven (heavy in 2023 rate-buydown era), larger on aged
       completed specs and model homes, smaller for stronger sales reps. */
    UPDATE s
    SET IncentiveAmount = CAST(ROUND(CASE WHEN p.Pct > 0.12 THEN 0.12 ELSE p.Pct END
                                     * (s.BasePrice + s.LotPremium + s.OptionsAmount), -2) AS decimal(12,2)),
        ModifiedDate = s.ModifiedDate
    FROM src.SalesTransaction s
    JOIN gen.wrk_Contract k ON k.SalesID = s.SalesID
    JOIN gen.wrk_Home h ON h.HomeID = s.HomeID
    JOIN gen.MarketMonth mm ON mm.MonthStart = DATEFROMPARTS(YEAR(s.ContractDate), MONTH(s.ContractDate), 1)
    CROSS APPLY gen.tvf_Rand8(@Seed, 9005, s.SalesID) r
    CROSS APPLY (SELECT CASE WHEN mm.IncentivePct < 0.015 AND r.U1 < 0.30 THEN 0
                             ELSE mm.IncentivePct / k.RepSkill
                                  * CASE s.SaleType WHEN 'Presale' THEN 0.9 WHEN 'Spec' THEN 1.15 ELSE 1.8 END
                                  * CASE WHEN s.SaleType = 'Spec' AND h.ProjectedCompletion < s.ContractDate
                                         THEN 1 + CASE WHEN DATEDIFF(DAY, h.ProjectedCompletion, s.ContractDate) / 120.0 > 1.5 THEN 1.5
                                                       ELSE DATEDIFF(DAY, h.ProjectedCompletion, s.ContractDate) / 120.0 END
                                         ELSE 1 END
                                  * (0.4 + 1.2 * r.U2) END AS Pct) p;

    INSERT gen.GenerationLog (StepName, TargetTable, RowsAffected, StartedAt)
    VALUES ('Gen09_DesignSelections', 'src.DesignSelection', (SELECT COUNT(*) FROM src.DesignSelection), @t0);
END;
GO

/* ============================================================================
   Gen10 - job costs and purchase orders
   Budget is set when the home starts (cost index at start). Actual cost is
   posted when the related milestone is reached and moves with the cost index
   between start and completion (framing is lumber-heavy, so it reacts more),
   plus vendor pricing and occasional rework/scope events. Overruns become
   variance POs, the way most builders track them.
   ============================================================================ */
CREATE OR ALTER PROCEDURE gen.usp_Gen10_CostsAndPOs
    @Seed int
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @t0 datetime2(3) = SYSDATETIME(),
            @End date = (SELECT CAST(ConfigValue AS date) FROM gen.Config WHERE ConfigKey = 'DataEndDate');

    -- cost category -> milestone window (start milestone 0 = construction start)
    DECLARE @map TABLE (CostCategoryID tinyint PRIMARY KEY, StartMilestone tinyint, EndMilestone tinyint, Share float, Elasticity float);
    INSERT @map VALUES (3,0,2,0.16,0.5), (4,2,3,0.21,1.3), (5,3,4,0.17,0.5), (6,4,5,0.21,0.5), (7,5,7,0.25,0.5), (8,6,8,0,0.5);

    SELECT h.HomeID, h.DivisionID, h.CommunityType, h.Series, h.SquareFeet, h.LotPremium, h.ReleaseDate, h.ActualStart,
           h.PlannedStart, h.ProjectedCompletion, dp.LotCostBase, dp.PermitCostBase, dp.CostIndex AS DivCostIndex,
           sp.CostPerSqFt, ms.CostIndex AS StartCostIndex, mr.PriceIndex AS ReleasePriceIndex
    INTO #h
    FROM gen.wrk_Home h
    JOIN gen.DivisionProfile dp ON dp.DivisionID = h.DivisionID
    JOIN gen.SeriesProfile sp ON sp.Series = h.Series
    JOIN gen.MarketMonth ms ON ms.MonthStart = DATEFROMPARTS(YEAR(h.ActualStart), MONTH(h.ActualStart), 1)
    JOIN gen.MarketMonth mr ON mr.MonthStart = DATEFROMPARTS(YEAR(h.ReleaseDate), MONTH(h.ReleaseDate), 1)
    WHERE h.ActualStart <= @End;

    CREATE TABLE #cost (HomeID int, CostCategoryID tinyint, BudgetAmount decimal(12,2), ActualFull decimal(12,2),
                        CostStatus varchar(12), ActualAmount decimal(12,2) NULL, LastPostedDate date NULL,
                        VarianceReason varchar(30) NULL, MilestoneDate date NULL, ScheduledStart date NULL,
                        ScheduledEnd date NULL, StartMilestoneDate date NULL);

    -- land (known at start) and permits (paid when the permit is issued)
    INSERT #cost (HomeID, CostCategoryID, BudgetAmount, ActualFull, CostStatus, ActualAmount, LastPostedDate)
    SELECT h.HomeID, 1, x.Land, x.Land, 'Final', x.Land, h.ActualStart
    FROM #h h
    CROSS APPLY (SELECT CAST(ROUND(h.LotCostBase * 1.15 * (1 + 0.6 * (h.ReleasePriceIndex - 1))
                                   * CASE h.CommunityType WHEN 'Townhome' THEN 0.45 WHEN 'Active Adult' THEN 0.90
                                                          WHEN 'Luxury Estates' THEN 1.80 ELSE 1.0 END
                                   + h.LotPremium * 0.35, -2) AS decimal(12,2)) AS Land) x;

    INSERT #cost (HomeID, CostCategoryID, BudgetAmount, ActualFull, CostStatus, ActualAmount, LastPostedDate)
    SELECT h.HomeID, 2, x.Budget, x.Actual, 'Final', x.Actual, pm.ProjectedDate
    FROM #h h
    JOIN gen.wrk_Milestone pm ON pm.HomeID = h.HomeID AND pm.MilestoneTypeID = 1
    CROSS APPLY (SELECT CAST(ROUND(h.PermitCostBase * CASE h.CommunityType WHEN 'Townhome' THEN 0.70 WHEN 'Active Adult' THEN 0.90
                                                                           WHEN 'Luxury Estates' THEN 1.60 ELSE 1.0 END
                                   * (1 + 0.5 * (h.StartCostIndex - 1)), -2) AS decimal(12,2)) AS Budget) b
    CROSS APPLY (SELECT CAST(ROUND(b.Budget * (1 + 0.01 + 0.03 * gen.fn_RandNormal(@Seed, 10001, h.HomeID)), 2) AS decimal(12,2)) AS Actual,
                        b.Budget) x;

    -- vertical construction (vendor-performed categories 3-7) and options (8)
    WITH base AS (
        SELECT h.HomeID, m.CostCategoryID, m.Elasticity,
               CASE WHEN m.CostCategoryID = 8 THEN opt.OptCost
                    ELSE h.SquareFeet * h.CostPerSqFt * h.DivCostIndex * h.StartCostIndex * m.Share
                         * (0.97 + 0.06 * gen.fn_Rand(@Seed, 10002, CAST(h.HomeID AS bigint) * 10 + m.CostCategoryID)) END AS Budget,
               em.ProjectedDate AS EndDate, em.PlannedDate AS SchedEnd,
               CASE WHEN m.StartMilestone = 0 THEN h.ActualStart ELSE sm.ProjectedDate END AS StartActual,
               CASE WHEN m.StartMilestone = 0 THEN h.PlannedStart ELSE sm.PlannedDate END AS SchedStart,
               h.StartCostIndex, vp.CostFactor, vp.Reliability, em.DelayReason
        FROM #h h
        CROSS JOIN @map m
        JOIN gen.wrk_Milestone em ON em.HomeID = h.HomeID AND em.MilestoneTypeID = m.EndMilestone
        LEFT JOIN gen.wrk_Milestone sm ON sm.HomeID = h.HomeID AND sm.MilestoneTypeID = m.StartMilestone
        JOIN gen.wrk_HomeVendor hv ON hv.HomeID = h.HomeID AND hv.CostCategoryID = m.CostCategoryID
        JOIN gen.wrk_VendorProfile vp ON vp.VendorID = hv.VendorID
        OUTER APPLY (SELECT SUM(ds.ExtendedCost) AS OptCost FROM src.DesignSelection ds WHERE ds.HomeID = h.HomeID) opt
    ), calc AS (
        SELECT b.*, r.U1, r.U2, r.U3, r.U4,
               CASE WHEN r.U1 < 0.05 + (1 - b.Reliability) * 0.30 THEN 0.03 + 0.09 * r.U2 ELSE 0 END AS EventPct,
               POWER(ce.CostIndex / b.StartCostIndex, b.Elasticity) AS DriftFactor
        FROM base b
        CROSS APPLY gen.tvf_Rand8(@Seed, 10003, CAST(b.HomeID AS bigint) * 10 + b.CostCategoryID) r
        CROSS APPLY (SELECT TOP (1) x.CostIndex FROM gen.MarketMonth x WHERE x.MonthStart <= b.EndDate ORDER BY x.MonthStart DESC) ce
        WHERE b.Budget > 0
    )
    INSERT #cost (HomeID, CostCategoryID, BudgetAmount, ActualFull, CostStatus, ActualAmount, LastPostedDate, VarianceReason,
                  MilestoneDate, ScheduledStart, ScheduledEnd, StartMilestoneDate)
    SELECT c.HomeID, c.CostCategoryID, CAST(ROUND(c.Budget, 2) AS decimal(12,2)), a.ActualFull,
           s.CostStatus,
           CASE s.CostStatus WHEN 'Final' THEN a.ActualFull
                             WHEN 'In Progress' THEN CAST(ROUND(a.ActualFull * (0.35 + 0.4 * c.U4), 2) AS decimal(12,2)) END,
           CASE s.CostStatus WHEN 'Final' THEN c.EndDate
                             WHEN 'In Progress' THEN CASE WHEN DATEADD(DAY, -CAST(c.U3 * 20 AS int), @End) < c.StartActual THEN c.StartActual
                                                          ELSE DATEADD(DAY, -CAST(c.U3 * 20 AS int), @End) END END,
           CASE WHEN c.EventPct > 0 THEN CASE WHEN c.DelayReason = 'Weather' THEN 'Weather Damage'
                                              WHEN c.CostCategoryID = 8 THEN 'Design Change'
                                              WHEN c.U3 < 0.5 THEN 'Rework' ELSE 'Scope Change' END
                WHEN c.DriftFactor > 1.02 THEN 'Material Price Increase'
                ELSE 'Scope Change' END,
           c.EndDate, c.SchedStart, c.SchedEnd, c.StartActual
    FROM calc c
    CROSS APPLY (SELECT CAST(ROUND(c.Budget * c.DriftFactor * c.CostFactor * (1 + c.EventPct)
                                   * (1 + 0.015 * gen.fn_RandNormal(@Seed, 10004, CAST(c.HomeID AS bigint) * 10 + c.CostCategoryID))
, 2) AS decimal(12,2)) AS ActualFull) a
    CROSS APPLY (SELECT CASE WHEN c.EndDate <= @End THEN 'Final'
                             WHEN c.StartActual <= @End THEN 'In Progress'
                             ELSE 'Budgeted' END AS CostStatus) s;

    INSERT src.ConstructionCost (ConstructionCostID, HomeID, CostCategoryID, BudgetAmount, ActualAmount, CostStatus, LastPostedDate,
                                 CreatedDate, ModifiedDate)
    SELECT ROW_NUMBER() OVER (ORDER BY c.HomeID, c.CostCategoryID), c.HomeID, c.CostCategoryID, c.BudgetAmount, c.ActualAmount,
           c.CostStatus, c.LastPostedDate,
           -- permits are posted before the start date, so the line exists from whichever comes first
           DATEADD(HOUR, 7, CAST(LEAST(h.ActualStart, ISNULL(c.LastPostedDate, h.ActualStart)) AS datetime2(3))),
           DATEADD(HOUR, 16, CAST(COALESCE(c.LastPostedDate, h.ActualStart) AS datetime2(3)))
    FROM #cost c JOIN #h h ON h.HomeID = c.HomeID;

    /* Purchase orders: one original PO per vendor-performed category at start,
       plus a variance PO when the final cost exceeds the PO by > max($500, 2%). */
    WITH po AS (
        SELECT c.HomeID, c.CostCategoryID, hv.VendorID, 'Original' AS POType, CAST(NULL AS varchar(30)) AS VarianceReason,
               CASE WHEN c.CostCategoryID = 8 THEN h.ActualStart
                    ELSE DATEADD(DAY, -(3 + CAST(gen.fn_Rand(@Seed, 10005, CAST(c.HomeID AS bigint) * 10 + c.CostCategoryID) * 12 AS int)), h.ActualStart) END AS IssueDate,
               c.ScheduledStart, c.ScheduledEnd,
               CASE WHEN c.CostStatus = 'Final' THEN c.MilestoneDate END AS ActualCompletionDate,
               c.BudgetAmount AS POAmount, v.PaymentTerms
        FROM #cost c
        JOIN #h h ON h.HomeID = c.HomeID
        JOIN gen.wrk_HomeVendor hv ON hv.HomeID = c.HomeID AND hv.CostCategoryID = c.CostCategoryID
        JOIN src.Vendor v ON v.VendorID = hv.VendorID
        WHERE c.CostCategoryID >= 3
        UNION ALL
        SELECT c.HomeID, c.CostCategoryID, hv.VendorID, 'Variance', c.VarianceReason,
               CASE WHEN DATEADD(DAY, -CAST(gen.fn_Rand(@Seed, 10006, CAST(c.HomeID AS bigint) * 10 + c.CostCategoryID) * 10 AS int), c.MilestoneDate) < c.StartMilestoneDate
                    THEN c.StartMilestoneDate
                    ELSE DATEADD(DAY, -CAST(gen.fn_Rand(@Seed, 10006, CAST(c.HomeID AS bigint) * 10 + c.CostCategoryID) * 10 AS int), c.MilestoneDate) END,
               c.ScheduledStart, c.ScheduledEnd, c.MilestoneDate,
               CAST(c.ActualFull - c.BudgetAmount AS decimal(12,2)), v.PaymentTerms
        FROM #cost c
        JOIN gen.wrk_HomeVendor hv ON hv.HomeID = c.HomeID AND hv.CostCategoryID = c.CostCategoryID
        JOIN src.Vendor v ON v.VendorID = hv.VendorID
        WHERE c.CostCategoryID >= 3 AND c.CostStatus = 'Final'
          AND c.ActualFull - c.BudgetAmount > CASE WHEN c.BudgetAmount * 0.02 > 500 THEN c.BudgetAmount * 0.02 ELSE 500 END
    )
    INSERT src.PurchaseOrder (POID, PONumber, HomeID, VendorID, CostCategoryID, POType, VarianceReason, IssueDate,
                              ScheduledStartDate, ScheduledCompletionDate, ActualCompletionDate, POAmount, POStatus, CreatedDate, ModifiedDate)
    SELECT x.POID, 'PO' + RIGHT('00000000' + CAST(x.POID AS varchar(10)), 8), x.HomeID, x.VendorID, x.CostCategoryID, x.POType,
           x.VarianceReason, x.IssueDate, x.ScheduledStart, x.ScheduledEnd, x.ActualCompletionDate, x.POAmount, x.POStatus,
           DATEADD(HOUR, 10, CAST(x.IssueDate AS datetime2(3))),
           DATEADD(HOUR, 10, CAST(CASE x.POStatus WHEN 'Paid' THEN x.PaidDate WHEN 'Completed' THEN x.ActualCompletionDate ELSE x.IssueDate END AS datetime2(3)))
    FROM (
        SELECT po.*, CAST(ROW_NUMBER() OVER (ORDER BY po.IssueDate, po.HomeID, po.CostCategoryID, po.POType DESC) AS int) AS POID,
               DATEADD(DAY, CAST(SUBSTRING(po.PaymentTerms, 5, 2) AS int), po.ActualCompletionDate) AS PaidDate,
               CASE WHEN po.ActualCompletionDate IS NULL THEN 'Issued'
                    WHEN DATEADD(DAY, CAST(SUBSTRING(po.PaymentTerms, 5, 2) AS int), po.ActualCompletionDate) <= @End THEN 'Paid'
                    ELSE 'Completed' END AS POStatus
        FROM po
        WHERE po.POAmount > 0 AND po.IssueDate <= @End
    ) x;

    INSERT gen.GenerationLog (StepName, TargetTable, RowsAffected, StartedAt)
    VALUES ('Gen10_CostsAndPOs', 'src.ConstructionCost + src.PurchaseOrder',
            (SELECT COUNT(*) FROM src.ConstructionCost) + (SELECT COUNT(*) FROM src.PurchaseOrder), @t0);
END;
GO

/* ============================================================================
   Gen11 - customer payments and cancellation refunds
   Earnest money is refunded only when a contract contingency applies
   (financing, appraisal, builder delay) or partly for job relocations.
   Option deposits and change-order payments are non-refundable.
   ============================================================================ */
CREATE OR ALTER PROCEDURE gen.usp_Gen11_Payments
    @Seed int
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @t0 datetime2(3) = SYSDATETIME(),
            @End date = (SELECT CAST(ConfigValue AS date) FROM gen.Config WHERE ConfigKey = 'DataEndDate');

    CREATE TABLE #pay (SalesID int, PaymentTypeID tinyint, DueDate date, PaymentDate date NULL, Amount decimal(12,2),
                       PaymentMethod varchar(15) NULL, PaymentStatus varchar(10), Seq tinyint);

    -- 1) earnest money (a few checks bounce and are replaced a few days later)
    INSERT #pay
    SELECT s.SalesID, 1, s.ContractDate,
           CASE WHEN DATEADD(DAY, CAST(r.U1 * 3 AS int), s.ContractDate) > @End THEN s.ContractDate
                ELSE DATEADD(DAY, CAST(r.U1 * 3 AS int), s.ContractDate) END, s.EarnestMoneyAmount,
           CASE WHEN r.U2 < 0.45 THEN 'Check' WHEN r.U2 < 0.75 THEN 'Wire' ELSE 'ACH' END,
           CASE WHEN r.U2 < 0.45 AND r.U3 < 0.018 THEN 'Returned' ELSE 'Completed' END, 1
    FROM src.SalesTransaction s CROSS APPLY gen.tvf_Rand8(@Seed, 11001, s.SalesID) r;

    INSERT #pay
    SELECT p.SalesID, 1, p.DueDate,
           CASE WHEN DATEADD(DAY, 5, p.PaymentDate) <= @End THEN DATEADD(DAY, 5, p.PaymentDate) END, p.Amount,
           CASE WHEN DATEADD(DAY, 5, p.PaymentDate) <= @End THEN 'Cashier''s Check' END,
           CASE WHEN DATEADD(DAY, 5, p.PaymentDate) <= @End THEN 'Completed' ELSE 'Overdue' END, 2
    FROM #pay p WHERE p.PaymentStatus = 'Returned';

    -- 2) option deposit: 25-50% of buyer options over $5,000, due a week after the design appointment
    WITH opt AS (
        SELECT ds.SalesID, MIN(ds.SelectionDate) AS FirstSel, SUM(ds.ExtendedPrice) AS Amt
        FROM src.DesignSelection ds
        WHERE ds.SelectedBy = 'Buyer' AND ds.IsChangeOrder = 0
        GROUP BY ds.SalesID
    )
    INSERT #pay
    SELECT o.SalesID, 2, d.DueDate,
           CASE WHEN st.Status = 'Completed' THEN CASE WHEN DATEADD(DAY, -3 + CAST(r.U2 * 10 AS int), d.DueDate) > @End THEN @End
                                                       ELSE DATEADD(DAY, -3 + CAST(r.U2 * 10 AS int), d.DueDate) END END,
           CAST(ROUND(o.Amt * (0.25 + 0.25 * r.U1), -2) AS decimal(12,2)), CASE WHEN st.Status = 'Completed' THEN 'ACH' END, st.Status, 1
    FROM opt o
    JOIN src.SalesTransaction s ON s.SalesID = o.SalesID
    LEFT JOIN src.SalesCancellation sc ON sc.SalesID = o.SalesID
    CROSS APPLY gen.tvf_Rand8(@Seed, 11002, o.SalesID) r
    CROSS APPLY (SELECT DATEADD(DAY, 7, o.FirstSel) AS DueDate) d
    CROSS APPLY (SELECT CASE WHEN d.DueDate > @End THEN 'Scheduled'
                             WHEN s.SaleStatus = 'Pending' AND d.DueDate >= DATEADD(DAY, -60, @End) AND r.U3 < 0.15 THEN 'Overdue'
                             ELSE 'Completed' END AS Status) st
    WHERE o.Amt >= 5000 AND (sc.CancellationDate IS NULL OR d.DueDate < sc.CancellationDate);

    -- 3) change-order payments
    WITH co AS (
        SELECT ds.SalesID, MAX(ds.SelectionDate) AS LastCO, SUM(ds.ExtendedPrice) AS Amt
        FROM src.DesignSelection ds WHERE ds.IsChangeOrder = 1 GROUP BY ds.SalesID
    )
    INSERT #pay
    SELECT co.SalesID, 3, DATEADD(DAY, 10, co.LastCO),
           CASE WHEN DATEADD(DAY, 10, co.LastCO) <= @End THEN DATEADD(DAY, 10, co.LastCO) END,
           co.Amt, CASE WHEN DATEADD(DAY, 10, co.LastCO) <= @End THEN 'ACH' END,
           CASE WHEN DATEADD(DAY, 10, co.LastCO) <= @End THEN 'Completed' ELSE 'Scheduled' END, 1
    FROM co
    LEFT JOIN src.SalesCancellation sc ON sc.SalesID = co.SalesID
    WHERE sc.CancellationDate IS NULL OR DATEADD(DAY, 10, co.LastCO) < sc.CancellationDate;

    -- 4) closing funds = net price less deposits already applied
    INSERT #pay
    SELECT s.SalesID, 4,
           COALESCE(s.ActualClosingDate, k.ClosingDate),
           s.ActualClosingDate,
           s.NetSalesPrice - ISNULL(dep.Amt, 0),
           CASE WHEN s.ActualClosingDate IS NOT NULL THEN 'Wire' END,
           CASE WHEN s.ActualClosingDate IS NOT NULL THEN 'Completed' ELSE 'Scheduled' END, 1
    FROM src.SalesTransaction s
    JOIN gen.wrk_Contract k ON k.SalesID = s.SalesID
    OUTER APPLY (SELECT SUM(p.Amount) AS Amt FROM #pay p
                 WHERE p.SalesID = s.SalesID AND p.PaymentStatus <> 'Returned' AND p.PaymentTypeID IN (1, 2, 3)) dep
    WHERE s.SaleStatus <> 'Cancelled';

    -- 5) refunds on cancelled contracts
    WITH paid AS (
        SELECT p.SalesID,
               SUM(CASE WHEN p.PaymentTypeID = 1 THEN p.Amount ELSE 0 END) AS EMD,
               SUM(CASE WHEN p.PaymentTypeID IN (2, 3) AND p.PaymentStatus = 'Completed' THEN p.Amount ELSE 0 END) AS OtherDeposits
        FROM #pay p WHERE p.PaymentStatus IN ('Completed') GROUP BY p.SalesID
    ), refund AS (
        SELECT sc.SalesID, sc.CancellationDate, ISNULL(pd.EMD, 0) + ISNULL(pd.OtherDeposits, 0) AS TotalPaid,
               CAST(ISNULL(pd.EMD, 0) * CASE WHEN cr.ReasonCode IN ('FIN-DENY','APPRAISAL','DELAY') THEN 1.0
                                             WHEN cr.ReasonCode = 'RELOC' THEN 0.5 ELSE 0 END AS decimal(10,2)) AS RefundAmt
        FROM src.SalesCancellation sc
        JOIN src.CancellationReason cr ON cr.CancellationReasonID = sc.CancellationReasonID
        LEFT JOIN paid pd ON pd.SalesID = sc.SalesID
    )
    UPDATE sc
    SET DepositRefundAmount = rf.RefundAmt,
        DepositForfeitedAmount = rf.TotalPaid - rf.RefundAmt,
        Notes = CASE WHEN rf.RefundAmt > 0 THEN N'Deposit refunded per contract contingency' ELSE N'Deposits retained per contract terms' END,
        ModifiedDate = sc.ModifiedDate
    FROM src.SalesCancellation sc JOIN refund rf ON rf.SalesID = sc.SalesID;

    INSERT #pay
    SELECT sc.SalesID, 5, DATEADD(DAY, 10, sc.CancellationDate),
           CASE WHEN DATEADD(DAY, 5 + CAST(r.U1 * 15 AS int), sc.CancellationDate) <= @End
                THEN DATEADD(DAY, 5 + CAST(r.U1 * 15 AS int), sc.CancellationDate) END,
           sc.DepositRefundAmount,
           CASE WHEN DATEADD(DAY, 5 + CAST(r.U1 * 15 AS int), sc.CancellationDate) <= @End THEN 'Check' END,
           CASE WHEN DATEADD(DAY, 5 + CAST(r.U1 * 15 AS int), sc.CancellationDate) <= @End THEN 'Completed' ELSE 'Scheduled' END, 1
    FROM src.SalesCancellation sc CROSS APPLY gen.tvf_Rand8(@Seed, 11005, sc.SalesID) r
    WHERE sc.DepositRefundAmount > 0;

    INSERT src.CustomerPayment (PaymentID, PaymentReference, SalesID, PaymentTypeID, DueDate, PaymentDate, Amount, PaymentMethod,
                                PaymentStatus, CreatedDate, ModifiedDate)
    SELECT x.PaymentID, 'PMT-' + RIGHT('00000000' + CAST(x.PaymentID AS varchar(10)), 8), x.SalesID, x.PaymentTypeID, x.DueDate,
           x.PaymentDate, x.Amount, x.PaymentMethod, x.PaymentStatus,
           -- created when first scheduled or received; a future scheduled payment was created
           -- with the contract, so CreatedDate never lands after ModifiedDate or in the future
           DATEADD(HOUR, 12, CAST(LEAST(x.DueDate, ISNULL(x.PaymentDate, x.DueDate), m.ModifiedBasis) AS datetime2(3))),
           DATEADD(HOUR, 12, CAST(m.ModifiedBasis AS datetime2(3)))
    FROM (SELECT p.*, CAST(ROW_NUMBER() OVER (ORDER BY ISNULL(p.PaymentDate, p.DueDate), p.SalesID, p.PaymentTypeID, p.Seq) AS int) AS PaymentID
          FROM #pay p WHERE p.Amount > 0) x
    JOIN src.SalesTransaction s ON s.SalesID = x.SalesID
    CROSS APPLY (SELECT CASE WHEN x.PaymentDate IS NOT NULL THEN x.PaymentDate
                             WHEN x.PaymentStatus = 'Overdue' THEN x.DueDate
                             ELSE s.ContractDate END AS ModifiedBasis) m;

    INSERT gen.GenerationLog (StepName, TargetTable, RowsAffected, StartedAt)
    VALUES ('Gen11_Payments', 'src.CustomerPayment', (SELECT COUNT(*) FROM src.CustomerPayment), @t0);
END;
GO

/* ============================================================================
   Gen12 - home inventory status history
   Status after each event (release, start, completion, contract, cancellation,
   closing, price reduction) is derived from the timeline, then consecutive
   duplicates are collapsed (gaps-and-islands).
   ============================================================================ */
CREATE OR ALTER PROCEDURE gen.usp_Gen12_Inventory
    @Seed int
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @t0 datetime2(3) = SYSDATETIME(),
            @End date = (SELECT CAST(ConfigValue AS date) FROM gen.Config WHERE ConfigKey = 'DataEndDate');

    SELECT h.HomeID, h.CommunityID, h.HomeModelID, h.IsModel, h.ReleaseDate, h.LotPremium,
           CASE WHEN h.ActualStart <= @End THEN h.ActualStart END AS StartDate,
           CASE WHEN h.ProjectedCompletion <= @End AND h.ActualStart <= @End THEN h.ProjectedCompletion END AS DoneDate,
           (SELECT MAX(k.ClosingDate) FROM gen.wrk_Contract k WHERE k.HomeID = h.HomeID AND k.CancelDate IS NULL AND k.ClosingDate <= @End) AS ClosedDate,
           ISNULL((SELECT SUM(ds.ExtendedPrice) FROM src.DesignSelection ds WHERE ds.HomeID = h.HomeID AND ds.SelectedBy = 'Builder'), 0) AS BuilderOptions
    INTO #h
    FROM gen.wrk_Home h;

    -- events
    SELECT HomeID, ReleaseDate AS EventDate, 0 AS IsReduction INTO #ev FROM #h
    UNION ALL SELECT HomeID, StartDate, 0 FROM #h WHERE StartDate IS NOT NULL
    UNION ALL SELECT HomeID, DoneDate, 0 FROM #h WHERE DoneDate IS NOT NULL
    UNION ALL SELECT HomeID, ClosedDate, 0 FROM #h WHERE ClosedDate IS NOT NULL
    UNION ALL SELECT HomeID, ContractDate, 0 FROM gen.wrk_Contract
    UNION ALL SELECT HomeID, CancelDate, 0 FROM gen.wrk_Contract WHERE CancelDate IS NOT NULL
    -- price reductions on completed, unsold specs after 90 and 180 days
    UNION ALL SELECT HomeID, DATEADD(DAY, 90, DoneDate), 1 FROM #h WHERE DoneDate IS NOT NULL AND DATEADD(DAY, 90, DoneDate) <= @End
    UNION ALL SELECT HomeID, DATEADD(DAY, 180, DoneDate), 1 FROM #h WHERE DoneDate IS NOT NULL AND DATEADD(DAY, 180, DoneDate) <= @End;

    SELECT e.HomeID, e.EventDate, MAX(e.IsReduction) AS IsReduction
    INTO #ev2 FROM #ev e WHERE e.EventDate <= @End GROUP BY e.HomeID, e.EventDate;

    SELECT e.HomeID, e.EventDate, e.IsReduction, st.Status,
           SUM(CASE WHEN e.IsReduction = 1 AND st.Status = 'Spec - Completed' THEN 1 ELSE 0 END)
               OVER (PARTITION BY e.HomeID ORDER BY e.EventDate ROWS UNBOUNDED PRECEDING) AS ReductionsSoFar
    INTO #st
    FROM #ev2 e
    JOIN #h h ON h.HomeID = e.HomeID
    CROSS APPLY (SELECT CASE
        WHEN h.ClosedDate <= e.EventDate THEN 'Closed'
        WHEN EXISTS (SELECT 1 FROM gen.wrk_Contract k WHERE k.HomeID = e.HomeID AND k.ContractDate <= e.EventDate
                                                         AND (k.CancelDate IS NULL OR k.CancelDate > e.EventDate)) THEN 'Under Contract'
        WHEN h.IsModel = 1 THEN 'Model Home'
        WHEN h.DoneDate <= e.EventDate THEN 'Spec - Completed'
        WHEN h.StartDate <= e.EventDate THEN 'Spec - Under Construction'
        ELSE 'Available Lot' END AS Status) st;

    WITH chg AS (
        SELECT s.*, LAG(s.Status) OVER (PARTITION BY s.HomeID ORDER BY s.EventDate) AS PrevStatus FROM #st s
    ), kept AS (
        SELECT * FROM chg
        WHERE PrevStatus IS NULL OR PrevStatus <> Status OR (IsReduction = 1 AND Status = 'Spec - Completed')
    )
    INSERT src.HomeInventory (InventoryID, HomeID, InventoryStatus, StatusStartDate, StatusEndDate, ListPrice, CreatedDate, ModifiedDate)
    SELECT ROW_NUMBER() OVER (ORDER BY k.HomeID, k.EventDate), k.HomeID, k.Status, k.EventDate,
           LEAD(k.EventDate) OVER (PARTITION BY k.HomeID ORDER BY k.EventDate),
           CASE WHEN k.Status IN ('Under Contract','Closed') THEN NULL
                WHEN k.Status = 'Available Lot' THEN pr.BasePrice + h.LotPremium
                ELSE CAST(ROUND((pr.BasePrice + h.LotPremium + h.BuilderOptions) * (1 - 0.03 * k.ReductionsSoFar), -2) AS decimal(12,2)) END,
           DATEADD(HOUR, 9, CAST(k.EventDate AS datetime2(3))),
           DATEADD(HOUR, 9, CAST(ISNULL(LEAD(k.EventDate) OVER (PARTITION BY k.HomeID ORDER BY k.EventDate), k.EventDate) AS datetime2(3)))
    FROM kept k
    JOIN #h h ON h.HomeID = k.HomeID
    CROSS APPLY (SELECT TOP (1) ph.BasePrice FROM src.HomePriceHistory ph
                 WHERE ph.CommunityID = h.CommunityID AND ph.HomeModelID = h.HomeModelID
                 ORDER BY CASE WHEN ph.EffectiveDate <= k.EventDate THEN 0 ELSE 1 END,
                          CASE WHEN ph.EffectiveDate <= k.EventDate THEN ph.EffectiveDate END DESC, ph.EffectiveDate) pr;

    INSERT gen.GenerationLog (StepName, TargetTable, RowsAffected, StartedAt)
    VALUES ('Gen12_Inventory', 'src.HomeInventory', (SELECT COUNT(*) FROM src.HomeInventory), @t0);
END;
GO

/* ============================================================================
   Gen13 - finalize: community status, list prices, rep attrition, timestamps
   ============================================================================ */
CREATE OR ALTER PROCEDURE gen.usp_Gen13_Finalize
    @Seed int
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @t0 datetime2(3) = SYSDATETIME(),
            @End date = (SELECT CAST(ConfigValue AS date) FROM gen.Config WHERE ConfigKey = 'DataEndDate');

    /* Community lifecycle: Sold Out = every lot closed; Closeout = every lot under
       contract but some still to close; otherwise Active. */
    WITH lots AS (
        SELECT h.CommunityID,
               SUM(CASE WHEN s.SaleStatus = 'Closed' THEN 1 ELSE 0 END)                AS ClosedLots,
               SUM(CASE WHEN s.SaleStatus IN ('Closed','Pending') THEN 1 ELSE 0 END)   AS ContractedLots,
               MAX(CASE WHEN s.SaleStatus = 'Closed' THEN s.ActualClosingDate END)     AS LastClosing,
               MAX(s.ContractDate) AS LastContract
        FROM src.Home h
        LEFT JOIN src.SalesTransaction s ON s.HomeID = h.HomeID AND s.SaleStatus <> 'Cancelled'
        GROUP BY h.CommunityID
    )
    UPDATE c
    SET CommunityStatus = CASE WHEN l.ClosedLots = c.TotalLots THEN 'Sold Out'
                               WHEN l.ContractedLots = c.TotalLots THEN 'Closeout' ELSE 'Active' END,
        CloseOutDate    = CASE WHEN l.ClosedLots = c.TotalLots THEN l.LastClosing END,
        ModifiedDate    = DATEADD(HOUR, 9, CAST(CASE WHEN l.ClosedLots = c.TotalLots THEN l.LastClosing
                                                     WHEN l.ContractedLots = c.TotalLots THEN l.LastContract
                                                     ELSE c.OpenDate END AS datetime2(3)))
    FROM src.Community c JOIN lots l ON l.CommunityID = c.CommunityID;

    UPDATE chm
    SET IsActive = 0, ModifiedDate = c.ModifiedDate
    FROM src.CommunityHomeModel chm JOIN src.Community c ON c.CommunityID = chm.CommunityID
    WHERE c.CommunityStatus IN ('Sold Out','Closeout');

    /* No repricing once a community has nothing left to sell */
    DELETE ph
    FROM src.HomePriceHistory ph
    JOIN (SELECT h.CommunityID, MAX(s.ContractDate) AS LastContract
          FROM src.Home h JOIN src.SalesTransaction s ON s.HomeID = h.HomeID
          GROUP BY h.CommunityID) lc ON lc.CommunityID = ph.CommunityID
    JOIN src.Community c ON c.CommunityID = ph.CommunityID
    WHERE c.CommunityStatus IN ('Sold Out','Closeout') AND ph.EffectiveDate > DATEADD(DAY, 15, lc.LastContract)
      AND ph.ChangeReason <> 'Initial Release';

    /* Current list price for unsold inventory and last-modified stamp for homes */
    UPDATE h
    SET ListPrice = CASE WHEN inv.InventoryStatus IN ('Available Lot','Spec - Under Construction','Spec - Completed','Model Home')
                         THEN inv.ListPrice END,
        ModifiedDate = DATEADD(HOUR, 9, CAST(ev.LastEvent AS datetime2(3)))
    FROM src.Home h
    JOIN src.HomeInventory inv ON inv.HomeID = h.HomeID AND inv.StatusEndDate IS NULL
    CROSS APPLY (SELECT MAX(d) AS LastEvent
                 FROM (VALUES (h.ReleaseDate), (h.ConstructionStartDate), (h.ActualCompletionDate), (inv.StatusStartDate)) v(d)) ev;

    /* Sales-rep attrition after a community sells out */
    UPDATE e
    SET TerminationDate = x.TermDate, EmploymentStatus = 'Terminated',
        ModifiedDate = DATEADD(HOUR, 17, CAST(x.TermDate AS datetime2(3)))
    FROM src.Employee e
    JOIN src.SalesRepresentative sr ON sr.EmployeeID = e.EmployeeID
    JOIN src.Community c ON c.CommunityID = sr.PrimaryCommunityID
    CROSS APPLY (SELECT DATEADD(DAY, 30 + CAST(gen.fn_Rand(@Seed, 13001, e.EmployeeID) * 150 AS int), c.CloseOutDate) AS TermDate) x
    WHERE e.EmploymentStatus = 'Active' AND c.CommunityStatus = 'Sold Out'
      AND gen.fn_Rand(@Seed, 13002, e.EmployeeID) < 0.5 AND x.TermDate <= @End;

    /* Contract last-modified = latest event on the contract */
    UPDATE s
    SET ModifiedDate = DATEADD(MINUTE, DATEDIFF(MINUTE, CAST(CAST(s.CreatedDate AS date) AS datetime2(3)), s.CreatedDate),
                               CAST(ev.LastEvent AS datetime2(3)))
    FROM src.SalesTransaction s
    LEFT JOIN src.SalesCancellation sc ON sc.SalesID = s.SalesID
    OUTER APPLY (SELECT MAX(ds.SelectionDate) AS LastSel FROM src.DesignSelection ds WHERE ds.SalesID = s.SalesID) sel
    CROSS APPLY (SELECT MAX(d) AS LastEvent
                 FROM (VALUES (s.ContractDate), (sel.LastSel), (sc.CancellationDate), (s.ActualClosingDate)) v(d)) ev;

    INSERT gen.GenerationLog (StepName, TargetTable, RowsAffected, StartedAt)
    VALUES ('Gen13_Finalize', 'status, list prices, timestamps', NULL, @t0);
END;
GO

/* ============================================================================
   Orchestrator
   ============================================================================ */
CREATE OR ALTER PROCEDURE gen.usp_GenerateAll
    @Seed int = NULL
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF @Seed IS NULL SET @Seed = (SELECT CAST(ConfigValue AS int) FROM gen.Config WHERE ConfigKey = 'Seed');

    PRINT CONCAT('Generating source data with seed ', @Seed, ' ...');
    EXEC gen.usp_ResetSourceData;
    EXEC gen.usp_Gen01_ReferenceData   @Seed;
    EXEC gen.usp_Gen02_Communities     @Seed;
    EXEC gen.usp_Gen03_Employees       @Seed;
    EXEC gen.usp_Gen04_Vendors         @Seed;
    EXEC gen.usp_Gen05_PriceHistory    @Seed;
    EXEC gen.usp_Gen06_HomesAndContracts @Seed;
    EXEC gen.usp_Gen07_Construction    @Seed;
    EXEC gen.usp_Gen08_PublishSales    @Seed;
    EXEC gen.usp_Gen09_DesignSelections @Seed;
    EXEC gen.usp_Gen10_CostsAndPOs     @Seed;
    EXEC gen.usp_Gen11_Payments        @Seed;
    EXEC gen.usp_Gen12_Inventory       @Seed;
    EXEC gen.usp_Gen13_Finalize        @Seed;
    PRINT 'Source data generation complete.';
END;
GO
