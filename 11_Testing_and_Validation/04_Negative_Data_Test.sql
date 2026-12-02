/* =============================================================================
   Script  : 11_Testing_and_Validation/04_Negative_Data_Test.sql
   Purpose : Checks that the data tests can actually fail. Four faults are made
             inside a transaction, test.usp_RunDataTests runs, and everything
             (including the test results) is rolled back.

   Expected: 7 of the 103 data tests fail:
     closed revenue, total contract value, gross - incentive = net   (fault 1)
     src vs ODS column compare for Customer                          (fault 2)
     SCD2 gaps or overlaps                                           (fault 3)
     FactPayment row count, signed payment amount                    (fault 4)
   The last result set should show 0 open transactions and 0 kept test runs.
   ============================================================================= */
USE Homebuilding_Analytics;
SET NOCOUNT ON;
SET XACT_ABORT ON;

BEGIN TRAN;
  -- 1. Change the price of one closed sale in the warehouse only
  UPDATE TOP (1) dw.FactSales SET NetSalesPrice += 1000 WHERE IsClosed = 1;
  -- 2. Change one customer's city in the source without loading it
  UPDATE TOP (1) src.Customer SET City = N'Nowhere';
  -- 3. Make an expired SCD2 version overlap the next one
  --    (a filtered unique index already blocks two current rows for one customer)
  UPDATE TOP (1) dw.DimCustomer SET EffectiveTo = DATEADD(DAY, 1, EffectiveTo) WHERE IsCurrent = 0 AND CustomerKey > 0;
  -- 4. Remove one payment from the warehouse
  DELETE TOP (1) FROM dw.FactPayment;

  EXEC test.usp_RunDataTests @Notes = N'Negative test (rolled back)';
ROLLBACK;

SELECT @@TRANCOUNT AS OpenTransactions,
       (SELECT COUNT(*) FROM test.TestRun WHERE Notes = N'Negative test (rolled back)') AS TestRunsKept;
GO
