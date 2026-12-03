use strict;

## no critic

use File::Basename;
use Cwd;
use lib Cwd::abs_path(File::Basename::dirname(__FILE__) . '/../../../../../');

use Getopt::Long qw(GetOptions);
use Fcntl qw(LOCK_EX LOCK_NB);

use CTSMS::BulkProcessor::Globals qw(
    $ctsmsrestapi_username
    $ctsmsrestapi_jwt_validity_secs
);
use CTSMS::BulkProcessor::ConnectorPool qw(
    get_ctsms_restapi
);
use CTSMS::BulkProcessor::RestConnector qw(
    get_username_from_jwt
);
use CTSMS::BulkProcessor::Projects::ETL::Duplicates::Settings qw(
    $output_path
    $skip_errors
    $defaultsettings
    $defaultconfig
    $force
    $dry
    check_dry
);
use CTSMS::BulkProcessor::Projects::ETL::Job qw(
    $job_id
    update_job
);
use CTSMS::BulkProcessor::RestRequests::ctsms::shared::JobService::Job qw(
    $PROCESSING_JOB_STATUS
    $FAILED_JOB_STATUS
    $OK_JOB_STATUS
);
use CTSMS::BulkProcessor::Logging qw(
    init_log
    getlogger
    $attachmentlogfile
    scriptinfo
    cleanuplogfiles
    $currentlogfile
);
use CTSMS::BulkProcessor::LogError qw (
    completion
    done
    scriptwarn
    scripterror
    filewarn
    fileerror
    $cli
);
use CTSMS::BulkProcessor::LoadConfig qw(
    load_config
    $SIMPLE_CONFIG_TYPE
    $YAML_CONFIG_TYPE
    $ANY_CONFIG_TYPE
);
use CTSMS::BulkProcessor::Array qw(removeduplicates);
use CTSMS::BulkProcessor::Utils qw(getscriptpath prompt cleanupdir);
use CTSMS::BulkProcessor::Mail qw(
    cleanupmsgfiles
);

use CTSMS::BulkProcessor::SqlConnectors::SQLiteDB qw(cleanupdbfiles);

use CTSMS::BulkProcessor::Projects::ETL::Duplicates::ProjectConnectorPool qw(destroy_all_dbs);


use CTSMS::BulkProcessor::Projects::ETL::Duplicates::Process qw(
    import_proband
    create_duplicate
    update_proband
);

my @TASK_OPTS = ();

my $tasks = [];

my $cleanup_task_opt = 'cleanup';
push(@TASK_OPTS,$cleanup_task_opt);

my $cleanup_all_task_opt = 'cleanup_all';
push(@TASK_OPTS,$cleanup_all_task_opt);

my $import_proband_task_opt = 'import_proband';
push(@TASK_OPTS,$import_proband_task_opt);

my $create_duplicate_task_opt = 'create_duplicate';
push(@TASK_OPTS,$create_duplicate_task_opt);

my $update_proband_task_opt = 'update_proband';
push(@TASK_OPTS,$update_proband_task_opt);

my $auth;

if (init()) {
    # a failed run ends with a non-zero exit code (the job dispatcher reports it)
    exit(main() ? 0 : 1);
} else {
    exit(1);
}

sub init {

    my $configfile = $defaultconfig;
    my $settingsfile = $defaultsettings;

    return 0 unless GetOptions(
        "config=s" => \$configfile,
        "settings=s" => \$settingsfile,
        "task=s" => $tasks,
        "skip-errors" => \$skip_errors,
        "force" => \$force,
        "dry" => \$dry,
        "auth=s" => \$auth, # a job started by ctsms (e.g. the weekly site job): the JWT of the site's cron user
        "jid=i" => \$job_id,
    );

    # a job (-jid) runs in a working directory of its own (config.job.cfg sets no working_path, so each run gets a
    # temporary one), so the jobs of several sites run at the same time; a command line run shares the configured
    # working directory and gives up while another one runs
    if (not $job_id) {
        unless (flock DATA, LOCK_EX | LOCK_NB) { # not tested on windows yet
            scripterror(getscriptpath() . ' already running',getlogger(getscriptpath()));
        }
    }

    my $result = load_config($configfile);
    init_log();
    eval {
        # a job started by ctsms gets the JWT in the environment (not visible in the process list like -auth):
        $auth = $ENV{CTSMS_JWT} if (not $auth and $ENV{CTSMS_JWT});
        if ($auth) {
            # the JWT replaces the username/password of the config (the probands of the user's site are processed):
            $ctsmsrestapi_username = get_username_from_jwt($auth);
            my $api = get_ctsms_restapi();
            $api->jwt($auth);
            $api->extend_jwt_validity($ctsmsrestapi_jwt_validity_secs);
        }
        $result &= load_config($settingsfile,\&CTSMS::BulkProcessor::Projects::ETL::Duplicates::Settings::update_settings,$YAML_CONFIG_TYPE);
        # the job (-jid): its status and output, and its email recipients for the completion mail
        $result &= load_config($settingsfile,\&CTSMS::BulkProcessor::Projects::ETL::Job::update_settings,$YAML_CONFIG_TYPE);
    };
    if (my $err = $@) {
        $result = 0;
        chomp($err);
        warn($err . "\n");
        eval {
            update_job($FAILED_JOB_STATUS);
        };
    }

    return $result;

}

