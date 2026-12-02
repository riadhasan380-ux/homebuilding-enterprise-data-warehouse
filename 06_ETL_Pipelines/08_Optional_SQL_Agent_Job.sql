/* =============================================================================
   Script  : 06_ETL_Pipelines/08_Optional_SQL_Agent_Job.sql
   Purpose : Creates a nightly SQL Server Agent job that runs the incremental load.

   NOT run as part of the build, because it writes to msdb and needs SQL Server
   Agent. Tested on SQL Server 2025 on Linux with Agent enabled: the script ran
   twice without error (it replaces the job), the job was started manually with
   sp_start_job and its step succeeded (see
   11_Testing_and_Validation/results/agent_job_test_sandbox.txt). The retry
   setting and the 02:30 schedule firing on its own were not tested. Not
   installed on the Windows test laptop, where Agent is stopped.
   Before using it:
     * SQL Server Agent must be running (Express edition has no Agent).
     * The job owner needs permission to execute etl.usp_RunPipeline.
     * The schedule is 02:30 every day; change @active_start_time as needed.
   ============================================================================= */
USE msdb;
GO

DECLARE @JobName sysname = N'Homebuilding_Analytics - Nightly incremental load';

IF EXISTS (SELECT 1 FROM msdb.dbo.sysjobs WHERE name = @JobName)
    EXEC msdb.dbo.sp_delete_job @job_name = @JobName;

EXEC msdb.dbo.sp_add_job
     @job_name = @JobName,
     @description = N'Runs etl.usp_RunPipeline (incremental). Watermarks only advance when the whole batch succeeds, so a failed night is picked up by the next run.',
     @enabled = 1;

EXEC msdb.dbo.sp_add_jobstep
     @job_name = @JobName,
     @step_name = N'Run incremental pipeline',
     @subsystem = N'TSQL',
     @database_name = N'Homebuilding_Analytics',
     @command = N'EXEC etl.usp_RunPipeline @LoadType = ''Incremental'', @ShowSummary = 0;',
     @retry_attempts = 1,
     @retry_interval = 15;          -- minutes; a lock conflict or transient error gets one retry

EXEC msdb.dbo.sp_add_schedule
     @schedule_name = N'Homebuilding_Analytics - daily 02:30',
     @freq_type = 4,                -- daily
     @freq_interval = 1,
     @active_start_time = 023000;

EXEC msdb.dbo.sp_attach_schedule @job_name = @JobName, @schedule_name = N'Homebuilding_Analytics - daily 02:30';
EXEC msdb.dbo.sp_add_jobserver  @job_name = @JobName;
GO
