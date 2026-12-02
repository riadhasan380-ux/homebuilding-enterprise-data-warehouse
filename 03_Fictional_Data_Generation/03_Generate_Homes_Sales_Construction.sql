/* =============================================================================
   Script  : 03_Fictional_Data_Generation/03_Generate_Homes_Sales_Construction.sql
   Purpose : The core timeline of the business.
               gen.usp_Gen06_HomesAndContracts  lots, spec/presale decisions, up to 3 contracts per home
               gen.usp_Gen07_Construction       vendor assignment, milestone schedule with delays, closings
               gen.usp_Gen08_PublishSales       src.Home, src.Customer, src.SalesTransaction, src.SalesCancellation
   Logic   : Buyer demand per community per month = absorption pace x market
             demand index x spring seasonality. Lots are sold in order as the
             cumulative demand passes each lot number, so sales follow the
             market cycle (2021 boom, late-2022 slowdown) without any hard-coded
             yearly totals.
   ============================================================================= */
USE Homebuilding_Analytics;
GO
SET NOCOUNT ON;
GO

/* ============================================================================
   Gen06 - homes (lots) and contracts
   ============================================================================ */
CREATE OR ALTER PROCEDURE gen.usp_Gen06_HomesAndContracts
    @Seed int
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @t0 datetime2(3) = SYSDATETIME(),
            @End date = (SELECT CAST(ConfigValue AS date) FROM gen.Config WHERE ConfigKey = 'DataEndDate');

    DROP TABLE IF EXISTS gen.wrk_CommunityMonth, gen.wrk_Home, gen.wrk_Contract;

    /* 1) Expected buyer demand per community-month and its running total */
    SELECT c.CommunityID, m.MonthStart,
           c.Absorption * m.SalesIndex * (1 + (s.SalesFactor - 1) * dp.SeasonalAmplitude)
             * CASE WHEN m.MonthStart = DATEFROMPARTS(YEAR(c.OpenDate), MONTH(c.OpenDate), 1)
                    THEN (DAY(EOMONTH(c.OpenDate)) - DAY(c.OpenDate) + 1) * 1.0 / DAY(EOMONTH(c.OpenDate))
                    ELSE 1.0 END AS Demand
    INTO #cm
    FROM gen.wrk_Community c
    JOIN gen.DivisionProfile dp ON dp.DivisionID = c.DivisionID
    JOIN gen.MarketMonth m     ON m.MonthStart >= DATEFROMPARTS(YEAR(c.OpenDate), MONTH(c.OpenDate), 1)
    JOIN gen.Seasonality s     ON s.MonthNo = MONTH(m.MonthStart);

    SELECT CommunityID, MonthStart, Demand,
           SUM(Demand) OVER (PARTITION BY CommunityID ORDER BY MonthStart ROWS UNBOUNDED PRECEDING) AS CumDemand
    INTO gen.wrk_CommunityMonth
    FROM #cm;
    CREATE UNIQUE CLUSTERED INDEX CX_wrk_CommunityMonth ON gen.wrk_CommunityMonth (CommunityID, CumDemand, MonthStart);

    /* 2) Regular lots: the buyer "arrives" when cumulative demand reaches the lot's sequence number */
    SELECT c.CommunityID, c.DivisionID, c.CommunityType, c.OpenDate, c.SpecAdj, c.ModelCount,
           CAST(c.ModelCount + n.n AS smallint) AS LotNumber,
           n.n - 0.5 + (r.U1 - 0.5) * 0.9 AS Target,
           r.U2 AS rSpec, r.U3 AS rLead, r.U4 AS rRelease, r.U5 AS rPlan, r.U6 AS rPermit, r.U7 AS rLotPrem, r.U8 AS rLotSize
    INTO #lot
    FROM gen.wrk_Community c
    -- bounded tally: SQL Server may evaluate the smallint CAST before the join
    -- filter, so the scan itself must never return a value that overflows
    JOIN (SELECT n FROM gen.Numbers WHERE n BETWEEN 1 AND 500) n ON n.n <= c.TotalLots - c.ModelCount
    CROSS APPLY gen.tvf_Rand8(@Seed, 6001, c.CommunityID * 1000 + n.n) r;

    SELECT l.*,
           CASE WHEN cm.MonthStart IS NULL THEN NULL
                ELSE DATEADD(DAY,
                       CAST((1.0 - (cm.CumDemand - l.Target) / cm.Demand)
                            * DATEDIFF(DAY, w.WindowStart, EOMONTH(cm.MonthStart)) AS int),
                       w.WindowStart) END AS SlotDate
    INTO #lot2
    FROM #lot l
    OUTER APPLY (SELECT TOP (1) x.MonthStart, x.Demand, x.CumDemand
                 FROM gen.wrk_CommunityMonth x
                 WHERE x.CommunityID = l.CommunityID AND x.CumDemand >= l.Target
                 ORDER BY x.CumDemand) cm
    OUTER APPLY (SELECT CASE WHEN cm.MonthStart < l.OpenDate THEN l.OpenDate ELSE cm.MonthStart END AS WindowStart) w;

    /* Model homes are sold after the last regular lot finds a buyer (community closeout) */
    SELECT CommunityID, CASE WHEN COUNT(*) = COUNT(SlotDate) THEN MAX(SlotDate) END AS LastSlotDate
    INTO #lastSlot FROM #lot2 GROUP BY CommunityID;

    /* 3) One row per home with product and timeline attributes */
    CREATE TABLE gen.wrk_Home (
        HomeID int NULL, CommunityID int NOT NULL, DivisionID smallint NOT NULL, CommunityType varchar(20) NOT NULL,
        LotNumber smallint NOT NULL, IsModel bit NOT NULL, IsSpec bit NOT NULL,
        HomeModelID smallint NULL, Series varchar(20) NULL, SquareFeet smallint NULL,
        ReleaseDate date NULL, PlannedStart date NULL, PlannedDays int NULL, FirstContractDate date NULL,
        LotSizeSqFt int NULL, LotPremium decimal(10,2) NULL, Elevation char(1) NULL, StreetAddress nvarchar(100) NULL,
        ActualStart date NULL, PlannedCompletion date NULL, ProjectedCompletion date NULL,
        rPlan float NULL, rLotPrem float NULL, rLotSize float NULL, rPermit float NULL,
        CONSTRAINT PK_wrk_Home PRIMARY KEY (CommunityID, LotNumber));

    -- regular lots
    INSERT gen.wrk_Home (CommunityID, DivisionID, CommunityType, LotNumber, IsModel, IsSpec, ReleaseDate, PlannedStart,
                         FirstContractDate, rPlan, rLotPrem, rLotSize, rPermit)
    SELECT l.CommunityID, l.DivisionID, l.CommunityType, l.LotNumber, 0, x.IsSpec,
           CASE WHEN x.IsSpec = 1 THEN x.SpecStart
                ELSE CASE WHEN DATEADD(DAY, -(15 + CAST(l.rRelease * 75 AS int)), l.SlotDate) < DATEADD(DAY, -30, l.OpenDate)
                          THEN DATEADD(DAY, -30, l.OpenDate)
                          ELSE DATEADD(DAY, -(15 + CAST(l.rRelease * 75 AS int)), l.SlotDate) END END,
           CASE WHEN x.IsSpec = 1 THEN x.SpecStart END,
           l.SlotDate, l.rPlan, l.rLotPrem, l.rLotSize, l.rPermit
    FROM #lot2 l
    CROSS APPLY (SELECT TOP (1) mm.SpecShare FROM gen.MarketMonth mm
                 WHERE mm.MonthStart <= DATEADD(MONTH, -4, ISNULL(l.SlotDate, @End)) ORDER BY mm.MonthStart DESC) ss
    CROSS APPLY (SELECT CASE WHEN l.rSpec < ss.SpecShare * l.SpecAdj THEN 1 ELSE 0 END AS IsSpec,
                        -- spec homes are started 3-11 months before the buyer shows up
                        CASE WHEN DATEADD(DAY, -(95 + CAST(l.rLead * 240 AS int)), l.SlotDate) < DATEADD(DAY, -45, l.OpenDate)
                             THEN DATEADD(DAY, -45 + CAST(l.rLead * 30 AS int), l.OpenDate)
                             ELSE DATEADD(DAY, -(95 + CAST(l.rLead * 240 AS int)), l.SlotDate) END AS SpecStart) x
    WHERE l.SlotDate IS NOT NULL;

    -- model homes: built ~6-7 months before the grand opening
    INSERT gen.wrk_Home (CommunityID, DivisionID, CommunityType, LotNumber, IsModel, IsSpec, ReleaseDate, PlannedStart,
                         FirstContractDate, rPlan, rLotPrem, rLotSize, rPermit)
    SELECT c.CommunityID, c.DivisionID, c.CommunityType, CAST(n.n AS smallint), 1, 0,
           DATEADD(DAY, -(190 + CAST(r.U1 * 40 AS int)), c.OpenDate),
           DATEADD(DAY, -(190 + CAST(r.U1 * 40 AS int)), c.OpenDate),
           CASE WHEN ls.LastSlotDate IS NOT NULL THEN DATEADD(DAY, 30 + CAST(r.U2 * 60 AS int), ls.LastSlotDate) END,
           r.U3, r.U4, r.U5, r.U6
    FROM gen.wrk_Community c
    JOIN (VALUES (1), (2)) n(n) ON n.n <= c.ModelCount
    JOIN #lastSlot ls ON ls.CommunityID = c.CommunityID
    CROSS APPLY gen.tvf_Rand8(@Seed, 6002, c.CommunityID * 10 + n.n) r;

    -- keep only lots that exist as of the snapshot date
    DELETE FROM gen.wrk_Home
    WHERE IsModel = 0
      AND NOT ((IsSpec = 1 AND PlannedStart <= @End) OR (IsSpec = 0 AND ReleaseDate <= @End));

    UPDATE gen.wrk_Home SET FirstContractDate = NULL WHERE FirstContractDate > @End;

    -- presale homes start 3-9 weeks after the contract (permits + design appointment)
    UPDATE gen.wrk_Home
    SET PlannedStart = DATEADD(DAY, 20 + CAST(rPermit * 45 AS int), FirstContractDate)
    WHERE IsSpec = 0 AND IsModel = 0 AND FirstContractDate IS NOT NULL;

    /* 4) Floor plan, lot attributes and schedule length */
    WITH plans AS (
        SELECT chm.CommunityID, chm.HomeModelID, hm.Series, hm.SquareFeet,
               ROW_NUMBER() OVER (PARTITION BY chm.CommunityID ORDER BY hm.SquareFeet, hm.HomeModelID) AS PlanIdx,
               COUNT(*)     OVER (PARTITION BY chm.CommunityID) AS PlanCount
        FROM src.CommunityHomeModel chm JOIN src.HomeModel hm ON hm.HomeModelID = chm.HomeModelID
    )
    UPDATE h
    SET HomeModelID = p.HomeModelID, Series = p.Series, SquareFeet = p.SquareFeet,
        PlannedDays = CAST(dp.BuildDaysBase * sp.BuildFactor * (1 + (p.SquareFeet - 2400) / 12000.0) AS int),
        LotSizeSqFt = CAST(ROUND((sp.LotSizeMin + h.rLotSize * (sp.LotSizeMax - sp.LotSizeMin)) / 10.0, 0) * 10 AS int),
        LotPremium  = CASE WHEN h.rLotPrem < 0.45
                           THEN CAST(ROUND((2000 + h.rLotPrem / 0.45 * 33000) * dp.PriceIndex
                                           * CASE WHEN h.CommunityType = 'Luxury Estates' THEN 1.8 ELSE 1.0 END, -2) AS decimal(10,2))
                           ELSE 0 END,
        Elevation   = CASE WHEN e.r < 0.35 THEN 'A' WHEN e.r < 0.65 THEN 'B' WHEN e.r < 0.90 THEN 'C' ELSE 'D' END
    FROM gen.wrk_Home h
    CROSS APPLY (SELECT gen.fn_Rand(@Seed, 6003, h.CommunityID * 1000 + h.LotNumber) AS r) e
    JOIN gen.DivisionProfile dp ON dp.DivisionID = h.DivisionID
    JOIN plans p ON p.CommunityID = h.CommunityID
                AND p.PlanIdx = CASE WHEN h.IsModel = 1 THEN p.PlanCount - (h.LotNumber - 1) % p.PlanCount   -- models show the largest plans
                                     ELSE 1 + CAST(FLOOR(h.rPlan * p.PlanCount) AS int) END
    JOIN gen.SeriesProfile sp ON sp.Series = p.Series;

    UPDATE gen.wrk_Home SET PlannedCompletion = DATEADD(DAY, PlannedDays, PlannedStart) WHERE PlannedStart IS NOT NULL;

    -- street address: lots are laid out in blocks of 25 per street
    UPDATE h
    SET StreetAddress = CAST(100 + h.LotNumber * 8 + CAST(h.rLotSize * 6 AS int) AS nvarchar(10)) + N' ' + st.Name + N' ' + sfx.Suffix
    FROM gen.wrk_Home h
    JOIN gen.StreetName st ON st.ID = 1 + (h.CommunityID * 7 + (h.LotNumber - 1) / 25) % 60
    CROSS APPLY (SELECT Suffix FROM (VALUES (0,N'Drive'),(1,N'Lane'),(2,N'Way'),(3,N'Court'),(4,N'Trail'),(5,N'Circle'),(6,N'Road'),(7,N'Path')) s(i, Suffix)
                 WHERE s.i = (h.CommunityID + (h.LotNumber - 1) / 25) % 8) sfx;

    UPDATE h SET HomeID = x.rn
    FROM gen.wrk_Home h
    JOIN (SELECT CommunityID, LotNumber, CAST(ROW_NUMBER() OVER (ORDER BY CommunityID, LotNumber) AS int) AS rn FROM gen.wrk_Home) x
      ON x.CommunityID = h.CommunityID AND x.LotNumber = h.LotNumber;
    CREATE UNIQUE INDEX UX_wrk_Home_HomeID ON gen.wrk_Home (HomeID);

    /* 5) Contracts. A cancelled contract puts the home back on the market and it can be
          resold (up to three contracts per home). Buyer profile, financing, sales rep
          and price are decided here because cancellation risk depends on them. */
    CREATE TABLE gen.wrk_Contract (
        HomeID int NOT NULL, ContractSeq tinyint NOT NULL, ContractDate date NOT NULL, SaleType varchar(10) NOT NULL,
        BuyerType varchar(20) NOT NULL, FinancingType varchar(15) NOT NULL, LeadSource varchar(20) NOT NULL,
        RealtorInvolved bit NOT NULL, InvestorAccount int NULL, RepEmployeeID int NOT NULL, RepSkill float NOT NULL,
        BasePrice decimal(12,2) NOT NULL, PlannedCloseDate date NOT NULL,
        CancelDate date NULL, CancelReasonID tinyint NULL, ClosingDate date NULL,
        SalesID int NULL, CustomerID int NULL,
        CONSTRAINT PK_wrk_Contract PRIMARY KEY (HomeID, ContractSeq));

    DECLARE @k tinyint = 1;
    WHILE @k <= 3
    BEGIN
        WITH cand AS (
            SELECT h.HomeID, h.CommunityID, h.DivisionID, h.CommunityType, h.IsModel, h.IsSpec, h.HomeModelID,
                   h.PlannedStart, h.PlannedCompletion, h.LotPremium,
                   CASE WHEN @k = 1 THEN h.FirstContractDate
                        ELSE DATEADD(DAY, CASE WHEN g.Gap > 360 THEN 360 ELSE g.Gap END, p.CancelDate) END AS ContractDate
            FROM gen.wrk_Home h
            LEFT JOIN gen.wrk_Contract p ON @k > 1 AND p.HomeID = h.HomeID AND p.ContractSeq = @k - 1
            OUTER APPLY (SELECT CAST((14 + gen.fn_Rand(@Seed, 6100 + @k, h.HomeID) * 110)
                                     / CASE WHEN mm.SalesIndex < 0.5 THEN 0.5 ELSE mm.SalesIndex END AS int) AS Gap
                         FROM gen.MarketMonth mm
                         WHERE p.CancelDate IS NOT NULL
                           AND mm.MonthStart = DATEFROMPARTS(YEAR(p.CancelDate), MONTH(p.CancelDate), 1)) g
            WHERE (@k = 1 AND h.FirstContractDate IS NOT NULL) OR (@k > 1 AND p.CancelDate IS NOT NULL)
        ), prof AS (
            SELECT c.*, r.U1, r.U2, r.U3, r.U4, r.U5, r.U6, r.U7, r.U8,
                   CASE WHEN c.IsModel = 1 THEN 'Model'
                        WHEN c.IsSpec = 1 OR c.PlannedStart <= c.ContractDate THEN 'Spec'
                        ELSE 'Presale' END AS SaleType,
                   CASE c.CommunityType
                        WHEN 'Active Adult'   THEN CASE WHEN r.U1 < 0.85 THEN 'Empty Nester' WHEN r.U1 < 0.95 THEN 'Relocation' ELSE 'Move-Up Buyer' END
                        WHEN 'Townhome'       THEN CASE WHEN r.U1 < 0.55 THEN 'First-Time Buyer' WHEN r.U1 < 0.65 THEN 'Move-Up Buyer'
                                                        WHEN r.U1 < 0.77 THEN 'Relocation' WHEN r.U1 < 0.85 THEN 'Empty Nester' ELSE 'Investor' END
                        WHEN 'Luxury Estates' THEN CASE WHEN r.U1 < 0.60 THEN 'Move-Up Buyer' WHEN r.U1 < 0.85 THEN 'Relocation'
                                                        WHEN r.U1 < 0.95 THEN 'Empty Nester' ELSE 'Investor' END
                        ELSE CASE WHEN r.U1 < 0.33 THEN 'First-Time Buyer' WHEN r.U1 < 0.73 THEN 'Move-Up Buyer'
                                  WHEN r.U1 < 0.85 THEN 'Relocation' WHEN r.U1 < 0.94 THEN 'Empty Nester' ELSE 'Investor' END
                   END AS BuyerType,
                   rep.EmployeeID AS RepEmployeeID, rep.SkillFactor AS RepSkill,
                   pr.BasePrice, mm.CancelRate
            FROM cand c
            CROSS APPLY gen.tvf_Rand8(@Seed, 6200 + @k, c.HomeID) r
            CROSS APPLY (SELECT TOP (1) ra.EmployeeID, ra.SkillFactor FROM gen.wrk_RepAssignment ra
                         WHERE ra.CommunityID = c.CommunityID
                         ORDER BY CASE WHEN ra.StartDate <= c.ContractDate AND (ra.EndDate IS NULL OR ra.EndDate >= c.ContractDate) THEN 0 ELSE 1 END,
                                  ra.RepSeq DESC) rep
            CROSS APPLY (SELECT TOP (1) ph.BasePrice FROM src.HomePriceHistory ph
                         WHERE ph.CommunityID = c.CommunityID AND ph.HomeModelID = c.HomeModelID
                         ORDER BY CASE WHEN ph.EffectiveDate <= c.ContractDate THEN 0 ELSE 1 END,
                                  CASE WHEN ph.EffectiveDate <= c.ContractDate THEN ph.EffectiveDate END DESC, ph.EffectiveDate) pr
            JOIN gen.MarketMonth mm ON mm.MonthStart = DATEFROMPARTS(YEAR(c.ContractDate), MONTH(c.ContractDate), 1)
            WHERE c.ContractDate <= @End
        ), fin AS (
            SELECT p.*,
                   CASE WHEN f.Fin = 'Conventional' AND p.BasePrice + p.LotPremium > 766550 THEN 'Jumbo' ELSE f.Fin END AS FinancingType,
                   CASE WHEN p.U3 < 0.30 THEN 'Website' WHEN p.U3 < 0.54 THEN 'Realtor' WHEN p.U3 < 0.68 THEN 'Zillow'
                        WHEN p.U3 < 0.81 THEN 'Walk-In' WHEN p.U3 < 0.90 THEN 'Referral' WHEN p.U3 < 0.97 THEN 'Social Media'
                        ELSE 'Event' END AS LeadSource,
                   CASE WHEN p.PlannedCompletion IS NULL OR p.ContractDate >= p.PlannedCompletion THEN DATEADD(DAY, 30, p.ContractDate)
                        WHEN DATEADD(DAY, 14, p.PlannedCompletion) < DATEADD(DAY, 30, p.ContractDate) THEN DATEADD(DAY, 30, p.ContractDate)
                        ELSE DATEADD(DAY, 14, p.PlannedCompletion) END AS PlannedCloseDate
            FROM prof p
            CROSS APPLY (SELECT CASE p.BuyerType
                    WHEN 'Investor'         THEN CASE WHEN p.U2 < 0.55 THEN 'Cash' ELSE 'Conventional' END
                    WHEN 'Empty Nester'     THEN CASE WHEN p.U2 < 0.30 THEN 'Cash' WHEN p.U2 < 0.95 THEN 'Conventional' ELSE 'VA' END
                    WHEN 'First-Time Buyer' THEN CASE WHEN p.U2 < 0.38 THEN 'FHA' WHEN p.U2 < 0.80 THEN 'Conventional'
                                                      WHEN p.U2 < 0.93 THEN 'VA' WHEN p.U2 < 0.97 THEN 'USDA' ELSE 'Cash' END
                    ELSE CASE WHEN p.U2 < 0.08 THEN 'Cash' WHEN p.U2 < 0.18 THEN 'FHA' WHEN p.U2 < 0.28 THEN 'VA' ELSE 'Conventional' END
                END AS Fin) f
        ), risk AS (
            SELECT f.*,
                   f.CancelRate
                   * CASE f.FinancingType WHEN 'FHA' THEN 1.35 WHEN 'USDA' THEN 1.30 WHEN 'VA' THEN 1.10 WHEN 'Jumbo' THEN 0.90
                                          WHEN 'Cash' THEN 0.45 ELSE 1.0 END
                   * CASE f.BuyerType WHEN 'First-Time Buyer' THEN 1.20 WHEN 'Move-Up Buyer' THEN 1.10 WHEN 'Relocation' THEN 1.10
                                      WHEN 'Empty Nester' THEN 0.80 ELSE 0.90 END
                   * CASE f.SaleType WHEN 'Presale' THEN 1.15 WHEN 'Spec' THEN 0.75 ELSE 0.30 END
                   / f.RepSkill
                   * CASE @k WHEN 1 THEN 1.0 WHEN 2 THEN 0.6 ELSE 0 END AS CancelProb,
                   CASE WHEN DATEDIFF(DAY, f.ContractDate, f.PlannedCloseDate) - 5 > 150 THEN 150
                        WHEN DATEDIFF(DAY, f.ContractDate, f.PlannedCloseDate) - 5 < 10  THEN 10
                        ELSE DATEDIFF(DAY, f.ContractDate, f.PlannedCloseDate) - 5 END AS CancelWindow
            FROM fin f
        )
        INSERT gen.wrk_Contract (HomeID, ContractSeq, ContractDate, SaleType, BuyerType, FinancingType, LeadSource, RealtorInvolved,
                                 InvestorAccount, RepEmployeeID, RepSkill, BasePrice, PlannedCloseDate, CancelDate, CancelReasonID)
        SELECT r.HomeID, @k, r.ContractDate, r.SaleType, r.BuyerType, r.FinancingType, r.LeadSource,
               CASE WHEN r.LeadSource = 'Realtor' OR r.U4 < 0.25 + CASE WHEN r.SaleType <> 'Presale' THEN 0.10 ELSE 0 END THEN 1 ELSE 0 END,
               CASE WHEN r.BuyerType = 'Investor' AND r.U5 < 0.6 THEN r.DivisionID * 10 + 1 + CAST(FLOOR(r.U5 / 0.6 * 3) AS int) END,
               r.RepEmployeeID, r.RepSkill, r.BasePrice, r.PlannedCloseDate,
               cx.CancelDate,
               CASE WHEN cx.CancelDate IS NOT NULL THEN rs.ReasonID END
        FROM risk r
        CROSS APPLY (SELECT CASE WHEN r.U6 < r.CancelProb
                                  AND DATEADD(DAY, 7 + CAST(r.U7 * (r.CancelWindow - 7) AS int), r.ContractDate) <= @End
                                 THEN DATEADD(DAY, 7 + CAST(r.U7 * (r.CancelWindow - 7) AS int), r.ContractDate) END AS CancelDate) cx
        OUTER APPLY (
            /* weighted cancellation reason; weights shift with the market and buyer profile */
            SELECT TOP (1) w.ReasonID
            FROM (SELECT v.ReasonID,
                         SUM(v.W) OVER (ORDER BY v.ReasonID ROWS UNBOUNDED PRECEDING) AS CumW,
                         SUM(v.W) OVER () AS TotW
                  FROM (VALUES
                        (1, 0.18 * CASE WHEN r.FinancingType IN ('FHA','USDA') OR r.BuyerType = 'First-Time Buyer' THEN 1.5 ELSE 1 END),
                        (2, CASE WHEN r.ContractDate BETWEEN '2022-04-01' AND '2023-06-30' THEN 0.35 ELSE 0.05 END),
                        (3, 0.12 * CASE WHEN r.BuyerType = 'Move-Up Buyer' THEN 2 ELSE 1 END),
                        (4, 0.14),
                        (5, 0.08 * CASE WHEN r.BuyerType = 'Relocation' THEN 2 ELSE 1 END),
                        (6, 0.07),
                        (7, CASE WHEN r.SaleType = 'Presale' AND r.ContractDate BETWEEN '2021-06-01' AND '2022-12-31' THEN 0.12 ELSE 0.04 END),
                        (8, CASE WHEN YEAR(r.ContractDate) = 2023 THEN 0.12 ELSE 0.06 END),
                        (9, CASE WHEN YEAR(r.ContractDate) IN (2023, 2024) THEN 0.15 ELSE 0.10 END),
                        (10, 0.06)) v(ReasonID, W)) w
            WHERE w.CumW >= r.U8 * w.TotW
            ORDER BY w.ReasonID) rs;

        SET @k += 1;
    END

    INSERT gen.GenerationLog (StepName, TargetTable, RowsAffected, StartedAt)
    VALUES ('Gen06_HomesAndContracts', 'gen.wrk_Home + gen.wrk_Contract',
            (SELECT COUNT(*) FROM gen.wrk_Home) + (SELECT COUNT(*) FROM gen.wrk_Contract), @t0);
