/* =============================================================================
   Script  : 06_ETL_Pipelines/04_DW_Dimension_Loads.sql
   Purpose : ODS -> warehouse dimensions.
             Type 1 dimensions: MERGE on the business key; update only when the
             attribute hash changed.
             Type 2 dimensions (Customer, Employee, Community):
               1. Type 1 attributes changed  -> overwrite on every version
               2. Type 2 attributes changed  -> close the current version
                  (EffectiveTo = source change time, IsCurrent = 0) and insert a
                  new current version starting at that time
               3. New business keys          -> first version valid from 1900-01-01,
                  so facts dated before the first load still find a version
             Each procedure is one transaction and logs one etl.StepRun row.
   ============================================================================= */
USE Homebuilding_Analytics;
GO
SET NOCOUNT ON;
GO

/* Shared epilogue/prologue would hide the logic, so each procedure repeats the
   small logging pattern: StartStep -> TRY { BEGIN TRAN ... COMMIT } -> EndStep. */

CREATE OR ALTER PROCEDURE etl.usp_LoadDW_DimDivision @BatchID int, @FailAtStep varchar(100) = NULL
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @StepRunID int, @Ins int, @Upd int, @Read int;
    DECLARE @a TABLE (Act nvarchar(10));
    EXEC etl.usp_StartStep @BatchID, 'Load DimDivision', 'DW Dimension', 'dw.DimDivision', @StepRunID OUTPUT;
    BEGIN TRY
        SELECT x.*, HASHBYTES('SHA2_256', (SELECT x.DivisionCode, x.DivisionName, x.RegionCode, x.RegionName, x.MarketCity, x.StateCode,
                                                  x.TimeZone, x.EstablishedDate, x.IsActive FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES)) AS RowHash
        INTO #s
        FROM (SELECT d.DivisionID, d.DivisionCode, d.DivisionName, r.RegionCode, r.RegionName, d.MarketCity, d.StateCode,
                     d.TimeZone, d.EstablishedDate, d.IsActive
              FROM ods.Division d JOIN ods.Region r ON r.RegionID = d.RegionID) x;
        SET @Read = @@ROWCOUNT;

        BEGIN TRAN;
        MERGE dw.DimDivision AS t
        USING #s AS s ON t.DivisionID = s.DivisionID
        WHEN MATCHED AND (t.RowHash IS NULL OR t.RowHash <> s.RowHash) THEN
            UPDATE SET DivisionCode = s.DivisionCode, DivisionName = s.DivisionName, RegionCode = s.RegionCode, RegionName = s.RegionName,
                       MarketCity = s.MarketCity, StateCode = s.StateCode, TimeZone = s.TimeZone, EstablishedDate = s.EstablishedDate,
                       IsActive = s.IsActive, RowHash = s.RowHash, DW_UpdatedBatchID = @BatchID, DW_UpdatedAt = SYSDATETIME()
        WHEN NOT MATCHED BY TARGET THEN
            INSERT (DivisionID, DivisionCode, DivisionName, RegionCode, RegionName, MarketCity, StateCode, TimeZone, EstablishedDate, IsActive,
                    RowHash, DW_InsertedBatchID, DW_UpdatedBatchID)
            VALUES (s.DivisionID, s.DivisionCode, s.DivisionName, s.RegionCode, s.RegionName, s.MarketCity, s.StateCode, s.TimeZone,
                    s.EstablishedDate, s.IsActive, s.RowHash, @BatchID, @BatchID)
        OUTPUT $action INTO @a;
        IF @FailAtStep = 'DW:DimDivision' THROW 50100, 'Simulated failure in DimDivision load.', 1;
        COMMIT;

        SELECT @Ins = COUNT(CASE WHEN Act = 'INSERT' THEN 1 END), @Upd = COUNT(CASE WHEN Act = 'UPDATE' THEN 1 END) FROM @a;
        EXEC etl.usp_EndStep @StepRunID, 'Succeeded', @RowsRead = @Read, @RowsInserted = @Ins, @RowsUpdated = @Upd;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        EXEC etl.usp_LogError @BatchID, @StepRunID;
        DECLARE @Err nvarchar(4000) = ERROR_MESSAGE();
        EXEC etl.usp_EndStep @StepRunID, 'Failed', @Message = @Err;
        THROW;
    END CATCH
END;
GO

