/* =============================================================================
   Script  : 03_Fictional_Data_Generation/02_Generate_Master_Data.sql
   Purpose : Generator procedures for reference and master data.
               gen.usp_Gen01_ReferenceData   regions, divisions, lookups, option catalog, floor plans
               gen.usp_Gen02_Communities     communities and the plans offered in each
               gen.usp_Gen03_Employees       org chart, including sales reps with turnover
               gen.usp_Gen04_Vendors         trade partners (with hidden reliability profiles)
               gen.usp_Gen05_PriceHistory    effective-dated base prices per community/plan
   Notes   : Every random draw comes from gen.fn_Rand / gen.tvf_Rand8 keyed by the
             entity id, so the output is identical on every run for a given seed.
             Work tables (gen.wrk_*) keep generator-only attributes (e.g. a vendor's
             reliability) that a real source system would never store.
   ============================================================================= */
USE Homebuilding_Analytics;
GO
SET NOCOUNT ON;
GO

/* ============================================================================
   Reset: remove all generated source rows (child tables first) so the
   generator can be re-run from scratch. Only touches src and the generator log.
   ============================================================================ */
CREATE OR ALTER PROCEDURE gen.usp_ResetSourceData
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DELETE src.HomeInventory;        DELETE src.ConstructionMilestone; DELETE src.ConstructionCost;
    DELETE src.PurchaseOrder;        DELETE src.CustomerPayment;       DELETE src.DesignSelection;
    DELETE src.SalesCancellation;    DELETE src.SalesTransaction;      DELETE src.Customer;
    DELETE src.Home;                 DELETE src.HomePriceHistory;      DELETE src.CommunityHomeModel;
    DELETE src.SalesRepresentative;  DELETE src.Vendor;                DELETE src.Employee;
    DELETE src.Community;            DELETE src.HomeModel;             DELETE src.DesignOption;
    DELETE src.DesignOptionCategory; DELETE src.MilestoneType;         DELETE src.CostCategory;
    DELETE src.PaymentType;          DELETE src.CancellationReason;    DELETE src.Division;
    DELETE src.Region;
    TRUNCATE TABLE gen.GenerationLog;
END;
GO

/* ============================================================================
   Gen01 - reference data
   ============================================================================ */