END;
GO

/* ============================================================================
   Gen07 - construction schedule
   Each started home gets 8 milestones. Delay probability at each milestone =
   base + seasonal weather risk (winter in the Mountain/Midwest markets, storm
   season on the Gulf/Florida coasts) + supply-chain pressure (2021-2022) +
   the assigned trade partner's unreliability. Delays accumulate, push the
   completion date, and therefore the closing date.
   ============================================================================ */
CREATE OR ALTER PROCEDURE gen.usp_Gen07_Construction
    @Seed int
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @t0 datetime2(3) = SYSDATETIME(),
            @End date = (SELECT CAST(ConfigValue AS date) FROM gen.Config WHERE ConfigKey = 'DataEndDate');

    DROP TABLE IF EXISTS gen.wrk_HomeVendor, gen.wrk_Milestone;

    /* 1) Trade partner per home and vendor-performed cost category (weighted pick
          among vendors active in the division when the home starts) */
    SELECT ISNULL(h.HomeID, 0) AS HomeID, cc.CostCategoryID, v.VendorID
    INTO gen.wrk_HomeVendor
    FROM gen.wrk_Home h
    CROSS JOIN src.CostCategory cc
    CROSS APPLY (
        SELECT TOP (1) w.VendorID
        FROM (SELECT vp.VendorID,
                     SUM(vp.ShareWeight) OVER (ORDER BY vp.VendorID ROWS UNBOUNDED PRECEDING) AS CumW,
                     SUM(vp.ShareWeight) OVER () AS TotW
              FROM gen.wrk_VendorProfile vp
              WHERE vp.CostCategoryID = cc.CostCategoryID
                AND (vp.DivisionID = h.DivisionID OR (vp.DivisionID IS NULL AND cc.CostCode = '8000'))
                AND vp.ActiveFrom <= h.PlannedStart
                AND (vp.ActiveTo IS NULL OR vp.ActiveTo > h.PlannedStart)) w
        WHERE w.CumW >= gen.fn_Rand(@Seed, 7001, CAST(h.HomeID AS bigint) * 10 + cc.CostCategoryID) * w.TotW
        ORDER BY w.CumW) v
    WHERE h.PlannedStart IS NOT NULL AND cc.IsVendorPerformed = 1;
    CREATE UNIQUE CLUSTERED INDEX CX_wrk_HomeVendor ON gen.wrk_HomeVendor (HomeID, CostCategoryID);

    /* 2) Planned milestone dates and the delay (or small gain) at each milestone */
    WITH ms AS (
        SELECT ISNULL(h.HomeID, 0) AS HomeID, h.DivisionID, mt.MilestoneTypeID, mt.SequenceNumber, mt.RelatedCostCategoryID,
               DATEADD(DAY, CAST(ROUND(mt.StandardDayOffset * h.PlannedDays / 150.0, 0) AS int), h.PlannedStart) AS PlannedDate
        FROM gen.wrk_Home h
        CROSS JOIN src.MilestoneType mt
        WHERE h.PlannedStart IS NOT NULL
    ), riskc AS (
        SELECT ms.*,
               CASE WHEN MONTH(ms.PlannedDate) IN (12, 1, 2) THEN dp.WinterRisk
                    WHEN MONTH(ms.PlannedDate) BETWEEN 6 AND 10 THEN dp.StormRisk ELSE 0 END AS WeatherRisk,
               (mm.CycleTimeFactor - 1) * 0.45 AS SupplyRisk,
               CASE WHEN ms.MilestoneTypeID = 1 THEN 0 ELSE (1 - ISNULL(vp.Reliability, 0.95)) * 0.55 END AS VendorRisk,
               CASE WHEN ms.MilestoneTypeID IN (5, 7) THEN 0.05 WHEN ms.MilestoneTypeID = 1 THEN 0 ELSE 0.02 END AS InspectionRisk,
               r.U1, r.U2, r.U3, r.U4
        FROM ms
        JOIN gen.DivisionProfile dp ON dp.DivisionID = ms.DivisionID
        CROSS APPLY (SELECT TOP (1) x.CycleTimeFactor FROM gen.MarketMonth x
                     WHERE x.MonthStart <= ms.PlannedDate ORDER BY x.MonthStart DESC) mm
        LEFT JOIN gen.wrk_HomeVendor hv ON hv.HomeID = ms.HomeID AND hv.CostCategoryID = ms.RelatedCostCategoryID
        LEFT JOIN gen.wrk_VendorProfile vp ON vp.VendorID = hv.VendorID
        CROSS APPLY gen.tvf_Rand8(@Seed, 7002, CAST(ms.HomeID AS bigint) * 10 + ms.MilestoneTypeID) r
    ), dly AS (
        SELECT rc.*,
               CASE WHEN rc.MilestoneTypeID = 1 THEN 0.10 + rc.SupplyRisk / 2
                    ELSE 0.06 + rc.WeatherRisk + rc.SupplyRisk + rc.VendorRisk + rc.InspectionRisk END AS PDelay
        FROM riskc rc
    ), reason AS (
        SELECT d.*,
               CASE WHEN d.U1 >= d.PDelay THEN NULL
                    WHEN d.MilestoneTypeID = 1 THEN 'Permit Delay'
                    ELSE (SELECT TOP (1) v.Reason
                          FROM (SELECT v0.Reason, SUM(v0.W) OVER (ORDER BY v0.Ord ROWS UNBOUNDED PRECEDING) AS CumW, SUM(v0.W) OVER () AS TotW
                                FROM (VALUES (1, 'Weather', d.WeatherRisk + 0.01), (2, 'Material Shortage', d.SupplyRisk * 0.55 + 0.005),
                                             (3, 'Labor Shortage', d.SupplyRisk * 0.45 + 0.005), (4, 'Vendor Performance', d.VendorRisk + 0.005),
                                             (5, 'Inspection Failure', d.InspectionRisk + 0.005), (6, 'Design Change', 0.01)) v0(Ord, Reason, W)) v
                          WHERE v.CumW >= d.U2 * v.TotW ORDER BY v.CumW) END AS DelayReason
        FROM dly d
    )
    SELECT HomeID, MilestoneTypeID, SequenceNumber, PlannedDate, DelayReason,
           CASE DelayReason
                WHEN 'Weather'            THEN 2 + CAST(U3 * 11 AS int)
                WHEN 'Material Shortage'  THEN 4 + CAST(U3 * 21 AS int)
                WHEN 'Labor Shortage'     THEN 3 + CAST(U3 * 14 AS int)
                WHEN 'Vendor Performance' THEN 3 + CAST(U3 * 12 AS int)
                WHEN 'Inspection Failure' THEN 2 + CAST(U3 * 7 AS int)
                WHEN 'Design Change'      THEN 3 + CAST(U3 * 8 AS int)
                WHEN 'Permit Delay'       THEN 3 + CAST(U3 * 16 AS int)
                ELSE CASE WHEN MilestoneTypeID > 1 AND U4 < 0.12 THEN -(1 + CAST(U3 * 3 AS int)) ELSE 0 END   -- occasional early finish
           END AS StepDays
    INTO #ms
    FROM reason;

    SELECT m.*, SUM(m.StepDays) OVER (PARTITION BY m.HomeID ORDER BY m.SequenceNumber ROWS UNBOUNDED PRECEDING) AS CumDelay
    INTO gen.wrk_Milestone
    FROM #ms m;
    ALTER TABLE gen.wrk_Milestone ADD ProjectedDate date NULL;
    UPDATE gen.wrk_Milestone SET ProjectedDate = DATEADD(DAY, CumDelay, PlannedDate);
    CREATE UNIQUE CLUSTERED INDEX CX_wrk_Milestone ON gen.wrk_Milestone (HomeID, MilestoneTypeID);

    /* 3) Actual start (a permit delay pushes the start) and projected completion */
    UPDATE h
    SET ActualStart = DATEADD(DAY, p.StepDays, h.PlannedStart),
        ProjectedCompletion = c.ProjectedDate
    FROM gen.wrk_Home h
    JOIN gen.wrk_Milestone p ON p.HomeID = h.HomeID AND p.MilestoneTypeID = 1
    JOIN gen.wrk_Milestone c ON c.HomeID = h.HomeID AND c.MilestoneTypeID = 8;

    /* 4) Closing date for each home's live contract: after completion + walkthrough */
    UPDATE k
    SET ClosingDate = CASE WHEN DATEADD(DAY, 28, k.ContractDate) > DATEADD(DAY, 4 + CAST(gen.fn_Rand(@Seed, 7003, k.HomeID) * 17 AS int), h.ProjectedCompletion)
                           THEN DATEADD(DAY, 28, k.ContractDate)
                           ELSE DATEADD(DAY, 4 + CAST(gen.fn_Rand(@Seed, 7003, k.HomeID) * 17 AS int), h.ProjectedCompletion) END
    FROM gen.wrk_Contract k
    JOIN gen.wrk_Home h ON h.HomeID = k.HomeID
    WHERE k.CancelDate IS NULL;

    INSERT gen.GenerationLog (StepName, TargetTable, RowsAffected, StartedAt)
    VALUES ('Gen07_Construction', 'gen.wrk_Milestone + gen.wrk_HomeVendor',
            (SELECT COUNT(*) FROM gen.wrk_Milestone) + (SELECT COUNT(*) FROM gen.wrk_HomeVendor), @t0);