CREATE OR ALTER PROCEDURE etl.usp_LoadDW_DimHomeModel @BatchID int
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @StepRunID int, @Ins int, @Upd int, @Read int;
    DECLARE @a TABLE (Act nvarchar(10));
    EXEC etl.usp_StartStep @BatchID, 'Load DimHomeModel', 'DW Dimension', 'dw.DimHomeModel', @StepRunID OUTPUT;
    BEGIN TRY
        SELECT x.*, HASHBYTES('SHA2_256', (SELECT x.ModelCode, x.ModelName, x.Series, x.SquareFeet, x.SizeBand, x.Bedrooms, x.Bathrooms,
                                                  x.Stories, x.GarageSpaces, x.IntroducedDate, x.RetiredDate, x.IsActive
                                           FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES)) AS RowHash
        INTO #s
        FROM (SELECT HomeModelID, ModelCode, ModelName, Series, SquareFeet,
                     CASE WHEN SquareFeet < 2000 THEN 'Under 2,000 sf' WHEN SquareFeet < 3000 THEN '2,000-2,999 sf'
                          WHEN SquareFeet < 4000 THEN '3,000-3,999 sf' ELSE '4,000+ sf' END AS SizeBand,
                     Bedrooms, Bathrooms, Stories, GarageSpaces, IntroducedDate, RetiredDate, IsActive
              FROM ods.HomeModel) x;
        SET @Read = @@ROWCOUNT;

        BEGIN TRAN;
        MERGE dw.DimHomeModel AS t
        USING #s AS s ON t.HomeModelID = s.HomeModelID
        WHEN MATCHED AND (t.RowHash IS NULL OR t.RowHash <> s.RowHash) THEN
            UPDATE SET ModelCode = s.ModelCode, ModelName = s.ModelName, Series = s.Series, SquareFeet = s.SquareFeet, SizeBand = s.SizeBand,
                       Bedrooms = s.Bedrooms, Bathrooms = s.Bathrooms, Stories = s.Stories, GarageSpaces = s.GarageSpaces,
                       IntroducedDate = s.IntroducedDate, RetiredDate = s.RetiredDate, IsActive = s.IsActive, RowHash = s.RowHash,
                       DW_UpdatedBatchID = @BatchID, DW_UpdatedAt = SYSDATETIME()
        WHEN NOT MATCHED BY TARGET THEN
            INSERT (HomeModelID, ModelCode, ModelName, Series, SquareFeet, SizeBand, Bedrooms, Bathrooms, Stories, GarageSpaces,
                    IntroducedDate, RetiredDate, IsActive, RowHash, DW_InsertedBatchID, DW_UpdatedBatchID)
            VALUES (s.HomeModelID, s.ModelCode, s.ModelName, s.Series, s.SquareFeet, s.SizeBand, s.Bedrooms, s.Bathrooms, s.Stories,
                    s.GarageSpaces, s.IntroducedDate, s.RetiredDate, s.IsActive, s.RowHash, @BatchID, @BatchID)
        OUTPUT $action INTO @a;
        COMMIT;

        SELECT @Ins = COUNT(CASE WHEN Act = 'INSERT' THEN 1 END), @Upd = COUNT(CASE WHEN Act = 'UPDATE' THEN 1 END) FROM @a;
        EXEC etl.usp_EndStep @StepRunID, 'Succeeded', @RowsRead = @Read, @RowsInserted = @Ins, @RowsUpdated = @Upd;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        EXEC etl.usp_LogError @BatchID, @StepRunID;
        DECLARE @Err nvarchar(4000) = ERROR_MESSAGE();
        EXEC etl.usp_EndStep @StepRunID, 'Failed', @Message = @Err;
        THROW;
    END CATCH
END;
GO

CREATE OR ALTER PROCEDURE etl.usp_LoadDW_DimHome @BatchID int
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @StepRunID int, @Ins int, @Upd int, @Read int;
    DECLARE @a TABLE (Act nvarchar(10));
    EXEC etl.usp_StartStep @BatchID, 'Load DimHome', 'DW Dimension', 'dw.DimHome', @StepRunID OUTPUT;
    BEGIN TRY
        SELECT x.*, HASHBYTES('SHA2_256', (SELECT x.HomeCode, x.CommunityID, x.CommunityName, x.HomeModelID, x.ModelName, x.LotNumber,
                                                  x.StreetAddress, x.LotSizeSqFt, x.LotPremium, x.Elevation, x.HomeType, x.IsSpecHome,
                                                  x.IsModelHome, x.ReleaseDate, x.ConstructionStartDate, x.PlannedCompletionDate,
                                                  x.ActualCompletionDate, x.ConstructionStatus, x.CurrentListPrice
                                           FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES)) AS RowHash
        INTO #s
        FROM (SELECT h.HomeID, h.HomeCode, h.CommunityID, c.CommunityName, h.HomeModelID, m.ModelName, h.LotNumber, h.StreetAddress,
                     h.LotSizeSqFt, h.LotPremium, h.Elevation,
                     CASE WHEN h.IsModelHome = 1 THEN 'Model' WHEN h.IsSpecHome = 1 THEN 'Spec' ELSE 'Presale' END AS HomeType,
                     h.IsSpecHome, h.IsModelHome, h.ReleaseDate, h.ConstructionStartDate, h.PlannedCompletionDate, h.ActualCompletionDate,
                     h.ConstructionStatus, h.ListPrice AS CurrentListPrice
              FROM ods.Home h
              JOIN ods.Community c ON c.CommunityID = h.CommunityID
              JOIN ods.HomeModel m ON m.HomeModelID = h.HomeModelID) x;
        SET @Read = @@ROWCOUNT;

        BEGIN TRAN;
        MERGE dw.DimHome AS t
        USING #s AS s ON t.HomeID = s.HomeID
        WHEN MATCHED AND (t.RowHash IS NULL OR t.RowHash <> s.RowHash) THEN
            UPDATE SET HomeCode = s.HomeCode, CommunityID = s.CommunityID, CommunityName = s.CommunityName, HomeModelID = s.HomeModelID,
                       ModelName = s.ModelName, LotNumber = s.LotNumber, StreetAddress = s.StreetAddress, LotSizeSqFt = s.LotSizeSqFt,
                       LotPremium = s.LotPremium, Elevation = s.Elevation, HomeType = s.HomeType, IsSpecHome = s.IsSpecHome,
                       IsModelHome = s.IsModelHome, ReleaseDate = s.ReleaseDate, ConstructionStartDate = s.ConstructionStartDate,
                       PlannedCompletionDate = s.PlannedCompletionDate, ActualCompletionDate = s.ActualCompletionDate,
                       ConstructionStatus = s.ConstructionStatus, CurrentListPrice = s.CurrentListPrice, RowHash = s.RowHash,
                       DW_UpdatedBatchID = @BatchID, DW_UpdatedAt = SYSDATETIME()
        WHEN NOT MATCHED BY TARGET THEN
            INSERT (HomeID, HomeCode, CommunityID, CommunityName, HomeModelID, ModelName, LotNumber, StreetAddress, LotSizeSqFt, LotPremium,
                    Elevation, HomeType, IsSpecHome, IsModelHome, ReleaseDate, ConstructionStartDate, PlannedCompletionDate,
                    ActualCompletionDate, ConstructionStatus, CurrentListPrice, RowHash, DW_InsertedBatchID, DW_UpdatedBatchID)
            VALUES (s.HomeID, s.HomeCode, s.CommunityID, s.CommunityName, s.HomeModelID, s.ModelName, s.LotNumber, s.StreetAddress,
                    s.LotSizeSqFt, s.LotPremium, s.Elevation, s.HomeType, s.IsSpecHome, s.IsModelHome, s.ReleaseDate,
                    s.ConstructionStartDate, s.PlannedCompletionDate, s.ActualCompletionDate, s.ConstructionStatus, s.CurrentListPrice,
                    s.RowHash, @BatchID, @BatchID)
        OUTPUT $action INTO @a;
        COMMIT;

        SELECT @Ins = COUNT(CASE WHEN Act = 'INSERT' THEN 1 END), @Upd = COUNT(CASE WHEN Act = 'UPDATE' THEN 1 END) FROM @a;
        EXEC etl.usp_EndStep @StepRunID, 'Succeeded', @RowsRead = @Read, @RowsInserted = @Ins, @RowsUpdated = @Upd;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        EXEC etl.usp_LogError @BatchID, @StepRunID;
        DECLARE @Err nvarchar(4000) = ERROR_MESSAGE();
        EXEC etl.usp_EndStep @StepRunID, 'Failed', @Message = @Err;
        THROW;
    END CATCH