CREATE OR ALTER PROCEDURE gen.usp_Gen01_ReferenceData
    @Seed int
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @t0 datetime2(3) = SYSDATETIME(),
            @Stamp datetime2(3) = '2019-11-15T09:00:00';   -- source applications went live

    INSERT src.Region (RegionID, RegionCode, RegionName, CreatedDate, ModifiedDate)
    VALUES (1,'TEX',N'Texas',@Stamp,@Stamp), (2,'SOE',N'Southeast',@Stamp,@Stamp), (3,'FLA',N'Florida',@Stamp,@Stamp),
           (4,'MTN',N'Mountain West',@Stamp,@Stamp), (5,'MWP',N'Midwest & Plains',@Stamp,@Stamp);

    INSERT src.Division (DivisionID, DivisionCode, DivisionName, RegionID, MarketCity, StateCode, TimeZone,
                         EstablishedDate, IsActive, CreatedDate, ModifiedDate)
    SELECT DivisionID, DivisionCode, DivisionName, RegionID, MarketCity, StateCode, TimeZone,
           EstablishedDate, 1, @Stamp, @Stamp
    FROM gen.DivisionProfile;

    INSERT src.CostCategory (CostCategoryID, CostCode, CategoryName, IsVendorPerformed, SortOrder, CreatedDate, ModifiedDate)
    VALUES (1,'1000',N'Land & Lot',0,1,@Stamp,@Stamp),
           (2,'2000',N'Permits & Fees',0,2,@Stamp,@Stamp),
           (3,'3000',N'Site Work & Foundation',1,3,@Stamp,@Stamp),
           (4,'4000',N'Framing & Structure',1,4,@Stamp,@Stamp),
           (5,'5000',N'Exterior & Roofing',1,5,@Stamp,@Stamp),
           (6,'6000',N'Mechanical, Electrical & Plumbing',1,6,@Stamp,@Stamp),
           (7,'7000',N'Interior Finishes',1,7,@Stamp,@Stamp),
           (8,'8000',N'Options & Upgrades',1,8,@Stamp,@Stamp);

    -- Day offsets are for a standard 150-day schedule and are scaled per home.
    INSERT src.MilestoneType (MilestoneTypeID, MilestoneCode, MilestoneName, SequenceNumber, StandardDayOffset,
                              ConstructionPhase, RelatedCostCategoryID, CreatedDate, ModifiedDate)
    VALUES (1,'PERMIT',  N'Permit Issued',                     10, -21,'Pre-Construction',2,@Stamp,@Stamp),
           (2,'FOUND',   N'Foundation Complete',               20,  20,'Foundation',      3,@Stamp,@Stamp),
           (3,'FRAME',   N'Framing Complete',                  30,  50,'Framing',         4,@Stamp,@Stamp),
           (4,'DRYIN',   N'Dried-In (Roof & Windows)',         40,  62,'Framing',         5,@Stamp,@Stamp),
           (5,'MEP',     N'MEP Rough-In Passed',               50,  80,'Rough-In',        6,@Stamp,@Stamp),
           (6,'DRYWALL', N'Drywall Complete',                  60, 100,'Finishes',        7,@Stamp,@Stamp),
           (7,'FINAL',   N'Final Inspection Passed',           70, 140,'Completion',      7,@Stamp,@Stamp),
           (8,'COMPLETE',N'Construction Complete (CO Issued)', 80, 150,'Completion',      8,@Stamp,@Stamp);

    INSERT src.CancellationReason (CancellationReasonID, ReasonCode, ReasonName, ReasonCategory, CreatedDate, ModifiedDate)
    VALUES ( 1,'FIN-DENY', N'Financing Denied',               'Financial',      @Stamp,@Stamp),
           ( 2,'RATE',     N'Interest Rate Increase',         'Market',         @Stamp,@Stamp),
           ( 3,'HOMESALE', N'Could Not Sell Existing Home',   'Financial',      @Stamp,@Stamp),
           ( 4,'REMORSE',  N'Buyer Remorse',                  'Personal',       @Stamp,@Stamp),
           ( 5,'RELOC',    N'Job Relocation',                 'Personal',       @Stamp,@Stamp),
           ( 6,'FAMILY',   N'Divorce or Family Change',       'Personal',       @Stamp,@Stamp),
           ( 7,'DELAY',    N'Construction Delays',            'Builder-Related',@Stamp,@Stamp),
           ( 8,'APPRAISAL',N'Appraisal Gap',                  'Financial',      @Stamp,@Stamp),
           ( 9,'OTHERHOME',N'Purchased Another Home',         'Market',         @Stamp,@Stamp),
           (10,'OTHER',    N'Other / Not Disclosed',          'Personal',       @Stamp,@Stamp);

    INSERT src.PaymentType (PaymentTypeID, PaymentTypeCode, PaymentTypeName, CashFlowDirection, CreatedDate, ModifiedDate)
    VALUES (1,'EMD',N'Earnest Money Deposit',1,@Stamp,@Stamp),
           (2,'ODP',N'Option Deposit',       1,@Stamp,@Stamp),
           (3,'COP',N'Change Order Payment', 1,@Stamp,@Stamp),
           (4,'CLS',N'Closing Funds',        1,@Stamp,@Stamp),
           (5,'REF',N'Deposit Refund',      -1,@Stamp,@Stamp);

    INSERT src.DesignOptionCategory (OptionCategoryID, CategoryCode, CategoryName, CreatedDate, ModifiedDate)
    VALUES (1,'FLR',N'Flooring',@Stamp,@Stamp),            (2,'CAB',N'Cabinetry',@Stamp,@Stamp),
           (3,'CTR',N'Countertops & Backsplash',@Stamp,@Stamp),(4,'APP',N'Appliances',@Stamp,@Stamp),
           (5,'ELE',N'Lighting & Electrical',@Stamp,@Stamp),(6,'PLM',N'Plumbing Fixtures',@Stamp,@Stamp),
           (7,'STR',N'Structural',@Stamp,@Stamp),          (8,'EXT',N'Exterior & Landscape',@Stamp,@Stamp),
           (9,'TEC',N'Smart Home & Technology',@Stamp,@Stamp),(10,'OUT',N'Outdoor Living',@Stamp,@Stamp);

    /* Option catalog. Weight = relative popularity used only by the generator. */
    DROP TABLE IF EXISTS gen.OptionWeight;
    CREATE TABLE gen.OptionWeight (OptionID smallint NOT NULL PRIMARY KEY, Weight float NOT NULL);

    DECLARE @opt TABLE (Seq int IDENTITY(1,1), Code varchar(10), Name nvarchar(80), Cat char(3), UOM varchar(10),
                        Price decimal(10,2), Cost decimal(10,2), IsStructural bit, Weight float);
    INSERT @opt (Code, Name, Cat, UOM, Price, Cost, IsStructural, Weight) VALUES
     ('FLR-01',N'Luxury Vinyl Plank - Main Living Areas','FLR','Package',4800,2700,0,9),
     ('FLR-02',N'Engineered Hardwood - Main Living Areas','FLR','Package',9500,5600,0,5),
     ('FLR-03',N'Upgraded Carpet and Pad - Bedrooms','FLR','Package',2200,1250,0,6),
     ('FLR-04',N'Porcelain Tile - Wet Areas','FLR','Package',3100,1750,0,6),
     ('FLR-05',N'Wood-Look Tile - Whole Home','FLR','Package',8200,4800,0,3),
     ('FLR-06',N'Hardwood Stairs and Landing','FLR','Package',3400,2000,0,3),
     ('FLR-07',N'Herringbone Tile Entry','FLR','Package',1900,1050,0,2),
     ('FLR-08',N'Waterproof LVP - Bedrooms','FLR','Package',3600,2050,0,4),
     ('CAB-01',N'Kitchen Cabinet Upgrade - Level 2','CAB','Package',6500,3700,0,8),
     ('CAB-02',N'Kitchen Cabinet Upgrade - Level 3','CAB','Package',11800,6900,0,4),
     ('CAB-03',N'42-inch Upper Cabinets with Crown','CAB','Package',2900,1600,0,6),
     ('CAB-04',N'Kitchen Island Extension','CAB','Package',3200,1800,0,4),
     ('CAB-05',N'Soft-Close Drawers and Doors','CAB','Package',1450,700,0,7),
     ('CAB-06',N'Pull-Out Trash and Spice Racks','CAB','Package',650,300,0,6),
     ('CAB-07',N'Bathroom Vanity Upgrade','CAB','Each',1800,1000,0,5),
     ('CAB-08',N'Mudroom Bench and Lockers','CAB','Package',2600,1500,0,3),
     ('CAB-09',N'Butler''s Pantry Cabinetry','CAB','Package',4900,2850,0,2),
     ('CTR-01',N'Quartz Countertops - Kitchen','CTR','Package',4900,2750,0,9),
     ('CTR-02',N'Granite Countertops - Level 2','CTR','Package',3600,2050,0,5),
     ('CTR-03',N'Quartzite Countertops - Kitchen','CTR','Package',8700,5200,0,2),
     ('CTR-04',N'Quartz Countertops - Bathrooms','CTR','Package',2700,1500,0,6),
     ('CTR-05',N'Waterfall Island Edge','CTR','Package',2300,1300,0,3),
     ('CTR-06',N'Full-Height Kitchen Backsplash','CTR','Package',2100,1150,0,5),
     ('CTR-07',N'Designer Tile Backsplash','CTR','Package',1400,750,0,7),
     ('APP-01',N'Stainless Appliance Package - Level 2','APP','Package',3900,2800,0,8),
     ('APP-02',N'Professional Gas Range and Hood','APP','Package',6800,4900,0,3),
     ('APP-03',N'Double Wall Oven','APP','Package',2900,2050,0,4),
     ('APP-04',N'Built-In Refrigerator','APP','Package',7400,5600,0,2),
     ('APP-05',N'Gas Cooktop Conversion','APP','Package',1600,1000,0,4),
     ('APP-06',N'Beverage Refrigerator','APP','Package',1700,1150,0,3),
     ('APP-07',N'Quiet-Series Dishwasher','APP','Package',950,650,0,5),
     ('ELE-01',N'Recessed Can Light','ELE','Each',175,80,0,9),
     ('ELE-02',N'Pendant Light Prewire','ELE','Each',145,65,0,6),
     ('ELE-03',N'Ceiling Fan Prewire','ELE','Each',160,70,0,7),
     ('ELE-04',N'Under-Cabinet LED Lighting','ELE','Package',1150,600,0,6),
     ('ELE-05',N'Upgraded Light Fixture Package','ELE','Package',2400,1300,0,5),
     ('ELE-06',N'240V EV Charger Outlet in Garage','ELE','Package',850,420,0,6),
     ('ELE-07',N'Additional Electrical Outlet','ELE','Each',120,50,0,5),
     ('ELE-08',N'Exterior Soffit Lighting','ELE','Package',1850,980,0,3),
     ('PLM-01',N'Upgraded Faucet Package','PLM','Package',1300,700,0,7),
     ('PLM-02',N'Frameless Glass Shower Enclosure','PLM','Package',2400,1350,0,6),
     ('PLM-03',N'Freestanding Soaking Tub','PLM','Package',3800,2200,0,4),
     ('PLM-04',N'Tankless Water Heater','PLM','Package',2900,1700,0,6),
     ('PLM-05',N'Water Softener Loop','PLM','Package',650,300,0,5),
     ('PLM-06',N'Pot Filler Faucet','PLM','Package',900,480,0,2),
     ('PLM-07',N'Laundry Utility Sink','PLM','Package',1100,580,0,4),
     ('PLM-08',N'Dual Showerheads - Primary Bath','PLM','Package',1600,850,0,3),
     ('STR-01',N'Extended Covered Patio','STR','Package',9800,5900,1,7),
     ('STR-02',N'Additional Bedroom in Lieu of Flex Room','STR','Package',12500,7600,1,4),
     ('STR-03',N'Study with French Doors','STR','Package',6200,3700,1,6),
     ('STR-04',N'3-Car Garage Extension','STR','Package',14500,8900,1,3),
     ('STR-05',N'Bonus Room over Garage','STR','Package',22000,13500,1,2),
     ('STR-06',N'Extended Primary Suite','STR','Package',11200,6800,1,3),
     ('STR-07',N'10-ft Ceilings Upgrade','STR','Package',8400,5000,1,2),
     ('STR-08',N'Sliding Glass Wall System','STR','Package',13900,8600,1,2),
     ('STR-09',N'Covered Front Porch Upgrade','STR','Package',5600,3300,1,3),
     ('EXT-01',N'Stone Elevation Package','EXT','Package',7600,4600,0,4),
     ('EXT-02',N'8-ft Front Door Upgrade','EXT','Package',2200,1250,0,5),
     ('EXT-03',N'Full-Perimeter Gutters','EXT','Package',2300,1350,0,6),
     ('EXT-04',N'Upgraded Garage Door','EXT','Package',1900,1100,0,5),
     ('EXT-05',N'Premium Landscape Package','EXT','Package',4800,2800,0,4),
     ('EXT-06',N'Full Yard Sod and Irrigation','EXT','Package',3900,2250,0,5),
     ('EXT-07',N'Cedar Privacy Fence Upgrade','EXT','Package',3600,2150,0,4),
     ('EXT-08',N'Exterior Paint Color Upgrade','EXT','Package',1100,550,0,3),
     ('TEC-01',N'Smart Home Automation Package','TEC','Package',2800,1600,0,6),
     ('TEC-02',N'Structured Wiring and Mesh Wi-Fi','TEC','Package',1650,850,0,6),
     ('TEC-03',N'Video Doorbell and Smart Locks','TEC','Package',950,520,0,7),
     ('TEC-04',N'Whole-Home Audio Prewire','TEC','Package',2100,1150,0,3),
     ('TEC-05',N'Security System Prewire','TEC','Package',750,360,0,6),
     ('TEC-06',N'Solar-Ready Conduit','TEC','Package',1200,650,0,3),
     ('TEC-07',N'Media Wall Prewire','TEC','Package',650,320,0,4),
     ('OUT-01',N'Outdoor Kitchen Rough-In','OUT','Package',4200,2500,0,3),
     ('OUT-02',N'Gas Stub for Grill','OUT','Package',900,450,0,6),
     ('OUT-03',N'Patio Ceiling Fan and Lighting','OUT','Package',1350,700,0,5),
     ('OUT-04',N'Extended Paver Patio','OUT','Package',5900,3500,0,3),
     ('OUT-05',N'Outdoor Fireplace','OUT','Package',8800,5300,0,2),
     ('OUT-06',N'Pool Equipment Prewire','OUT','Package',1500,800,0,2),
     ('OUT-07',N'Pergola Package','OUT','Package',6400,3800,0,2);

    INSERT src.DesignOption (OptionID, OptionCode, OptionName, OptionCategoryID, UnitOfMeasure, StandardPrice, StandardCost,
                             IsStructural, IsActive, CreatedDate, ModifiedDate)
    SELECT o.Seq, o.Code, o.Name, c.OptionCategoryID, o.UOM, o.Price, o.Cost, o.IsStructural, 1, @Stamp, @Stamp
    FROM @opt o JOIN src.DesignOptionCategory c ON c.CategoryCode = o.Cat;

    INSERT gen.OptionWeight (OptionID, Weight) SELECT Seq, Weight FROM @opt;

    /* Floor plans: five series. A few plans were introduced recently (only newer
       communities can offer them) and a few were retired. */
    INSERT src.HomeModel (HomeModelID, ModelCode, ModelName, Series, SquareFeet, Bedrooms, Bathrooms, Stories, GarageSpaces,
                          IntroducedDate, RetiredDate, IsActive, CreatedDate, ModifiedDate)
    SELECT m.ID, 'PLN-' + CAST(m.ID AS varchar(4)), N'The ' + m.Name, m.Series, m.SqFt, m.Beds, m.Baths, m.Stories, m.Garage,
           m.Intro, m.Retired, CASE WHEN m.Retired IS NULL THEN 1 ELSE 0 END,
           DATEADD(DAY, -30, CAST(m.Intro AS datetime2(3))), CAST(COALESCE(m.Retired, m.Intro) AS datetime2(3))
    FROM (VALUES
     (101,N'Alder Row','Townhome',1480,3,2.5,2,2,'2018-01-15',NULL),(102,N'Birch Row','Townhome',1560,3,2.5,2,2,'2018-01-15',NULL),
     (103,N'Cove Row','Townhome',1640,3,2.5,2,2,'2018-01-15',NULL),  (104,N'Dune Row','Townhome',1720,3,2.5,2,2,'2019-06-01',NULL),
     (105,N'Easton Row','Townhome',1860,4,3.0,3,2,'2021-03-01',NULL),(106,N'Fenwick Row','Townhome',1980,4,3.5,3,2,'2023-02-01',NULL),
     (201,N'Aspen','Classic',1650,3,2.0,1,2,'2017-06-01',NULL),      (202,N'Bradford','Classic',1820,3,2.0,1,2,'2017-06-01',NULL),
     (203,N'Carlisle','Classic',1950,4,2.0,1,2,'2017-06-01','2023-06-30'),(204,N'Dalton','Classic',2100,4,2.5,1,2,'2017-06-01',NULL),
     (205,N'Ellison','Classic',2240,4,2.5,2,2,'2017-06-01',NULL),    (206,N'Fairview','Classic',2380,4,3.0,2,2,'2018-03-01',NULL),
     (207,N'Grayson','Classic',2510,4,3.0,2,2,'2018-03-01',NULL),    (208,N'Hartwell','Classic',2640,5,3.0,2,2,'2018-03-01','2024-03-31'),
     (209,N'Irving','Classic',2800,5,3.5,2,3,'2021-09-01',NULL),     (210,N'Juniper','Classic',2950,5,3.5,2,3,'2023-05-01',NULL),
     (301,N'Kensington','Signature',2700,4,3.0,1,3,'2017-06-01',NULL),(302,N'Laurel','Signature',2880,4,3.5,1,3,'2017-06-01',NULL),
     (303,N'Magnolia','Signature',3050,4,3.5,2,3,'2017-06-01',NULL), (304,N'Northgate','Signature',3200,5,4.0,2,3,'2018-08-01',NULL),
     (305,N'Oakmont','Signature',3350,5,4.0,2,3,'2018-08-01',NULL),  (306,N'Prescott','Signature',3500,5,4.5,2,3,'2018-08-01','2023-12-31'),
     (307,N'Quincy','Signature',3650,5,4.5,2,3,'2020-10-01',NULL),   (308,N'Redbud','Signature',3800,5,4.5,2,3,'2021-06-01',NULL),
     (309,N'Sterling','Signature',3950,5,5.0,2,3,'2022-04-01',NULL), (310,N'Thornton','Signature',4150,6,5.0,2,3,'2024-01-15',NULL),
     (401,N'Ashford','Estate',4200,5,5.0,2,3,'2017-06-01',NULL),     (402,N'Belmont','Estate',4450,5,5.5,2,3,'2017-06-01',NULL),
     (403,N'Castlewood','Estate',4700,5,5.5,2,4,'2018-05-01',NULL),  (404,N'Davenport','Estate',5000,6,6.0,2,4,'2019-02-01',NULL),
     (405,N'Everly','Estate',5300,6,6.5,2,4,'2021-11-01',NULL),      (406,N'Fairhaven','Estate',5650,6,7.0,2,4,'2023-09-01',NULL),
     (501,N'Sage','Villa',1600,2,2.0,1,2,'2018-01-15',NULL),         (502,N'Tamarind','Villa',1780,2,2.0,1,2,'2018-01-15',NULL),
     (503,N'Umber','Villa',1950,3,2.0,1,2,'2019-04-01',NULL),        (504,N'Verbena','Villa',2150,3,2.5,1,2,'2022-02-01',NULL)
    ) m(ID, Name, Series, SqFt, Beds, Baths, Stories, Garage, Intro, Retired);

    INSERT gen.GenerationLog (StepName, TargetTable, RowsAffected, StartedAt)
    SELECT 'Gen01_ReferenceData', 'src reference tables',
           (SELECT COUNT(*) FROM src.Region) + (SELECT COUNT(*) FROM src.Division) + (SELECT COUNT(*) FROM src.CostCategory)
         + (SELECT COUNT(*) FROM src.MilestoneType) + (SELECT COUNT(*) FROM src.CancellationReason) + (SELECT COUNT(*) FROM src.PaymentType)
         + (SELECT COUNT(*) FROM src.DesignOptionCategory) + (SELECT COUNT(*) FROM src.DesignOption) + (SELECT COUNT(*) FROM src.HomeModel),
           @t0;