END;
GO

/* ============================================================================
   Gen08 - publish homes, customers, contracts and cancellations to src
   ============================================================================ */
CREATE OR ALTER PROCEDURE gen.usp_Gen08_PublishSales
    @Seed int
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @t0 datetime2(3) = SYSDATETIME(),
            @End date = (SELECT CAST(ConfigValue AS date) FROM gen.Config WHERE ConfigKey = 'DataEndDate');

    /* Homes - construction status as of the snapshot date */
    INSERT src.Home (HomeID, HomeCode, CommunityID, HomeModelID, LotNumber, StreetAddress, LotSizeSqFt, LotPremium, Elevation,
                     IsSpecHome, IsModelHome, ReleaseDate, ConstructionStartDate, PlannedCompletionDate, ActualCompletionDate,
                     ConstructionStatus, ListPrice, CreatedDate, ModifiedDate)
    SELECT h.HomeID,
           c.CommunityCode + '-L' + RIGHT('00' + CAST(h.LotNumber AS varchar(4)), 3),
           h.CommunityID, h.HomeModelID, h.LotNumber, h.StreetAddress, h.LotSizeSqFt, h.LotPremium, h.Elevation,
           h.IsSpec, h.IsModel, h.ReleaseDate,
           CASE WHEN h.ActualStart <= @End THEN h.ActualStart END,
           CASE WHEN h.ActualStart <= @End THEN h.PlannedCompletion END,
           CASE WHEN h.ActualStart <= @End AND h.ProjectedCompletion <= @End THEN h.ProjectedCompletion END,
           CASE WHEN h.ActualStart IS NULL OR h.ActualStart > @End THEN 'Not Started'
                WHEN h.ProjectedCompletion <= @End THEN 'Completed' ELSE 'Under Construction' END,
           NULL,
           DATEADD(HOUR, 8, CAST(h.ReleaseDate AS datetime2(3))),
           DATEADD(HOUR, 8, CAST(h.ReleaseDate AS datetime2(3)))     -- final value is set in Gen13
    FROM gen.wrk_Home h
    JOIN src.Community c ON c.CommunityID = h.CommunityID;

    /* Construction milestones for started homes: planned dates always, actual
       dates once reached. DelayReason explains the NEW delay at that step;
       DelayDays (computed) is the cumulative slip versus plan. */
    INSERT src.ConstructionMilestone (MilestoneID, HomeID, MilestoneTypeID, PlannedDate, ActualDate, DelayReason, CreatedDate, ModifiedDate)
    SELECT ROW_NUMBER() OVER (ORDER BY m.HomeID, m.MilestoneTypeID), m.HomeID, m.MilestoneTypeID, m.PlannedDate,
           CASE WHEN m.ProjectedDate <= @End THEN m.ProjectedDate END,
           CASE WHEN m.ProjectedDate <= @End AND m.StepDays > 0 THEN m.DelayReason END,
           DATEADD(HOUR, 7, CAST(DATEADD(DAY, -45, h.PlannedStart) AS datetime2(3))),
           DATEADD(HOUR, 17, CAST(CASE WHEN m.ProjectedDate <= @End THEN m.ProjectedDate ELSE DATEADD(DAY, -45, h.PlannedStart) END AS datetime2(3)))
    FROM gen.wrk_Milestone m
    JOIN gen.wrk_Home h ON h.HomeID = m.HomeID
    WHERE h.ActualStart <= @End;

    /* Customer numbering: investor accounts first (they buy several homes), then one
       new customer per contract in contract-date order. */
    SELECT InvestorAccount, MIN(ContractDate) AS FirstDate,
           CAST(ROW_NUMBER() OVER (ORDER BY InvestorAccount) AS int) AS CustomerID
    INTO #inv
    FROM gen.wrk_Contract WHERE InvestorAccount IS NOT NULL
    GROUP BY InvestorAccount;

    DECLARE @InvCount int = (SELECT COUNT(*) FROM #inv);

    UPDATE k SET CustomerID = i.CustomerID
    FROM gen.wrk_Contract k JOIN #inv i ON i.InvestorAccount = k.InvestorAccount;

    UPDATE k SET CustomerID = x.rn + @InvCount
    FROM gen.wrk_Contract k
    JOIN (SELECT HomeID, ContractSeq, CAST(ROW_NUMBER() OVER (ORDER BY ContractDate, HomeID, ContractSeq) AS int) AS rn
          FROM gen.wrk_Contract WHERE InvestorAccount IS NULL) x
      ON x.HomeID = k.HomeID AND x.ContractSeq = k.ContractSeq;

    UPDATE k SET SalesID = x.rn
    FROM gen.wrk_Contract k
    JOIN (SELECT HomeID, ContractSeq, CAST(ROW_NUMBER() OVER (ORDER BY ContractDate, HomeID, ContractSeq) AS int) AS rn
          FROM gen.wrk_Contract) x
      ON x.HomeID = k.HomeID AND x.ContractSeq = k.ContractSeq;

    /* Customers. A buyer who has closed gets the new home address in the CRM;
       everyone else keeps the address they had when they signed. */
    WITH cust AS (
        SELECT k.CustomerID, MIN(k.ContractDate) AS FirstContract, MAX(k.BuyerType) AS BuyerType, MAX(k.LeadSource) AS LeadSource,
               MAX(h.DivisionID) AS DivisionID, MAX(CASE WHEN k.ClosingDate <= @End THEN k.HomeID END) AS ClosedHomeID,
               MAX(CASE WHEN k.ClosingDate <= @End THEN k.ClosingDate END) AS ClosingDate,
               MAX(CASE WHEN k.InvestorAccount IS NOT NULL THEN 1 ELSE 0 END) AS IsInvestor
        FROM gen.wrk_Contract k JOIN gen.wrk_Home h ON h.HomeID = k.HomeID
        GROUP BY k.CustomerID
    )
    INSERT src.Customer (CustomerID, CustomerNumber, FirstName, LastName, Email, Phone, AddressLine1, City, StateCode, ZipCode,
                         BuyerType, LeadSource, BirthYear, CreatedDate, ModifiedDate)
    SELECT cu.CustomerID, 'C' + RIGHT('000000' + CAST(cu.CustomerID AS varchar(10)), 6),
           fn.Name, ln.Name,
           CASE WHEN r.U3 < 0.05 THEN NULL       -- some buyers never gave an e-mail address
                ELSE LOWER(fn.Name + '.' + ln.Name) + '.' + CAST(cu.CustomerID AS varchar(10))
                     + CASE WHEN r.U4 < 0.5 THEN '@example.com' WHEN r.U4 < 0.8 THEN '@example.net' ELSE '@example.org' END END,
           CASE WHEN r.U5 < 0.04 THEN NULL
                ELSE '(' + dp.AreaCode + ') 555-01' + RIGHT('0' + CAST(CAST(r.U6 * 100 AS int) AS varchar(3)), 2) END,
           CASE WHEN cu.IsInvestor = 0 AND cu.ClosedHomeID IS NOT NULL THEN hh.StreetAddress
                ELSE CAST(1000 + CAST(r.U7 * 8999 AS int) AS nvarchar(10)) + N' ' + st.Name + N' Street' END,
           CASE WHEN cu.IsInvestor = 0 AND cu.ClosedHomeID IS NOT NULL THEN hc.City ELSE dc.CityName END,
           CASE WHEN cu.IsInvestor = 0 AND cu.ClosedHomeID IS NOT NULL THEN hc.StateCode ELSE dc.StateCode END,
           CASE WHEN cu.IsInvestor = 0 AND cu.ClosedHomeID IS NOT NULL THEN hc.ZipCode
                ELSE dc.ZipPrefix + RIGHT('0' + CAST(CAST(r.U8 * 100 AS int) AS varchar(3)), 2) END,
           CASE WHEN cu.IsInvestor = 1 THEN 'Investor' WHEN cu.BuyerType = 'Investor' THEN 'Investor' ELSE cu.BuyerType END,
           CASE WHEN cu.IsInvestor = 1 THEN 'Referral' ELSE cu.LeadSource END,
           CASE WHEN r.U1 < 0.06 THEN NULL
                ELSE CAST(CASE cu.BuyerType WHEN 'First-Time Buyer' THEN 1985 + r.U2 * 16 WHEN 'Move-Up Buyer' THEN 1968 + r.U2 * 22
                                            WHEN 'Empty Nester' THEN 1948 + r.U2 * 20 WHEN 'Relocation' THEN 1965 + r.U2 * 30
                                            ELSE 1955 + r.U2 * 35 END AS smallint) END,
           DATEADD(MINUTE, 600 + CAST(r.U6 * 420 AS int), CAST(cu.FirstContract AS datetime2(3))),
           DATEADD(MINUTE, 600 + CAST(r.U6 * 420 AS int), CAST(COALESCE(CASE WHEN cu.IsInvestor = 0 THEN cu.ClosingDate END, cu.FirstContract) AS datetime2(3)))
    FROM cust cu
    CROSS APPLY gen.tvf_Rand8(@Seed, 8001, cu.CustomerID) r
    JOIN gen.FirstName fn ON fn.ID = 1 + CAST(FLOOR(gen.fn_Rand(@Seed, 8002, cu.CustomerID) * 180) AS int)
    JOIN gen.LastName  ln ON ln.ID = 1 + CAST(FLOOR(gen.fn_Rand(@Seed, 8003, cu.CustomerID) * 190) AS int)
    JOIN gen.DivisionProfile dp ON dp.DivisionID = cu.DivisionID
    JOIN gen.DivisionCity dc ON dc.DivisionID = cu.DivisionID AND dc.CitySeq = 1 + CAST(FLOOR(gen.fn_Rand(@Seed, 8004, cu.CustomerID) * 4) AS int)
    JOIN gen.StreetName st ON st.ID = 1 + CAST(FLOOR(gen.fn_Rand(@Seed, 8005, cu.CustomerID) * 60) AS int)
    LEFT JOIN src.Home hh ON hh.HomeID = cu.ClosedHomeID
    LEFT JOIN src.Community hc ON hc.CommunityID = hh.CommunityID;

    /* Contracts (options and incentives are filled in by Gen09 after design selections) */
    INSERT src.SalesTransaction (SalesID, ContractNumber, HomeID, CustomerID, SalesRepEmployeeID, ContractDate, SaleType, BasePrice,
                                 LotPremium, OptionsAmount, IncentiveAmount, FinancingType, RealtorInvolved, EarnestMoneyAmount,
                                 ScheduledClosingDate, ActualClosingDate, SaleStatus, CreatedDate, ModifiedDate)
    SELECT k.SalesID,
           'SC-' + CAST(YEAR(k.ContractDate) AS varchar(4)) + '-' + RIGHT('000000' + CAST(k.SalesID AS varchar(10)), 6),
           k.HomeID, k.CustomerID, k.RepEmployeeID, k.ContractDate, k.SaleType, k.BasePrice, h.LotPremium, 0, 0,
           k.FinancingType, k.RealtorInvolved,
           -- earnest money: ~1.5% for presales, 1% otherwise, doubled for cash buyers, min $2,500
           CAST(CASE WHEN em.Amt < 2500 THEN 2500 ELSE em.Amt END AS decimal(10,2)),
           k.PlannedCloseDate,
           CASE WHEN k.ClosingDate <= @End THEN k.ClosingDate END,
           CASE WHEN k.CancelDate IS NOT NULL THEN 'Cancelled' WHEN k.ClosingDate <= @End THEN 'Closed' ELSE 'Pending' END,
           DATEADD(MINUTE, 600 + CAST(gen.fn_Rand(@Seed, 8010, k.SalesID) * 420 AS int), CAST(k.ContractDate AS datetime2(3))),
           DATEADD(MINUTE, 600 + CAST(gen.fn_Rand(@Seed, 8010, k.SalesID) * 420 AS int), CAST(k.ContractDate AS datetime2(3)))
    FROM gen.wrk_Contract k
    JOIN gen.wrk_Home h ON h.HomeID = k.HomeID
    CROSS APPLY (SELECT ROUND((k.BasePrice + h.LotPremium) * CASE WHEN k.SaleType = 'Presale' THEN 0.015 ELSE 0.010 END
                              * CASE WHEN k.FinancingType = 'Cash' THEN 2 ELSE 1 END, -2) AS Amt) em;

    INSERT src.SalesCancellation (CancellationID, SalesID, CancellationDate, CancellationReasonID, DepositRefundAmount,
                                  DepositForfeitedAmount, Notes, CreatedDate, ModifiedDate)
    SELECT ROW_NUMBER() OVER (ORDER BY k.CancelDate, k.SalesID), k.SalesID, k.CancelDate, k.CancelReasonID, 0, 0, NULL,
           DATEADD(HOUR, 15, CAST(k.CancelDate AS datetime2(3))), DATEADD(HOUR, 15, CAST(k.CancelDate AS datetime2(3)))
    FROM gen.wrk_Contract k
    WHERE k.CancelDate IS NOT NULL;

    INSERT gen.GenerationLog (StepName, TargetTable, RowsAffected, StartedAt)
    VALUES ('Gen08_PublishSales', 'src.Home + Customer + SalesTransaction + SalesCancellation',
            (SELECT COUNT(*) FROM src.Home) + (SELECT COUNT(*) FROM src.Customer)
          + (SELECT COUNT(*) FROM src.SalesTransaction) + (SELECT COUNT(*) FROM src.SalesCancellation)
          + (SELECT COUNT(*) FROM src.ConstructionMilestone), @t0);
END;
GO
