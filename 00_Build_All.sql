/* =============================================================================
   00_Build_All.sql - builds the whole project from an empty SQL Server.

   1. Open this file in SSMS and turn on Query > SQLCMD Mode.
   2. Set ProjectRoot below to the folder you cloned the repository into.
   3. Execute (F5). Took 11 minutes on a laptop and about 2 minutes on a faster
      server; data generation and the first full load are the longest steps.

   What it does, in dependency order:
     database + schemas -> source (OLTP) tables -> fictional data generation and
     validation -> ETL framework -> staging + ODS -> warehouse tables -> load
     procedures -> reporting views -> test and performance procedures ->
     first full pipeline run (with injected data-quality issues).

   Safe to rerun: 01_Create_Database.sql only drops a database named
   Homebuilding_Analytics if it carries this project's marker property, and
   refuses otherwise. No other database on the server is touched.

   Next step: 00_Run_Tests_And_Demos.sql
   ============================================================================= */
:setvar ProjectRoot "C:\Projects\Homebuilding-Enterprise-Analytics-DW"
:on error exit

PRINT '--- 1. Database and schemas';
:r $(ProjectRoot)\02_Database_Setup\01_Create_Database.sql
:r $(ProjectRoot)\02_Database_Setup\02_Create_Schemas.sql

PRINT '--- 2. Source system (OLTP) tables';
:r $(ProjectRoot)\04_Database_Schema\01_Source_OLTP_Tables.sql
:r $(ProjectRoot)\04_Database_Schema\02_Source_Indexes_Triggers_Descriptions.sql

PRINT '--- 3. Fictional data generation';
:r $(ProjectRoot)\03_Fictional_Data_Generation\01_Generator_Framework.sql
:r $(ProjectRoot)\03_Fictional_Data_Generation\02_Generate_Master_Data.sql
:r $(ProjectRoot)\03_Fictional_Data_Generation\03_Generate_Homes_Sales_Construction.sql
:r $(ProjectRoot)\03_Fictional_Data_Generation\04_Generate_Details_And_Finalize.sql
:r $(ProjectRoot)\03_Fictional_Data_Generation\05_Run_Data_Generation.sql
:r $(ProjectRoot)\03_Fictional_Data_Generation\06_Validate_Generated_Data.sql

PRINT '--- 4. ETL framework, staging and ODS';
:r $(ProjectRoot)\06_ETL_Pipelines\01_ETL_Framework.sql
:r $(ProjectRoot)\05_Staging_and_ODS\01_Staging_Tables.sql
:r $(ProjectRoot)\05_Staging_and_ODS\02_ODS_Tables.sql
:r $(ProjectRoot)\05_Staging_and_ODS\03_Staging_Cleansing_Views.sql
:r $(ProjectRoot)\05_Staging_and_ODS\04_Data_Quality_Rules_and_Injection.sql
:r $(ProjectRoot)\06_ETL_Pipelines\02_Extract_Procedure.sql
:r $(ProjectRoot)\06_ETL_Pipelines\03_ODS_Load_Procedures.sql

PRINT '--- 5. Data warehouse';
:r $(ProjectRoot)\07_Data_Warehouse\01_DW_Dimension_Tables.sql
:r $(ProjectRoot)\07_Data_Warehouse\02_DW_Fact_Tables.sql
:r $(ProjectRoot)\06_ETL_Pipelines\04_DW_Dimension_Loads.sql
:r $(ProjectRoot)\06_ETL_Pipelines\05_DW_Fact_Loads.sql
:r $(ProjectRoot)\06_ETL_Pipelines\06_Pipeline_Orchestrator.sql
:r $(ProjectRoot)\07_Data_Warehouse\03_Reporting_Views.sql

PRINT '--- 6. Test and performance procedures';
:r $(ProjectRoot)\11_Testing_and_Validation\01_Test_Framework_and_Data_Tests.sql
:r $(ProjectRoot)\11_Testing_and_Validation\02_Pipeline_Tests.sql
:r $(ProjectRoot)\10_Performance_Optimization\01_Performance_Tests.sql

PRINT '--- 7. First full load';
USE Homebuilding_Analytics;
GO
EXEC etl.usp_RunPipeline @LoadType = 'Full', @InjectDataQualityIssues = 1,
     @Notes = N'Initial full load with injected data-quality issues';
GO
PRINT '--- Build complete.';