END;
GO

/* ============================================================================
   Gen02 - communities and plans offered
   Each division opens its communities in sequence between 2020 and 2025, so
   every market has a mix of sold-out, mature and newly opened communities.
   ============================================================================ */
CREATE OR ALTER PROCEDURE gen.usp_Gen02_Communities
    @Seed int
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @t0 datetime2(3) = SYSDATETIME();

    DROP TABLE IF EXISTS gen.wrk_Community;

    WITH combos AS (
        SELECT a.Word AS WordA, b.Word AS WordB, ROW_NUMBER() OVER (ORDER BY a.WordID, b.WordID) AS ComboID
        FROM gen.CommunityWordA a CROSS JOIN gen.CommunityWordB b
        WHERE b.Word NOT LIKE a.Word + N'%' AND a.Word NOT LIKE b.Word + N'%'      -- avoid "Spring Springs"
    ), names AS (
        SELECT WordA + N' ' + WordB AS CommunityName,
               ROW_NUMBER() OVER (ORDER BY gen.fn_Rand(@Seed, 2001, ComboID), ComboID) AS NameRank
        FROM combos
    ), slots AS (
        SELECT dp.DivisionID, dp.DivisionCode, dp.CommunityCount, n.n AS Seq,
               ROW_NUMBER() OVER (ORDER BY dp.DivisionID, n.n) AS CommunityID
        FROM gen.DivisionProfile dp
        JOIN gen.Numbers n ON n.n BETWEEN 1 AND dp.CommunityCount
    )
    SELECT ISNULL(CAST(s.CommunityID AS int), 0) AS CommunityID, s.DivisionID, s.DivisionCode, s.Seq, s.CommunityCount,
           nm.CommunityName, r.U1, r.U2, r.U3, r.U4, r.U5, r.U6, r.U7, r.U8
    INTO #base
    FROM slots s
    JOIN names nm ON nm.NameRank = s.CommunityID
    CROSS APPLY gen.tvf_Rand8(@Seed, 2002, s.CommunityID) r;

    SELECT b.CommunityID, b.DivisionID, b.DivisionCode, CAST(b.Seq AS tinyint) AS Seq, b.CommunityName, t.CommunityType,
           -- the first two communities per division are already selling in early 2020; the rest open through
           -- mid-2026, weighted toward later years as the company expands
           CASE WHEN b.Seq = 1 THEN DATEADD(DAY, CAST(b.U2 * 60 AS int), CAST('2020-01-06' AS date))
                WHEN b.Seq = 2 THEN DATEADD(DAY, CAST(b.U2 * 120 AS int), CAST('2020-03-02' AS date))
                ELSE DATEADD(DAY, CAST(POWER(((b.Seq - 3) + 0.85 * b.U2) / (b.CommunityCount - 2), 0.75) * 2150 AS int), CAST('2020-07-06' AS date))
           END AS OpenDate,
           l.TotalLots,
           CAST(CASE WHEN t.CommunityType = 'Townhome' OR l.TotalLots < 60 THEN 1 ELSE 2 END AS tinyint) AS ModelCount,
           -- expected contracts per month at a neutral market (demand index = 1)
           CASE t.CommunityType WHEN 'Single-Family' THEN 1.7 WHEN 'Townhome' THEN 2.0 WHEN 'Active Adult' THEN 1.3 ELSE 0.7 END
               * dp.DemandFactor * (0.75 + 0.5 * b.U4) AS Absorption,
           CASE t.CommunityType WHEN 'Single-Family' THEN 1.0 WHEN 'Townhome' THEN 1.2 WHEN 'Active Adult' THEN 0.8 ELSE 0.45 END AS SpecAdj,
           0.92 + 0.18 * b.U8 AS PremiumFactor,                                       -- community price positioning
           -0.015 + 0.05 * gen.fn_Rand(@Seed, 2004, b.CommunityID) AS DriftPerYear,   -- extra appreciation of popular communities
           dc.CityName, dc.StateCode,
           CAST(dc.ZipPrefix + RIGHT('0' + CAST(CAST(FLOOR(b.U6 * 100) AS int) AS varchar(3)), 2) AS char(5)) AS ZipCode,
           CAST(ROUND(CASE t.CommunityType WHEN 'Single-Family' THEN 40 + b.U7 * 55  WHEN 'Townhome' THEN 150 + b.U7 * 125
                                           WHEN 'Active Adult'  THEN 175 + b.U7 * 150 ELSE 110 + b.U7 * 130 END / 5.0, 0) * 5 AS decimal(8,2)) AS HOAMonthlyFee
    INTO gen.wrk_Community
    FROM #base b
    JOIN gen.DivisionProfile dp ON dp.DivisionID = b.DivisionID
    JOIN gen.DivisionCity dc ON dc.DivisionID = b.DivisionID AND dc.CitySeq = 1 + CAST(FLOOR(b.U5 * 4) AS int)
    CROSS APPLY (SELECT CASE WHEN b.Seq = 1 OR b.U1 < 0.62 THEN 'Single-Family'
                             WHEN b.U1 < 0.78 THEN 'Townhome'
                             WHEN b.U1 < 0.89 THEN 'Active Adult'
                             ELSE 'Luxury Estates' END AS CommunityType) t
    CROSS APPLY (SELECT CAST(CASE t.CommunityType WHEN 'Single-Family' THEN 42 + b.U3 * 36 WHEN 'Townhome' THEN 50 + b.U3 * 38
                                                  WHEN 'Active Adult'  THEN 38 + b.U3 * 30 ELSE 20 + b.U3 * 16 END AS smallint) AS TotalLots) l;

    CREATE UNIQUE CLUSTERED INDEX CX_wrk_Community ON gen.wrk_Community (CommunityID);

    INSERT src.Community (CommunityID, CommunityCode, CommunityName, DivisionID, City, StateCode, ZipCode, CommunityType,
                          OpenDate, CloseOutDate, TotalLots, HOAMonthlyFee, CommunityStatus, CreatedDate, ModifiedDate)
    SELECT CommunityID, DivisionCode + '-' + RIGHT('0' + CAST(Seq AS varchar(3)), 2), CommunityName, DivisionID, CityName, StateCode,
           ZipCode, CommunityType, OpenDate, NULL, TotalLots, HOAMonthlyFee, 'Active',
           DATEADD(DAY, -180, CAST(OpenDate AS datetime2(3))), DATEADD(HOUR, 9, CAST(OpenDate AS datetime2(3)))
    FROM gen.wrk_Community;

    /* Plans offered: series depend on the community type; plans must be
       introduced before (and not retired before) the community opens. */
    WITH elig AS (
        SELECT c.CommunityID, c.CommunityType, c.OpenDate, hm.HomeModelID, hm.Series, dp.PriceIndex,
               ROW_NUMBER() OVER (PARTITION BY c.CommunityID, hm.Series
                                  ORDER BY gen.fn_Rand(@Seed, 2005, c.CommunityID * 1000 + hm.HomeModelID), hm.HomeModelID) AS rn
        FROM gen.wrk_Community c
        JOIN gen.DivisionProfile dp ON dp.DivisionID = c.DivisionID
        JOIN src.HomeModel hm ON hm.IntroducedDate <= c.OpenDate AND (hm.RetiredDate IS NULL OR hm.RetiredDate > c.OpenDate)
        WHERE (c.CommunityType = 'Single-Family'  AND hm.Series IN ('Classic','Signature'))
           OR (c.CommunityType = 'Townhome'       AND hm.Series = 'Townhome')
           OR (c.CommunityType = 'Active Adult'   AND (hm.Series = 'Villa' OR (hm.Series = 'Classic' AND hm.SquareFeet <= 2000)))
           OR (c.CommunityType = 'Luxury Estates' AND (hm.Series = 'Estate' OR (hm.Series = 'Signature' AND hm.SquareFeet >= 3500)))
    )
    INSERT src.CommunityHomeModel (CommunityID, HomeModelID, AddedDate, IsActive, CreatedDate, ModifiedDate)
    SELECT CommunityID, HomeModelID, DATEADD(DAY, -60, OpenDate), 1,
           DATEADD(DAY, -60, CAST(OpenDate AS datetime2(3))), DATEADD(DAY, -60, CAST(OpenDate AS datetime2(3)))
    FROM elig
    WHERE rn <= CASE
        WHEN CommunityType = 'Single-Family'  AND Series = 'Classic'   THEN CASE WHEN PriceIndex >= 1.10 THEN 3 ELSE 4 END
        WHEN CommunityType = 'Single-Family'  AND Series = 'Signature' THEN CASE WHEN PriceIndex >= 1.10 THEN 3 ELSE 2 END
        WHEN CommunityType = 'Townhome'                                THEN 4
        WHEN CommunityType = 'Active Adult'   AND Series = 'Villa'     THEN 4
        WHEN CommunityType = 'Active Adult'   AND Series = 'Classic'   THEN 1
        WHEN CommunityType = 'Luxury Estates' AND Series = 'Estate'    THEN 4
        WHEN CommunityType = 'Luxury Estates' AND Series = 'Signature' THEN 2 END;

    INSERT gen.GenerationLog (StepName, TargetTable, RowsAffected, StartedAt)
    VALUES ('Gen02_Communities', 'src.Community + src.CommunityHomeModel',
            (SELECT COUNT(*) FROM src.Community) + (SELECT COUNT(*) FROM src.CommunityHomeModel), @t0);