sub main {

    my @messages = ( 'Detect and mark subject duplicates:' );
    my @attachmentfiles = ();
    my $result = 1;
    my $completion = 0;

    update_job($PROCESSING_JOB_STATUS);

    if (defined $tasks and 'ARRAY' eq ref $tasks and (scalar @$tasks) > 0) {

        foreach my $task (@$tasks) {

            if (lc($cleanup_task_opt) eq lc($task)) {
                $result &= cleanup_task(\@messages,0) if taskinfo($cleanup_task_opt,$result);

            } elsif (lc($cleanup_all_task_opt) eq lc($task)) {
                $result &= cleanup_task(\@messages,1) if taskinfo($cleanup_all_task_opt,$result);

            } elsif (lc($import_proband_task_opt) eq lc($task)) {
                $result &= import_proband_task(\@messages) if taskinfo($import_proband_task_opt,$result);

            } elsif (lc($create_duplicate_task_opt) eq lc($task)) {
                $result &= create_duplicate_task(\@messages) if taskinfo($create_duplicate_task_opt,$result);

            } elsif (lc($update_proband_task_opt) eq lc($task)) {
                if (taskinfo($update_proband_task_opt,$result)) {
                    next unless check_dry();
                    $result &= update_proband_task(\@messages,\$completion);
                }

            } else {
                $result = 0;
                scripterror("unknown task option '" . $task . "', must be one of " . join(', ',@TASK_OPTS),getlogger(getscriptpath()));
                last;
            }
        }
        destroy_all_dbs();
    } else {
        $result = 0;
        scripterror('at least one task option is required. supported tasks: ' . join(', ',@TASK_OPTS),getlogger(getscriptpath()));
    }

    push(@attachmentfiles,$attachmentlogfile);
    my $job = !$cli; # the Job module clears $cli when it loaded a job
    $cli = 1;
    eval {
        if ($result and $completion) {
            completion(join("\n\n",@messages),\@attachmentfiles,getlogger(getscriptpath()));
        } elsif ($result) {
            done(join("\n\n",@messages),\@attachmentfiles,getlogger(getscriptpath()));
        } else {
            scriptwarn(join("\n\n",@messages),getlogger(getscriptpath()),1);
        }
    };
    # e.g. the completion mail could not be archived: the run fails, after the final job status is posted
    my $finish_error = $@;
    $result = 0 if $finish_error;
    # keep errors catchable while posting the final status (the job output includes the completion log)
    $cli = 0 if $job;

    # a finished run must not stay PROCESSING because of a transient error: a few attempts
    my $status_error;
    foreach my $attempt (1 .. 3) {
        eval {
            update_job($result ? $OK_JOB_STATUS : $FAILED_JOB_STATUS);
        };
        $status_error = $@;
        last unless $status_error;
        sleep(5 * $attempt) if $attempt < 3;
    }
    if ($status_error) {
        $result = 0;
        scriptwarn('update_job failed: ' . $status_error,getlogger(getscriptpath()));
    }
    if ($finish_error) {
        scriptwarn('completion failed: ' . $finish_error,getlogger(getscriptpath()));
    }

    return $result;
}

sub taskinfo {
    my ($task,$result) = @_;
    scriptinfo($result ? "starting task: '$task'" : "skipping task '$task' due to previous problems",getlogger(getscriptpath()));
    return $result;
}

sub cleanup_task {
    my ($messages,$clean_generated) = @_;
    my $result = 0;

        destroy_all_dbs();
        eval {

            cleanupdbfiles() if $clean_generated;
            cleanuplogfiles(\&fileerror,\&filewarn,($currentlogfile,$attachmentlogfile));
            cleanupmsgfiles(\&fileerror,\&filewarn);
            cleanupdir($output_path,1,\&filewarn,getlogger(getscriptpath())) if $clean_generated;
            $result = 1;
        };

    if ($@ or !$result) {
        push(@$messages,'working directory cleanup error');
        return 0;
    } else {
        push(@$messages,'- working directory folders cleaned up');
        return 1;
    }
}

sub import_proband_task {
    my ($messages) = @_;
    my ($result, $warning_count) = (0,0);
    eval {
        ($result, $warning_count) = import_proband();
    };
    my $err = $@;

    if ($err) {

        push(@$messages,'import_proband error: ' . $err);
        return 0;
    } else {
        push(@$messages,'- probands imported');
        return 1;
    }
}

sub create_duplicate_task {
    my ($messages) = @_;
    my ($result, $warning_count) = (0,0);
    eval {
        ($result, $warning_count) = create_duplicate();
    };
    my $err = $@;

    if ($err) {

        push(@$messages,'create_duplicate error: ' . $err);
        return 0;
    } else {
        push(@$messages,'- duplicates identified');
        return 1;
    }
}

sub update_proband_task {
    my ($messages,$completion_ref) = @_;
    my ($result, $warning_count, $updated_proband_count) = (0,0,0);
    eval {
        ($result, $warning_count,$updated_proband_count) = update_proband();
    };
    my $err = $@;

    if ($err) {

        push(@$messages,'update_proband error: ' . $err);
        return 0;
    } else {
        push(@$messages,'- ' . $updated_proband_count . ' probands' . ($dry ? '' : ' updated'));
        $$completion_ref = $updated_proband_count > 0;
        return 1;
    }
}

__DATA__
This exists to allow the locking code at the beginning of the file to work.
DO NOT REMOVE THESE LINES!