END;
GO

/* Small reference dimensions share one procedure (one step each in the log). */
CREATE OR ALTER PROCEDURE etl.usp_LoadDW_ReferenceDimensions @BatchID int
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @StepRunID int, @Ins int, @Upd int;
    DECLARE @a TABLE (Act nvarchar(10));
    EXEC etl.usp_StartStep @BatchID, 'Load reference dimensions', 'DW Dimension',
         'DimVendor, DimCostCategory, DimMilestoneType, DimPaymentType, DimCancellationReason, DimDesignOption', @StepRunID OUTPUT;
    BEGIN TRY
        BEGIN TRAN;

        MERGE dw.DimCostCategory AS t
        USING (SELECT x.*, HASHBYTES('SHA2_256', (SELECT x.CostCode, x.CategoryName, x.IsVendorPerformed, x.SortOrder
                                                   FOR JSON PATH, WITHOUT_ARRAY_WRAPPER)) AS RowHash
               FROM (SELECT CostCategoryID, CostCode, CategoryName, IsVendorPerformed, SortOrder FROM ods.CostCategory) x) AS s
           ON t.CostCategoryID = s.CostCategoryID
        WHEN MATCHED AND (t.RowHash IS NULL OR t.RowHash <> s.RowHash) THEN
            UPDATE SET CostCode = s.CostCode, CategoryName = s.CategoryName, IsVendorPerformed = s.IsVendorPerformed, SortOrder = s.SortOrder,
                       RowHash = s.RowHash, DW_UpdatedBatchID = @BatchID, DW_UpdatedAt = SYSDATETIME()
        WHEN NOT MATCHED BY TARGET THEN
            INSERT (CostCategoryID, CostCode, CategoryName, IsVendorPerformed, SortOrder, RowHash, DW_InsertedBatchID, DW_UpdatedBatchID)
            VALUES (s.CostCategoryID, s.CostCode, s.CategoryName, s.IsVendorPerformed, s.SortOrder, s.RowHash, @BatchID, @BatchID)
        OUTPUT $action INTO @a;

        MERGE dw.DimMilestoneType AS t
        USING (SELECT x.*, HASHBYTES('SHA2_256', (SELECT x.MilestoneCode, x.MilestoneName, x.SequenceNumber, x.StandardDayOffset, x.ConstructionPhase
                                                   FOR JSON PATH, WITHOUT_ARRAY_WRAPPER)) AS RowHash
               FROM (SELECT MilestoneTypeID, MilestoneCode, MilestoneName, SequenceNumber, StandardDayOffset, ConstructionPhase
                     FROM ods.MilestoneType) x) AS s
           ON t.MilestoneTypeID = s.MilestoneTypeID
        WHEN MATCHED AND (t.RowHash IS NULL OR t.RowHash <> s.RowHash) THEN
            UPDATE SET MilestoneCode = s.MilestoneCode, MilestoneName = s.MilestoneName, SequenceNumber = s.SequenceNumber,
                       StandardDayOffset = s.StandardDayOffset, ConstructionPhase = s.ConstructionPhase,
                       RowHash = s.RowHash, DW_UpdatedBatchID = @BatchID, DW_UpdatedAt = SYSDATETIME()
        WHEN NOT MATCHED BY TARGET THEN
            INSERT (MilestoneTypeID, MilestoneCode, MilestoneName, SequenceNumber, StandardDayOffset, ConstructionPhase, RowHash,
                    DW_InsertedBatchID, DW_UpdatedBatchID)
            VALUES (s.MilestoneTypeID, s.MilestoneCode, s.MilestoneName, s.SequenceNumber, s.StandardDayOffset, s.ConstructionPhase,
                    s.RowHash, @BatchID, @BatchID)
        OUTPUT $action INTO @a;

        MERGE dw.DimPaymentType AS t
        USING (SELECT x.*, HASHBYTES('SHA2_256', (SELECT x.PaymentTypeCode, x.PaymentTypeName, x.CashFlowDirection
                                                   FOR JSON PATH, WITHOUT_ARRAY_WRAPPER)) AS RowHash
               FROM (SELECT PaymentTypeID, PaymentTypeCode, PaymentTypeName, CashFlowDirection FROM ods.PaymentType) x) AS s
           ON t.PaymentTypeID = s.PaymentTypeID
        WHEN MATCHED AND (t.RowHash IS NULL OR t.RowHash <> s.RowHash) THEN
            UPDATE SET PaymentTypeCode = s.PaymentTypeCode, PaymentTypeName = s.PaymentTypeName, CashFlowDirection = s.CashFlowDirection,
                       RowHash = s.RowHash, DW_UpdatedBatchID = @BatchID, DW_UpdatedAt = SYSDATETIME()
        WHEN NOT MATCHED BY TARGET THEN
            INSERT (PaymentTypeID, PaymentTypeCode, PaymentTypeName, CashFlowDirection, RowHash, DW_InsertedBatchID, DW_UpdatedBatchID)
            VALUES (s.PaymentTypeID, s.PaymentTypeCode, s.PaymentTypeName, s.CashFlowDirection, s.RowHash, @BatchID, @BatchID)
        OUTPUT $action INTO @a;

        MERGE dw.DimCancellationReason AS t
        USING (SELECT x.*, HASHBYTES('SHA2_256', (SELECT x.ReasonCode, x.ReasonName, x.ReasonCategory
                                                   FOR JSON PATH, WITHOUT_ARRAY_WRAPPER)) AS RowHash
               FROM (SELECT CancellationReasonID, ReasonCode, ReasonName, ReasonCategory FROM ods.CancellationReason) x) AS s
           ON t.CancellationReasonID = s.CancellationReasonID
        WHEN MATCHED AND (t.RowHash IS NULL OR t.RowHash <> s.RowHash) THEN
            UPDATE SET ReasonCode = s.ReasonCode, ReasonName = s.ReasonName, ReasonCategory = s.ReasonCategory,
                       RowHash = s.RowHash, DW_UpdatedBatchID = @BatchID, DW_UpdatedAt = SYSDATETIME()
        WHEN NOT MATCHED BY TARGET THEN
            INSERT (CancellationReasonID, ReasonCode, ReasonName, ReasonCategory, RowHash, DW_InsertedBatchID, DW_UpdatedBatchID)
            VALUES (s.CancellationReasonID, s.ReasonCode, s.ReasonName, s.ReasonCategory, s.RowHash, @BatchID, @BatchID)
        OUTPUT $action INTO @a;

        MERGE dw.DimDesignOption AS t
        USING (SELECT x.*, HASHBYTES('SHA2_256', (SELECT x.OptionCode, x.OptionName, x.OptionCategory, x.UnitOfMeasure, x.StandardPrice,
                                                         x.StandardCost, x.IsStructural, x.IsActive FOR JSON PATH, WITHOUT_ARRAY_WRAPPER)) AS RowHash
               FROM (SELECT o.OptionID, o.OptionCode, o.OptionName, c.CategoryName AS OptionCategory, o.UnitOfMeasure, o.StandardPrice,
                            o.StandardCost, o.IsStructural, o.IsActive
                     FROM ods.DesignOption o JOIN ods.DesignOptionCategory c ON c.OptionCategoryID = o.OptionCategoryID) x) AS s
           ON t.OptionID = s.OptionID
        WHEN MATCHED AND (t.RowHash IS NULL OR t.RowHash <> s.RowHash) THEN
            UPDATE SET OptionCode = s.OptionCode, OptionName = s.OptionName, OptionCategory = s.OptionCategory, UnitOfMeasure = s.UnitOfMeasure,
                       StandardPrice = s.StandardPrice, StandardCost = s.StandardCost, IsStructural = s.IsStructural, IsActive = s.IsActive,
                       RowHash = s.RowHash, DW_UpdatedBatchID = @BatchID, DW_UpdatedAt = SYSDATETIME()
        WHEN NOT MATCHED BY TARGET THEN
            INSERT (OptionID, OptionCode, OptionName, OptionCategory, UnitOfMeasure, StandardPrice, StandardCost, IsStructural, IsActive,
                    RowHash, DW_InsertedBatchID, DW_UpdatedBatchID)
            VALUES (s.OptionID, s.OptionCode, s.OptionName, s.OptionCategory, s.UnitOfMeasure, s.StandardPrice, s.StandardCost,
                    s.IsStructural, s.IsActive, s.RowHash, @BatchID, @BatchID)
        OUTPUT $action INTO @a;

        MERGE dw.DimVendor AS t
        USING (SELECT x.*, HASHBYTES('SHA2_256', (SELECT x.VendorNumber, x.VendorName, x.Trade, x.DivisionName, x.City, x.StateCode,
                                                         x.PaymentTerms, x.InsuranceExpirationDate, x.OnboardedDate, x.IsActive
                                                  FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES)) AS RowHash
               FROM (SELECT v.VendorID, v.VendorNumber, v.VendorName, cc.CategoryName AS Trade, ISNULL(d.DivisionName, N'National') AS DivisionName,
                            v.City, v.StateCode, v.PaymentTerms, v.InsuranceExpirationDate, v.OnboardedDate, v.IsActive
                     FROM ods.Vendor v
                     JOIN ods.CostCategory cc ON cc.CostCategoryID = v.PrimaryCostCategoryID
                     LEFT JOIN ods.Division d ON d.DivisionID = v.DivisionID) x) AS s
           ON t.VendorID = s.VendorID
        WHEN MATCHED AND (t.RowHash IS NULL OR t.RowHash <> s.RowHash) THEN
            UPDATE SET VendorNumber = s.VendorNumber, VendorName = s.VendorName, Trade = s.Trade, DivisionName = s.DivisionName, City = s.City,
                       StateCode = s.StateCode, PaymentTerms = s.PaymentTerms, InsuranceExpirationDate = s.InsuranceExpirationDate,
                       OnboardedDate = s.OnboardedDate, IsActive = s.IsActive, RowHash = s.RowHash,
                       DW_UpdatedBatchID = @BatchID, DW_UpdatedAt = SYSDATETIME()
        WHEN NOT MATCHED BY TARGET THEN
            INSERT (VendorID, VendorNumber, VendorName, Trade, DivisionName, City, StateCode, PaymentTerms, InsuranceExpirationDate,
                    OnboardedDate, IsActive, RowHash, DW_InsertedBatchID, DW_UpdatedBatchID)
            VALUES (s.VendorID, s.VendorNumber, s.VendorName, s.Trade, s.DivisionName, s.City, s.StateCode, s.PaymentTerms,
                    s.InsuranceExpirationDate, s.OnboardedDate, s.IsActive, s.RowHash, @BatchID, @BatchID)
        OUTPUT $action INTO @a;

        COMMIT;
        SELECT @Ins = COUNT(CASE WHEN Act = 'INSERT' THEN 1 END), @Upd = COUNT(CASE WHEN Act = 'UPDATE' THEN 1 END) FROM @a;
        EXEC etl.usp_EndStep @StepRunID, 'Succeeded', @RowsInserted = @Ins, @RowsUpdated = @Upd;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        EXEC etl.usp_LogError @BatchID, @StepRunID;
        DECLARE @Err nvarchar(4000) = ERROR_MESSAGE();
        EXEC etl.usp_EndStep @StepRunID, 'Failed', @Message = @Err;
        THROW;
    END CATCH