END;
GO

/* ============================================================================
   Gen03 - employees (self-referencing org chart) and sales representatives
   ============================================================================ */
CREATE OR ALTER PROCEDURE gen.usp_Gen03_Employees
    @Seed int
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @t0 datetime2(3) = SYSDATETIME(),
            @End date = (SELECT CAST(ConfigValue AS date) FROM gen.Config WHERE ConfigKey = 'DataEndDate');

    DROP TABLE IF EXISTS gen.wrk_RepAssignment;

    /* 1) Sales coverage: one rep per community; about a third of reps leave and
          are replaced (one-week overlap for the hand-off). SkillFactor later
          drives option upsell, discounting and cancellations. */
    SELECT c.CommunityID, c.DivisionID,
           DATEADD(DAY, -(30 + CAST(r.U1 * 120 AS int)), c.OpenDate) AS StartDate,
           CASE WHEN r.U2 < 0.35 AND DATEADD(DAY, 270 + CAST(r.U3 * 600 AS int), c.OpenDate) < DATEADD(DAY, -30, @End)
                THEN DATEADD(DAY, 270 + CAST(r.U3 * 600 AS int), c.OpenDate) END AS EndDate,
           0.80 + 0.40 * r.U4 AS Skill1, 0.80 + 0.40 * r.U5 AS Skill2
    INTO #rep
    FROM gen.wrk_Community c
    CROSS APPLY gen.tvf_Rand8(@Seed, 3001, c.CommunityID) r;

    CREATE TABLE gen.wrk_RepAssignment (
        CommunityID int NOT NULL, RepSeq tinyint NOT NULL, DivisionID smallint NOT NULL,
        EmployeeID int NULL, StartDate date NOT NULL, EndDate date NULL, SkillFactor float NOT NULL,
        CONSTRAINT PK_wrk_RepAssignment PRIMARY KEY (CommunityID, RepSeq));
    INSERT gen.wrk_RepAssignment (CommunityID, RepSeq, DivisionID, StartDate, EndDate, SkillFactor)
    SELECT CommunityID, 1, DivisionID, StartDate, EndDate, Skill1 FROM #rep
    UNION ALL
    SELECT CommunityID, 2, DivisionID, DATEADD(DAY, -7, EndDate), NULL, Skill2 FROM #rep WHERE EndDate IS NOT NULL;

    /* 2) Roles and reporting lines */
    DECLARE @Role TABLE (RoleCode varchar(6) PRIMARY KEY, JobTitle nvarchar(60), Department varchar(30),
                         RoleLevel tinyint, ManagerRole varchar(6) NULL, Scope varchar(10));
    INSERT @Role VALUES
     ('CEO',  N'Chief Executive Officer',          'Executive',     1, NULL,   'Corp'),
     ('CFO',  N'Chief Financial Officer',          'Finance',       2, 'CEO',  'Corp'),
     ('COO',  N'Chief Operating Officer',          'Executive',     2, 'CEO',  'Corp'),
     ('CSMO', N'Chief Sales & Marketing Officer',  'Sales',         2, 'CEO',  'Corp'),
     ('VPCON',N'VP of Construction Operations',    'Construction',  3, 'COO',  'Corp'),
     ('VPPUR',N'VP of Purchasing',                 'Purchasing',    3, 'COO',  'Corp'),
     ('VPCX', N'VP of Customer Care',              'Customer Care', 3, 'COO',  'Corp'),
     ('CTRL', N'Corporate Controller',             'Finance',       3, 'CFO',  'Corp'),
     ('BIDIR',N'Director of Business Intelligence','Analytics',     3, 'CFO',  'Corp'),
     ('DSDIR',N'Director of Design Studios',       'Design Studio', 3, 'CSMO', 'Corp'),
     ('RP',   N'Region President',                 'Executive',     3, 'COO',  'Region'),
     ('DP',   N'Division President',               'Executive',     4, 'RP',   'Division'),
     ('SM',   N'Sales Manager',                    'Sales',         5, 'DP',   'Division'),
     ('CM',   N'Construction Manager',             'Construction',  5, 'DP',   'Division'),
     ('PM',   N'Purchasing Manager',               'Purchasing',    5, 'DP',   'Division'),
     ('DSM',  N'Design Studio Manager',            'Design Studio', 5, 'DP',   'Division'),
     ('CCM',  N'Customer Care Manager',            'Customer Care', 5, 'DP',   'Division'),
     ('DC',   N'Division Controller',              'Finance',       5, 'DP',   'Division'),
     ('FS',   N'Field Superintendent',             'Construction',  6, 'CM',   'Division'),
     ('DCN',  N'Design Consultant',                'Design Studio', 6, 'DSM',  'Division'),
     ('PA',   N'Purchasing Agent',                 'Purchasing',    6, 'PM',   'Division'),
     ('CCO',  N'Closing Coordinator',              'Sales',         6, 'SM',   'Division'),
     ('WR',   N'Warranty Representative',          'Customer Care', 6, 'CCM',  'Division'),
     ('SR',   N'Sales Representative',             'Sales',         6, 'SM',   'Community');

    CREATE TABLE #pos (RoleCode varchar(6) NOT NULL, RoleLevel tinyint NOT NULL, RegionID tinyint NULL, DivisionID smallint NULL,
                       CommunityID int NULL, RepSeq tinyint NULL, Seq int NOT NULL, FixedHire date NULL, FixedEnd date NULL);

    INSERT #pos (RoleCode, RoleLevel, Seq) SELECT RoleCode, RoleLevel, 1 FROM @Role WHERE Scope = 'Corp';
    INSERT #pos (RoleCode, RoleLevel, RegionID, Seq) SELECT DISTINCT 'RP', 3, RegionID, 1 FROM gen.DivisionProfile;
    INSERT #pos (RoleCode, RoleLevel, RegionID, DivisionID, Seq)
    SELECT ro.RoleCode, ro.RoleLevel, dp.RegionID, dp.DivisionID, 1
    FROM gen.DivisionProfile dp CROSS JOIN @Role ro
    WHERE ro.Scope = 'Division' AND ro.RoleLevel IN (4, 5);
    -- field and office staff scale with the number of communities in the division
    INSERT #pos (RoleCode, RoleLevel, RegionID, DivisionID, Seq)
    SELECT ro.RoleCode, ro.RoleLevel, dp.RegionID, dp.DivisionID, n.n
    FROM gen.DivisionProfile dp CROSS JOIN @Role ro
    JOIN gen.Numbers n ON n.n BETWEEN 1 AND CASE ro.RoleCode WHEN 'FS'  THEN CEILING(dp.CommunityCount * 1.2)
                                                          WHEN 'DCN' THEN 2 + dp.CommunityCount / 4
                                                          WHEN 'PA'  THEN 1 + dp.CommunityCount / 5
                                                          WHEN 'CCO' THEN 1
                                                          WHEN 'WR'  THEN 1 + dp.CommunityCount / 5 END
    WHERE ro.Scope = 'Division' AND ro.RoleLevel = 6;
    INSERT #pos (RoleCode, RoleLevel, RegionID, DivisionID, CommunityID, RepSeq, Seq, FixedHire, FixedEnd)
    SELECT 'SR', 6, dp.RegionID, ra.DivisionID, ra.CommunityID, ra.RepSeq, 1, ra.StartDate, ra.EndDate
    FROM gen.wrk_RepAssignment ra JOIN gen.DivisionProfile dp ON dp.DivisionID = ra.DivisionID;

    SELECT p.*, CAST(ROW_NUMBER() OVER (ORDER BY p.RoleLevel, ISNULL(p.RegionID, 0), ISNULL(p.DivisionID, 0), p.RoleCode,
                                                  ISNULL(p.CommunityID, 0), ISNULL(p.RepSeq, 0), p.Seq) AS int) AS EmployeeID
    INTO #emp FROM #pos p;

    SELECT e.EmployeeID, e.RoleCode, e.RoleLevel, e.RegionID, e.DivisionID, e.CommunityID, e.RepSeq,
           ro.JobTitle, ro.Department, mgr.EmployeeID AS ManagerEmployeeID,
           fn.Name AS FirstName, ln.Name AS LastName,
           COALESCE(e.FixedHire,
               CASE WHEN e.RoleCode = 'CEO' THEN CAST('2008-01-07' AS date)
                    WHEN e.RoleCode = 'RP'  THEN DATEADD(DAY, CAST(r.U3 * 2500 AS int), CAST('2010-01-04' AS date))
                    WHEN e.RoleLevel <= 3   THEN DATEADD(DAY, CAST(r.U3 * 2900 AS int), CAST('2008-03-03' AS date))
                    WHEN e.RoleLevel = 4    THEN DATEADD(DAY, -CAST(r.U3 * 1500 AS int), CAST('2019-06-28' AS date))
                    WHEN e.RoleLevel = 5    THEN DATEADD(DAY, CAST(r.U3 * 2550 AS int), CAST('2013-01-07' AS date))
                    ELSE DATEADD(DAY, CAST(r.U3 * 4200 AS int), CAST('2015-01-05' AS date)) END) AS HireDate,
           e.FixedEnd, r.U4 AS rTerm, r.U5 AS rTermDate, r.U6 AS rLeave, r.U7 AS rPhone
    INTO #emp2
    FROM #emp e
    JOIN @Role ro ON ro.RoleCode = e.RoleCode
    CROSS APPLY gen.tvf_Rand8(@Seed, 3002, e.EmployeeID) r
    JOIN gen.FirstName fn ON fn.ID = 1 + CAST(FLOOR(r.U1 * 180) AS int)
    JOIN gen.LastName  ln ON ln.ID = 1 + CAST(FLOOR(r.U2 * 190) AS int)
    OUTER APPLY (SELECT TOP (1) m.EmployeeID FROM #emp m
                 WHERE m.RoleCode = ro.ManagerRole
                   AND (   (m.RegionID IS NULL AND m.DivisionID IS NULL)          -- corporate manager
                        OR (m.RoleCode = 'RP' AND m.RegionID = e.RegionID)        -- region president
                        OR (m.DivisionID = e.DivisionID))                         -- same division
                 ORDER BY m.EmployeeID) mgr;

    /* Terminations: reps follow their coverage window; ~8% of other field/office
       staff have left. Leadership is stable. */
    SELECT e.*,
           CASE WHEN e.RoleCode = 'SR' THEN e.FixedEnd
                WHEN e.RoleLevel = 6 AND e.rTerm < 0.08 AND DATEADD(DAY, 120, e.HireDate) < @End
                     THEN DATEADD(DAY, 120 + CAST(e.rTermDate * DATEDIFF(DAY, DATEADD(DAY, 120, e.HireDate), @End) AS int), e.HireDate)
           END AS TerminationDate
    INTO #emp3 FROM #emp2 e;

    DECLARE @lvl tinyint = 1;
    WHILE @lvl <= 6      -- insert level by level so every manager exists before the direct reports
    BEGIN
        INSERT src.Employee (EmployeeID, EmployeeNumber, FirstName, LastName, Email, Phone, JobTitle, Department, DivisionID,
                             ManagerEmployeeID, HireDate, TerminationDate, EmploymentStatus, CreatedDate, ModifiedDate)
        SELECT e.EmployeeID, 'E' + RIGHT('00000' + CAST(e.EmployeeID AS varchar(10)), 5), e.FirstName, e.LastName,
               LOWER(e.FirstName + '.' + e.LastName) + '.' + CAST(e.EmployeeID AS varchar(10)) + '@havenmarkhomes.example',
               '(' + ISNULL(dp.AreaCode, '713') + ') 555-01' + RIGHT('0' + CAST(CAST(e.rPhone * 100 AS int) AS varchar(3)), 2),
               e.JobTitle, e.Department, e.DivisionID, e.ManagerEmployeeID, e.HireDate, e.TerminationDate,
               CASE WHEN e.TerminationDate IS NOT NULL THEN 'Terminated'
                    WHEN e.RoleLevel = 6 AND e.RoleCode <> 'SR' AND e.rLeave < 0.012 THEN 'On Leave'
                    ELSE 'Active' END,
               DATEADD(HOUR, 9, CAST(e.HireDate AS datetime2(3))),
               DATEADD(HOUR, 9, CAST(COALESCE(e.TerminationDate, e.HireDate) AS datetime2(3)))
        FROM #emp3 e
        LEFT JOIN gen.DivisionProfile dp ON dp.DivisionID = e.DivisionID
        WHERE e.RoleLevel = @lvl;
        SET @lvl += 1;
    END

    UPDATE ra SET EmployeeID = e.EmployeeID
    FROM gen.wrk_RepAssignment ra
    JOIN #emp3 e ON e.RoleCode = 'SR' AND e.CommunityID = ra.CommunityID AND e.RepSeq = ra.RepSeq;

    INSERT src.SalesRepresentative (EmployeeID, PrimaryCommunityID, CommissionRate, AnnualUnitQuota, LicenseNumber, CreatedDate, ModifiedDate)
    SELECT e.EmployeeID, e.CommunityID,
           CAST(0.0100 + 0.0025 * FLOOR(r.U1 * 7) AS decimal(5,4)),          -- 1.00% .. 2.50%
           CAST(18 + FLOOR(r.U2 * 25) AS smallint),
           'RE-' + c.StateCode + '-' + RIGHT('000000' + CAST(100000 + e.EmployeeID * 37 AS varchar(10)), 6),
           DATEADD(HOUR, 10, CAST(e.HireDate AS datetime2(3))), DATEADD(HOUR, 10, CAST(e.HireDate AS datetime2(3)))
    FROM #emp3 e
    JOIN src.Community c ON c.CommunityID = e.CommunityID
    CROSS APPLY gen.tvf_Rand8(@Seed, 3003, e.EmployeeID) r
    WHERE e.RoleCode = 'SR';

    INSERT gen.GenerationLog (StepName, TargetTable, RowsAffected, StartedAt)
    VALUES ('Gen03_Employees', 'src.Employee + src.SalesRepresentative',
            (SELECT COUNT(*) FROM src.Employee) + (SELECT COUNT(*) FROM src.SalesRepresentative), @t0);
