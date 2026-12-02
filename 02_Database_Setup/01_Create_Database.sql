/* =============================================================================
   Project : Homebuilding Enterprise Analytics & Data Warehouse
   Company : Havenmark Homes, Inc. (FICTIONAL - all data is synthetic)
   Script  : 02_Database_Setup/01_Create_Database.sql
   Purpose : Create the dedicated project database [Homebuilding_Analytics].

   SAFETY DESIGN
   -------------
   * This script only ever touches the database named Homebuilding_Analytics.
   * If that database already exists it is dropped ONLY when it carries this
     project's ownership marker (database-level extended property
     'ProjectMarker' = 'HomebuildingEnterpriseAnalyticsDW').
   * If a database with the same name exists WITHOUT the marker, the script
     raises an error and stops, so an unrelated database is never overwritten.

   Run in  : SSMS (normal or SQLCMD mode) or sqlcmd.  Requires CREATE DATABASE.
   ============================================================================= */
SET NOCOUNT ON;
USE master;
GO

DECLARE @DbName  sysname       = N'Homebuilding_Analytics',
        @Marker  nvarchar(100) = NULL,
        @Sql     nvarchar(max);

IF DB_ID(@DbName) IS NOT NULL
BEGIN
    SET @Sql = N'SELECT @m = CAST(value AS nvarchar(100)) FROM ' + QUOTENAME(@DbName)
             + N'.sys.extended_properties WHERE class = 0 AND name = N''ProjectMarker'';';
    EXEC sys.sp_executesql @Sql, N'@m nvarchar(100) OUTPUT', @m = @Marker OUTPUT;

    IF @Marker = N'HomebuildingEnterpriseAnalyticsDW'
    BEGIN
        PRINT 'Project database found (ownership marker verified). Dropping for a clean rebuild...';
        SET @Sql = N'ALTER DATABASE ' + QUOTENAME(@DbName) + N' SET SINGLE_USER WITH ROLLBACK IMMEDIATE; '
                 + N'DROP DATABASE ' + QUOTENAME(@DbName) + N';';
        EXEC sys.sp_executesql @Sql;
    END
    ELSE
        THROW 50001, 'A database named Homebuilding_Analytics already exists but is NOT marked as this project''s database. Nothing was changed.', 1;
END
GO

/* Create the database using the instance default file locations (portable across
   machines). SIMPLE recovery is appropriate for a dev/analytics sandbox. */
CREATE DATABASE Homebuilding_Analytics COLLATE SQL_Latin1_General_CP1_CI_AS;
GO

ALTER DATABASE Homebuilding_Analytics SET RECOVERY SIMPLE;
ALTER DATABASE Homebuilding_Analytics SET PAGE_VERIFY CHECKSUM;
-- Row-versioning reads: reporting queries do not block (or get blocked by) ETL writers.
ALTER DATABASE Homebuilding_Analytics SET READ_COMMITTED_SNAPSHOT ON WITH ROLLBACK IMMEDIATE;
-- Query Store captures plans/runtime stats for the performance-tuning chapter.
ALTER DATABASE Homebuilding_Analytics SET QUERY_STORE = ON;
ALTER DATABASE Homebuilding_Analytics SET QUERY_STORE (OPERATION_MODE = READ_WRITE, QUERY_CAPTURE_MODE = AUTO);
GO

/* Pre-size files to avoid many small autogrowth events during the data load. */
ALTER DATABASE Homebuilding_Analytics MODIFY FILE (NAME = N'Homebuilding_Analytics',     SIZE = 512MB, FILEGROWTH = 128MB);
ALTER DATABASE Homebuilding_Analytics MODIFY FILE (NAME = N'Homebuilding_Analytics_log', SIZE = 256MB, FILEGROWTH = 128MB);
GO

USE Homebuilding_Analytics;
GO
/* Ownership marker used by the safety check above, plus project metadata. */
EXEC sys.sp_addextendedproperty @name = N'ProjectMarker', @value = N'HomebuildingEnterpriseAnalyticsDW';
EXEC sys.sp_addextendedproperty @name = N'ProjectName',   @value = N'Homebuilding Enterprise Analytics & Data Warehouse';
EXEC sys.sp_addextendedproperty @name = N'MS_Description',
     @value = N'Portfolio project: fictional nationwide homebuilder (Havenmark Homes). Layers: src (source OLTP) -> stg -> ods -> dw (star schema) -> rpt (reporting). All data is synthetic.';
GO

PRINT 'Database Homebuilding_Analytics created and configured.';
SELECT name, compatibility_level, recovery_model_desc, is_read_committed_snapshot_on, collation_name
FROM sys.databases WHERE name = N'Homebuilding_Analytics';
GO