END;
GO

/* ------------------------------ SCD Type 2 --------------------------------- */
CREATE OR ALTER PROCEDURE etl.usp_LoadDW_DimCommunity @BatchID int
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @StepRunID int, @Read int, @T1 int, @T2 int, @New int;
    EXEC etl.usp_StartStep @BatchID, 'Load DimCommunity (SCD2)', 'DW Dimension', 'dw.DimCommunity', @StepRunID OUTPUT;
    BEGIN TRY
        SELECT x.*,
               HASHBYTES('SHA2_256', (SELECT x.CommunityCode, x.CommunityName, x.DivisionID, x.DivisionName, x.RegionName, x.City, x.StateCode,
                                             x.ZipCode, x.CommunityType, x.OpenDate, x.CloseOutDate
                                      FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES)) AS HashType1,
               HASHBYTES('SHA2_256', (SELECT x.TotalLots, x.HOAMonthlyFee, x.CommunityStatus
                                      FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES)) AS HashType2
        INTO #s
        FROM (SELECT c.CommunityID, c.CommunityCode, c.CommunityName, c.DivisionID, d.DivisionName, r.RegionName, c.City, c.StateCode,
                     c.ZipCode, c.CommunityType, c.OpenDate, c.CloseOutDate, c.TotalLots, c.HOAMonthlyFee, c.CommunityStatus,
                     c.ModifiedDate AS SourceModifiedDate
              FROM ods.Community c
              JOIN ods.Division d ON d.DivisionID = c.DivisionID
              JOIN ods.Region r ON r.RegionID = d.RegionID) x;
        SET @Read = @@ROWCOUNT;

        BEGIN TRAN;
        -- 1) Type 1 corrections apply to every version
        UPDATE d
        SET CommunityCode = s.CommunityCode, CommunityName = s.CommunityName, DivisionID = s.DivisionID, DivisionName = s.DivisionName,
            RegionName = s.RegionName, City = s.City, StateCode = s.StateCode, ZipCode = s.ZipCode, CommunityType = s.CommunityType,
            OpenDate = s.OpenDate, CloseOutDate = s.CloseOutDate, HashType1 = s.HashType1, DW_UpdatedBatchID = @BatchID, DW_UpdatedAt = SYSDATETIME()
        FROM dw.DimCommunity d JOIN #s s ON s.CommunityID = d.CommunityID
        WHERE d.HashType1 <> s.HashType1;
        SET @T1 = @@ROWCOUNT;

        -- 2) Type 2 changes: close the current version, then add the new one
        SELECT s.CommunityID, d.CommunityKey AS OldKey,
               GREATEST(s.SourceModifiedDate, DATEADD(MILLISECOND, 1, d.EffectiveFrom)) AS NewFrom
        INTO #chg
        FROM #s s JOIN dw.DimCommunity d ON d.CommunityID = s.CommunityID AND d.IsCurrent = 1
        WHERE d.HashType2 <> s.HashType2;
        SET @T2 = @@ROWCOUNT;

        UPDATE d SET EffectiveTo = c.NewFrom, IsCurrent = 0, DW_UpdatedBatchID = @BatchID, DW_UpdatedAt = SYSDATETIME()
        FROM dw.DimCommunity d JOIN #chg c ON c.OldKey = d.CommunityKey;

        INSERT dw.DimCommunity (CommunityID, CommunityCode, CommunityName, DivisionID, DivisionName, RegionName, City, StateCode, ZipCode,
                                CommunityType, OpenDate, CloseOutDate, TotalLots, HOAMonthlyFee, CommunityStatus,
                                EffectiveFrom, EffectiveTo, IsCurrent, HashType1, HashType2, DW_InsertedBatchID, DW_UpdatedBatchID)
        SELECT s.CommunityID, s.CommunityCode, s.CommunityName, s.DivisionID, s.DivisionName, s.RegionName, s.City, s.StateCode, s.ZipCode,
               s.CommunityType, s.OpenDate, s.CloseOutDate, s.TotalLots, s.HOAMonthlyFee, s.CommunityStatus,
               ISNULL(c.NewFrom, '1900-01-01'), '9999-12-31', 1, s.HashType1, s.HashType2, @BatchID, @BatchID
        FROM #s s
        LEFT JOIN #chg c ON c.CommunityID = s.CommunityID
        WHERE c.CommunityID IS NOT NULL                                                   -- new version of a changed member
           OR NOT EXISTS (SELECT 1 FROM dw.DimCommunity d WHERE d.CommunityID = s.CommunityID);   -- brand-new member
        SET @New = @@ROWCOUNT - @T2;
        COMMIT;

        EXEC etl.usp_EndStep @StepRunID, 'Succeeded', @RowsRead = @Read, @RowsInserted = @New, @RowsUpdated = @T1,
             @Message = NULL;
        UPDATE etl.StepRun SET Message = CONCAT('Type 1 rows updated: ', @T1, '; Type 2 new versions: ', @T2, '; new members: ', @New)
        WHERE StepRunID = @StepRunID;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        EXEC etl.usp_LogError @BatchID, @StepRunID;
        DECLARE @Err nvarchar(4000) = ERROR_MESSAGE();
        EXEC etl.usp_EndStep @StepRunID, 'Failed', @Message = @Err;
        THROW;
    END CATCH