END;
GO

/* ============================================================================
   Gen04 - vendors (trade partners)
   2-3 local vendors per division per trade, plus a few national suppliers for
   options. Reliability and cost factors are hidden in gen.wrk_VendorProfile and
   later drive schedule delays and cost overruns, which is what the vendor
   performance analysis should be able to detect.
   ============================================================================ */
CREATE OR ALTER PROCEDURE gen.usp_Gen04_Vendors
    @Seed int
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @t0 datetime2(3) = SYSDATETIME(),
            @End date = (SELECT CAST(ConfigValue AS date) FROM gen.Config WHERE ConfigKey = 'DataEndDate');

    DROP TABLE IF EXISTS gen.wrk_VendorProfile;

    CREATE TABLE #slot (DivisionID smallint NULL, CostCategoryID tinyint NOT NULL, CostCode char(4) NOT NULL, VendorSeq int NOT NULL);
    INSERT #slot
    SELECT dp.DivisionID, cc.CostCategoryID, cc.CostCode, n.n
    FROM gen.DivisionProfile dp
    CROSS JOIN src.CostCategory cc
    JOIN gen.Numbers n ON n.n BETWEEN 1 AND 2 + CASE WHEN gen.fn_Rand(@Seed, 4001, dp.DivisionID * 10 + cc.CostCategoryID) < 0.5 THEN 1 ELSE 0 END
    WHERE cc.IsVendorPerformed = 1;
    INSERT #slot SELECT NULL, cc.CostCategoryID, cc.CostCode, n.n
    FROM src.CostCategory cc JOIN gen.Numbers n ON n.n BETWEEN 1 AND 3 WHERE cc.CostCode = '8000';

    SELECT ISNULL(CAST(ROW_NUMBER() OVER (ORDER BY ISNULL(s.DivisionID, 99), s.CostCategoryID, s.VendorSeq) AS int), 0) AS VendorID, s.*
    INTO #v FROM #slot s;

    SELECT v.VendorID, v.DivisionID, v.CostCategoryID, v.CostCode, v.VendorSeq,
           p.IsPoor,
           CASE WHEN p.IsPoor = 1 THEN 0.60 + 0.15 * r.U2 ELSE 0.86 + 0.13 * r.U2 END AS Reliability,
           0.96 + 0.07 * r.U3 + CASE WHEN p.IsPoor = 1 THEN 0.03 ELSE 0 END    AS CostFactor,
           0.5 + r.U4                                                            AS ShareWeight,
           a.ActiveFrom,
           CASE WHEN p.IsPoor = 1 AND v.VendorSeq > 1 AND r.U7 < 0.5 AND a.ActiveFrom < '2022-01-01'
                     AND DATEADD(DAY, CAST(r.U8 * 600 AS int), CAST('2024-06-01' AS date)) <= @End
                THEN DATEADD(DAY, CAST(r.U8 * 600 AS int), CAST('2024-06-01' AS date)) END AS ActiveTo,
           r.U1, r.U5, r.U6
    INTO gen.wrk_VendorProfile
    FROM #v v
    CROSS APPLY gen.tvf_Rand8(@Seed, 4002, v.VendorID) r
    CROSS APPLY (SELECT CASE WHEN v.VendorSeq > 1 AND r.U1 < 0.14 THEN 1 ELSE 0 END AS IsPoor) p
    CROSS APPLY (SELECT CASE WHEN v.VendorSeq = 1 OR r.U5 >= 0.25
                             THEN DATEADD(DAY, -(400 + CAST(r.U6 * 2000 AS int)), CAST('2020-01-01' AS date))
                             ELSE DATEADD(DAY, CAST(r.U6 * 1500 AS int), CAST('2021-01-01' AS date)) END AS ActiveFrom) a;

    CREATE UNIQUE CLUSTERED INDEX CX_wrk_VendorProfile ON gen.wrk_VendorProfile (VendorID);

    WITH named AS (
        SELECT vp.*, dp.MarketCity, dp.StateCode AS DivState, dp.AreaCode,
               pf.Word + N' ' + tw.Word + N' ' + sx.Suffix AS BaseName,
               fn.Name AS CFirst, ln.Name AS CLast, r.U1 AS rTerms, r.U2 AS rIns, r.U3 AS rPhone, r.U4 AS rHQ
        FROM gen.wrk_VendorProfile vp
        CROSS APPLY gen.tvf_Rand8(@Seed, 4003, vp.VendorID) r
        JOIN gen.VendorPrefix pf ON pf.ID = 1 + CAST(FLOOR(r.U5 * 30) AS int)
        CROSS APPLY (SELECT Word FROM (SELECT Word, ROW_NUMBER() OVER (ORDER BY ID) AS rn
                                      FROM gen.VendorTradeWord WHERE CostCode = vp.CostCode) t
                     WHERE t.rn = 1 + CAST(FLOOR(r.U6 * 4) AS int)) tw
        CROSS APPLY (SELECT Suffix FROM (VALUES (1,N'LLC'),(2,N'Inc.'),(3,N'Co.'),(4,N'Group'),(5,N'Services'),(6,N'Contractors')) s(i, Suffix)
                     WHERE s.i = 1 + CAST(FLOOR(r.U7 * 6) AS int)) sx
        JOIN gen.FirstName fn ON fn.ID = 1 + CAST(FLOOR(r.U8 * 180) AS int)
        JOIN gen.LastName  ln ON ln.ID = 1 + CAST(FLOOR(gen.fn_Rand(@Seed, 4004, vp.VendorID) * 190) AS int)
        LEFT JOIN gen.DivisionProfile dp ON dp.DivisionID = vp.DivisionID
    ), dedup AS (
        SELECT n.*, ROW_NUMBER() OVER (PARTITION BY n.BaseName ORDER BY n.VendorID) AS NameRn FROM named n
    )
    INSERT src.Vendor (VendorID, VendorNumber, VendorName, PrimaryCostCategoryID, DivisionID, ContactName, Phone, Email, City, StateCode,
                       PaymentTerms, InsuranceExpirationDate, OnboardedDate, IsActive, CreatedDate, ModifiedDate)
    SELECT d.VendorID, 'V' + RIGHT('0000' + CAST(d.VendorID AS varchar(10)), 4),
           CASE WHEN d.NameRn = 1 THEN d.BaseName
                ELSE d.BaseName + N' - ' + ISNULL(d.MarketCity, N'National') + CASE WHEN d.NameRn > 2 THEN N' ' + CAST(d.NameRn AS nvarchar(3)) ELSE N'' END END,
           d.CostCategoryID, d.DivisionID, d.CFirst + N' ' + d.CLast,
           '(' + ISNULL(d.AreaCode, '800') + ') 555-01' + RIGHT('0' + CAST(CAST(d.rPhone * 100 AS int) AS varchar(3)), 2),
           'office.v' + RIGHT('0000' + CAST(d.VendorID AS varchar(10)), 4) + '@vendors.example',
           ISNULL(d.MarketCity, CASE WHEN d.rHQ < 0.5 THEN N'Atlanta' ELSE N'Dallas' END),
           ISNULL(d.DivState,   CASE WHEN d.rHQ < 0.5 THEN 'GA' ELSE 'TX' END),
           CASE WHEN d.rTerms < 0.15 THEN 'Net 15' WHEN d.rTerms < 0.75 THEN 'Net 30' WHEN d.rTerms < 0.95 THEN 'Net 45' ELSE 'Net 60' END,
           DATEADD(DAY, -60 + CAST(d.rIns * 460 AS int), @End),     -- some certificates have lapsed (compliance check)
           d.ActiveFrom, CASE WHEN d.ActiveTo IS NULL THEN 1 ELSE 0 END,
           DATEADD(HOUR, 11, CAST(d.ActiveFrom AS datetime2(3))),
           DATEADD(HOUR, 11, CAST(COALESCE(d.ActiveTo, d.ActiveFrom) AS datetime2(3)))
    FROM dedup d;

    INSERT gen.GenerationLog (StepName, TargetTable, RowsAffected, StartedAt)
    VALUES ('Gen04_Vendors', 'src.Vendor', (SELECT COUNT(*) FROM src.Vendor), @t0);
