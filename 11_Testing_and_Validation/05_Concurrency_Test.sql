/* =============================================================================
   Script  : 11_Testing_and_Validation/05_Concurrency_Test.sql
   Purpose : Checks that two pipeline runs can't overlap. Needs two sessions,
             because sp_getapplock is re-entrant within one session.

   1. Open two query windows on Homebuilding_Analytics.
   2. In window 1, select and run SESSION 1 (holds the pipeline lock for 45 s).
   3. Within those 45 s, in window 2, select and run SESSION 2.
   Expected in window 2: error 50200 "Another pipeline run is in progress." and
   the same highest BatchID before and after (no batch row was created).
   Do not run the whole file in one window: the lock would be re-entered and the
   pipeline would really run.
   ============================================================================= */

/* ---------- SESSION 1 ---------- */
USE Homebuilding_Analytics;
SET NOCOUNT ON;
BEGIN TRAN;
DECLARE @r int;
EXEC @r = sp_getapplock @Resource = N'Homebuilding_Analytics_Pipeline', @LockMode = N'Exclusive', @LockOwner = N'Transaction';
SELECT CONCAT('Session 1: lock taken (sp_getapplock returned ', @r, ') at ', CONVERT(varchar(23), SYSDATETIME(), 121)) AS Session1;
WAITFOR DELAY '00:00:45';
ROLLBACK;
SELECT CONCAT('Session 1: lock released at ', CONVERT(varchar(23), SYSDATETIME(), 121)) AS Session1;
GO

/* ---------- SESSION 2 ---------- */
USE Homebuilding_Analytics;
SET NOCOUNT ON;
DECLARE @Before int = (SELECT MAX(BatchID) FROM etl.BatchRun);
BEGIN TRY
    EXEC etl.usp_RunPipeline @Notes = N'Concurrency test session 2', @ShowSummary = 0;
    SELECT 'Session 2: pipeline ran - the guard did NOT block it' AS Session2;
END TRY
BEGIN CATCH
    SELECT CONCAT('Session 2: blocked at ', CONVERT(varchar(23), SYSDATETIME(), 121), ' with error ',
                  ERROR_NUMBER(), ': ', ERROR_MESSAGE()) AS Session2;
END CATCH;
SELECT @Before AS MaxBatchIDBefore, (SELECT MAX(BatchID) FROM etl.BatchRun) AS MaxBatchIDAfter;
GO