END;
GO

CREATE OR ALTER PROCEDURE etl.usp_LoadDW_DimCustomer @BatchID int, @FailAtStep varchar(100) = NULL
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @StepRunID int, @Read int, @T1 int, @T2 int, @New int;
    EXEC etl.usp_StartStep @BatchID, 'Load DimCustomer (SCD2)', 'DW Dimension', 'dw.DimCustomer', @StepRunID OUTPUT;
    BEGIN TRY
        SELECT x.*,
               HASHBYTES('SHA2_256', (SELECT x.CustomerNumber, x.FirstName, x.LastName, x.Email, x.Phone, x.LeadSource, x.BirthYear,
                                             x.AgeBand, x.CustomerSince FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES)) AS HashType1,
               HASHBYTES('SHA2_256', (SELECT x.AddressLine1, x.City, x.StateCode, x.ZipCode, x.BuyerType
                                      FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES)) AS HashType2
        INTO #s
        FROM (SELECT c.CustomerID, c.CustomerNumber, c.FirstName, c.LastName, CONCAT(c.FirstName, N' ', c.LastName) AS FullName,
                     c.Email, c.Phone, c.LeadSource, c.BirthYear,
                     -- age when the customer first bought, so the band doesn't drift every year
                     CASE WHEN c.BirthYear IS NULL THEN 'Unknown'
                          WHEN YEAR(c.CreatedDate) - c.BirthYear < 35 THEN 'Under 35'
                          WHEN YEAR(c.CreatedDate) - c.BirthYear < 50 THEN '35-49'
                          WHEN YEAR(c.CreatedDate) - c.BirthYear < 65 THEN '50-64' ELSE '65+' END AS AgeBand,
                     CAST(c.CreatedDate AS date) AS CustomerSince,
                     c.AddressLine1, c.City, c.StateCode, c.ZipCode, c.BuyerType, c.ModifiedDate AS SourceModifiedDate
              FROM ods.Customer c) x;
        SET @Read = @@ROWCOUNT;

        BEGIN TRAN;
        UPDATE d
        SET CustomerNumber = s.CustomerNumber, FirstName = s.FirstName, LastName = s.LastName, FullName = s.FullName, Email = s.Email,
            Phone = s.Phone, LeadSource = s.LeadSource, BirthYear = s.BirthYear, AgeBand = s.AgeBand, CustomerSince = s.CustomerSince,
            HashType1 = s.HashType1, DW_UpdatedBatchID = @BatchID, DW_UpdatedAt = SYSDATETIME()
        FROM dw.DimCustomer d JOIN #s s ON s.CustomerID = d.CustomerID
        WHERE d.HashType1 <> s.HashType1;
        SET @T1 = @@ROWCOUNT;

        SELECT s.CustomerID, d.CustomerKey AS OldKey,
               GREATEST(s.SourceModifiedDate, DATEADD(MILLISECOND, 1, d.EffectiveFrom)) AS NewFrom
        INTO #chg
        FROM #s s JOIN dw.DimCustomer d ON d.CustomerID = s.CustomerID AND d.IsCurrent = 1
        WHERE d.HashType2 <> s.HashType2;
        SET @T2 = @@ROWCOUNT;

        UPDATE d SET EffectiveTo = c.NewFrom, IsCurrent = 0, DW_UpdatedBatchID = @BatchID, DW_UpdatedAt = SYSDATETIME()
        FROM dw.DimCustomer d JOIN #chg c ON c.OldKey = d.CustomerKey;

        INSERT dw.DimCustomer (CustomerID, CustomerNumber, FirstName, LastName, FullName, Email, Phone, LeadSource, BirthYear, AgeBand,
                               CustomerSince, AddressLine1, City, StateCode, ZipCode, BuyerType, EffectiveFrom, EffectiveTo, IsCurrent,
                               HashType1, HashType2, DW_InsertedBatchID, DW_UpdatedBatchID)
        SELECT s.CustomerID, s.CustomerNumber, s.FirstName, s.LastName, s.FullName, s.Email, s.Phone, s.LeadSource, s.BirthYear, s.AgeBand,
               s.CustomerSince, s.AddressLine1, s.City, s.StateCode, s.ZipCode, s.BuyerType,
               ISNULL(c.NewFrom, '1900-01-01'), '9999-12-31', 1, s.HashType1, s.HashType2, @BatchID, @BatchID
        FROM #s s
        LEFT JOIN #chg c ON c.CustomerID = s.CustomerID
        WHERE c.CustomerID IS NOT NULL
           OR NOT EXISTS (SELECT 1 FROM dw.DimCustomer d WHERE d.CustomerID = s.CustomerID);
        SET @New = @@ROWCOUNT - @T2;

        IF @FailAtStep = 'DW:DimCustomer' THROW 50100, 'Simulated failure in DimCustomer load.', 1;
        COMMIT;

        EXEC etl.usp_EndStep @StepRunID, 'Succeeded', @RowsRead = @Read, @RowsInserted = @New, @RowsUpdated = @T1;
        UPDATE etl.StepRun SET Message = CONCAT('Type 1 rows updated: ', @T1, '; Type 2 new versions: ', @T2, '; new members: ', @New)
        WHERE StepRunID = @StepRunID;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        EXEC etl.usp_LogError @BatchID, @StepRunID;
        DECLARE @Err nvarchar(4000) = ERROR_MESSAGE();
        EXEC etl.usp_EndStep @StepRunID, 'Failed', @Message = @Err;
        THROW;
    END CATCH