END;
GO

/* ============================================================================
   Gen05 - base price history per community and plan
   Starting price = sq ft x series $/sf x regional index x community positioning,
   then follows the market price index. Builders don't reprice every month, so a
   change happens with a probability that rises when the market moves quickly
   (2021-2022). Unchanged prices are filtered out so every row is a real change.
   ============================================================================ */
CREATE OR ALTER PROCEDURE gen.usp_Gen05_PriceHistory
    @Seed int
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @t0 datetime2(3) = SYSDATETIME(),
            @End date = (SELECT CAST(ConfigValue AS date) FROM gen.Config WHERE ConfigKey = 'DataEndDate');
    DECLARE @EndMonth date = DATEFROMPARTS(YEAR(@End), MONTH(@End), 1);

    DROP TABLE IF EXISTS gen.wrk_CommunityPlanPrice;

    SELECT chm.CommunityID, chm.HomeModelID, c.DivisionID, c.OpenDate, wc.DriftPerYear,
           hm.SquareFeet * sp.PricePerSqFt * dp.PriceIndex * wc.PremiumFactor
               * (0.98 + 0.05 * gen.fn_Rand(@Seed, 5001, chm.CommunityID * 1000 + chm.HomeModelID)) AS Base2020
    INTO gen.wrk_CommunityPlanPrice
    FROM src.CommunityHomeModel chm
    JOIN src.Community c        ON c.CommunityID = chm.CommunityID
    JOIN gen.wrk_Community wc   ON wc.CommunityID = chm.CommunityID
    JOIN src.HomeModel hm       ON hm.HomeModelID = chm.HomeModelID
    JOIN gen.SeriesProfile sp   ON sp.Series = hm.Series
    JOIN gen.DivisionProfile dp ON dp.DivisionID = c.DivisionID;

    CREATE UNIQUE CLUSTERED INDEX CX_wrk_CommunityPlanPrice ON gen.wrk_CommunityPlanPrice (CommunityID, HomeModelID);

    WITH cand AS (
        SELECT p.CommunityID, p.HomeModelID, p.DivisionID, p.OpenDate, m.MonthStart,
               ROW_NUMBER() OVER (PARTITION BY p.CommunityID, p.HomeModelID ORDER BY m.MonthStart) AS MonthSeq,
               p.Base2020 * m.PriceIndex * (1 + p.DriftPerYear * DATEDIFF(DAY, p.OpenDate, m.MonthStart) / 365.25) AS RawPrice,
               ABS(m.PriceIndex / m3.PriceIndex - 1) AS Momentum,
               m.CostIndex / m3.CostIndex - 1        AS CostMomentum,
               r.U1 AS rChange, r.U2 AS rDay, r.U3 AS rReason, r.U4 AS rNoise
        FROM gen.wrk_CommunityPlanPrice p
        JOIN gen.MarketMonth m  ON m.MonthStart BETWEEN DATEFROMPARTS(YEAR(p.OpenDate), MONTH(p.OpenDate), 1) AND @EndMonth
        JOIN gen.MarketMonth m3 ON m3.MonthStart = DATEADD(MONTH, -3, m.MonthStart)
        CROSS APPLY gen.tvf_Rand8(@Seed, 5002, CAST(p.CommunityID AS bigint) * 1000000 + p.HomeModelID * 1000
                                               + DATEDIFF(MONTH, '2018-01-01', m.MonthStart)) r
    ), picked AS (
        SELECT *,
               CASE WHEN MonthSeq = 1 THEN DATEADD(DAY, -30, OpenDate)
                    ELSE DATEADD(DAY, CAST(rDay * 26 AS int), MonthStart) END AS EffectiveDate,
               RawPrice * (0.995 + 0.01 * rNoise) AS NoisyPrice
        FROM cand
        WHERE MonthSeq = 1
           OR rChange < 0.20 + CASE WHEN Momentum * 12 > 0.40 THEN 0.40 ELSE Momentum * 12 END
    ), rounded AS (
        SELECT *, CAST(CASE WHEN NoisyPrice < 500000 THEN ROUND(NoisyPrice / 500.0, 0) * 500
                            ELSE ROUND(NoisyPrice / 1000.0, 0) * 1000 END AS decimal(12,2)) AS BasePrice
        FROM picked
    ), lagged AS (
        SELECT *, LAG(BasePrice) OVER (PARTITION BY CommunityID, HomeModelID ORDER BY EffectiveDate) AS PrevPrice
        FROM rounded
    )
    SELECT CommunityID, HomeModelID, DivisionID, EffectiveDate, BasePrice,
           CASE WHEN PrevPrice IS NULL THEN 'Initial Release'
                WHEN BasePrice > PrevPrice THEN CASE WHEN CostMomentum > 0.03 THEN 'Cost Increase'
                                                     WHEN MONTH(EffectiveDate) = 1 THEN 'Annual Review'
                                                     ELSE 'Market Adjustment' END
                ELSE CASE WHEN rReason < 0.5 THEN 'Competitive Pricing' ELSE 'Price Reduction' END END AS ChangeReason
    INTO #ph
    FROM lagged
    WHERE PrevPrice IS NULL OR BasePrice <> PrevPrice;

    INSERT src.HomePriceHistory (PriceHistoryID, CommunityID, HomeModelID, EffectiveDate, BasePrice, ChangeReason,
                                 ApprovedByEmployeeID, CreatedDate, ModifiedDate)
    SELECT ROW_NUMBER() OVER (ORDER BY ph.CommunityID, ph.HomeModelID, ph.EffectiveDate),
           ph.CommunityID, ph.HomeModelID, ph.EffectiveDate, ph.BasePrice, ph.ChangeReason, dpres.EmployeeID,
           DATEADD(HOUR, 14, CAST(DATEADD(DAY, -7, ph.EffectiveDate) AS datetime2(3))),
           DATEADD(HOUR, 14, CAST(DATEADD(DAY, -7, ph.EffectiveDate) AS datetime2(3)))
    FROM #ph ph
    CROSS APPLY (SELECT TOP (1) e.EmployeeID FROM src.Employee e
                 WHERE e.DivisionID = ph.DivisionID AND e.JobTitle = N'Division President' ORDER BY e.EmployeeID) dpres;

    INSERT gen.GenerationLog (StepName, TargetTable, RowsAffected, StartedAt)
    VALUES ('Gen05_PriceHistory', 'src.HomePriceHistory', (SELECT COUNT(*) FROM src.HomePriceHistory), @t0);
END;
GO