END;
GO

CREATE OR ALTER PROCEDURE etl.usp_LoadDW_DimEmployee @BatchID int
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @StepRunID int, @Read int, @T1 int, @T2 int, @New int;
    EXEC etl.usp_StartStep @BatchID, 'Load DimEmployee (SCD2)', 'DW Dimension', 'dw.DimEmployee', @StepRunID OUTPUT;
    BEGIN TRY
        SELECT x.*,
               HASHBYTES('SHA2_256', (SELECT x.EmployeeNumber, x.FirstName, x.LastName, x.Email, x.HireDate, x.TerminationDate, x.IsSalesRep,
                                             x.CommissionRate, x.AnnualUnitQuota
                                      FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES)) AS HashType1,
               -- primary community moves with a transfer, so it is versioned with the division
               HASHBYTES('SHA2_256', (SELECT x.JobTitle, x.Department, x.DivisionID, x.DivisionName, x.ManagerEmployeeID, x.ManagerName,
                                             x.EmploymentStatus, x.PrimaryCommunityName
                                      FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES)) AS HashType2
        INTO #s
        FROM (SELECT e.EmployeeID, e.EmployeeNumber, e.FirstName, e.LastName, CONCAT(e.FirstName, N' ', e.LastName) AS FullName, e.Email,
                     e.HireDate, e.TerminationDate, CAST(CASE WHEN sr.EmployeeID IS NULL THEN 0 ELSE 1 END AS bit) AS IsSalesRep,
                     sr.CommissionRate, sr.AnnualUnitQuota, pc.CommunityName AS PrimaryCommunityName,
                     e.JobTitle, e.Department, e.DivisionID, ISNULL(d.DivisionName, N'Corporate') AS DivisionName,
                     e.ManagerEmployeeID, CONCAT(m.FirstName, N' ', m.LastName) AS ManagerName, e.EmploymentStatus,
                     e.ModifiedDate AS SourceModifiedDate
              FROM ods.Employee e
              LEFT JOIN ods.SalesRepresentative sr ON sr.EmployeeID = e.EmployeeID
              LEFT JOIN ods.Community pc ON pc.CommunityID = sr.PrimaryCommunityID
              LEFT JOIN ods.Division d ON d.DivisionID = e.DivisionID
              LEFT JOIN ods.Employee m ON m.EmployeeID = e.ManagerEmployeeID) x;
        SET @Read = @@ROWCOUNT;

        BEGIN TRAN;
        UPDATE d
        SET EmployeeNumber = s.EmployeeNumber, FirstName = s.FirstName, LastName = s.LastName, FullName = s.FullName, Email = s.Email,
            HireDate = s.HireDate, TerminationDate = s.TerminationDate, IsSalesRep = s.IsSalesRep, CommissionRate = s.CommissionRate,
            AnnualUnitQuota = s.AnnualUnitQuota, HashType1 = s.HashType1, DW_UpdatedBatchID = @BatchID, DW_UpdatedAt = SYSDATETIME()
        FROM dw.DimEmployee d JOIN #s s ON s.EmployeeID = d.EmployeeID
        WHERE d.HashType1 <> s.HashType1;
        SET @T1 = @@ROWCOUNT;

        SELECT s.EmployeeID, d.EmployeeKey AS OldKey,
               GREATEST(s.SourceModifiedDate, DATEADD(MILLISECOND, 1, d.EffectiveFrom)) AS NewFrom
        INTO #chg
        FROM #s s JOIN dw.DimEmployee d ON d.EmployeeID = s.EmployeeID AND d.IsCurrent = 1
        WHERE d.HashType2 <> s.HashType2;
        SET @T2 = @@ROWCOUNT;

        UPDATE d SET EffectiveTo = c.NewFrom, IsCurrent = 0, DW_UpdatedBatchID = @BatchID, DW_UpdatedAt = SYSDATETIME()
        FROM dw.DimEmployee d JOIN #chg c ON c.OldKey = d.EmployeeKey;

        INSERT dw.DimEmployee (EmployeeID, EmployeeNumber, FirstName, LastName, FullName, Email, HireDate, TerminationDate, IsSalesRep,
                               CommissionRate, AnnualUnitQuota, PrimaryCommunityName, JobTitle, Department, DivisionID, DivisionName,
                               ManagerEmployeeID, ManagerName, EmploymentStatus, EffectiveFrom, EffectiveTo, IsCurrent,
                               HashType1, HashType2, DW_InsertedBatchID, DW_UpdatedBatchID)
        SELECT s.EmployeeID, s.EmployeeNumber, s.FirstName, s.LastName, s.FullName, s.Email, s.HireDate, s.TerminationDate, s.IsSalesRep,
               s.CommissionRate, s.AnnualUnitQuota, s.PrimaryCommunityName, s.JobTitle, s.Department, s.DivisionID, s.DivisionName,
               s.ManagerEmployeeID, s.ManagerName, s.EmploymentStatus,
               ISNULL(c.NewFrom, '1900-01-01'), '9999-12-31', 1, s.HashType1, s.HashType2, @BatchID, @BatchID
        FROM #s s
        LEFT JOIN #chg c ON c.EmployeeID = s.EmployeeID
        WHERE c.EmployeeID IS NOT NULL
           OR NOT EXISTS (SELECT 1 FROM dw.DimEmployee d WHERE d.EmployeeID = s.EmployeeID);
        SET @New = @@ROWCOUNT - @T2;
        COMMIT;

        EXEC etl.usp_EndStep @StepRunID, 'Succeeded', @RowsRead = @Read, @RowsInserted = @New, @RowsUpdated = @T1;
        UPDATE etl.StepRun SET Message = CONCAT('Type 1 rows updated: ', @T1, '; Type 2 new versions: ', @T2, '; new members: ', @New)
        WHERE StepRunID = @StepRunID;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        EXEC etl.usp_LogError @BatchID, @StepRunID;
        DECLARE @Err nvarchar(4000) = ERROR_MESSAGE();
        EXEC etl.usp_EndStep @StepRunID, 'Failed', @Message = @Err;
        THROW;
    END CATCH
END;
GO

CREATE OR ALTER PROCEDURE etl.usp_LoadDW_Dimensions @BatchID int, @FailAtStep varchar(100) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    EXEC etl.usp_LoadDW_DimDivision          @BatchID, @FailAtStep;
    EXEC etl.usp_LoadDW_ReferenceDimensions  @BatchID;
    EXEC etl.usp_LoadDW_DimHomeModel         @BatchID;
    EXEC etl.usp_LoadDW_DimCommunity         @BatchID;
    EXEC etl.usp_LoadDW_DimHome              @BatchID;
    EXEC etl.usp_LoadDW_DimCustomer          @BatchID, @FailAtStep;
    EXEC etl.usp_LoadDW_DimEmployee          @BatchID;
END;
GO
