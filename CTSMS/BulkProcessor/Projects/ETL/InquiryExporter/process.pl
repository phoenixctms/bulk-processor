use strict;

## no critic

use File::Basename;
use Cwd;
use lib Cwd::abs_path(File::Basename::dirname(__FILE__) . '/../../../../../');

use Getopt::Long qw(GetOptions);

use CTSMS::BulkProcessor::Globals qw(
    $ctsmsrestapi_username
    $ctsmsrestapi_password
    $ctsmsrestapi_jwt_validity_secs
);
use CTSMS::BulkProcessor::ConnectorPool qw(
    get_ctsms_restapi
);
use CTSMS::BulkProcessor::RestConnector qw(
    get_username_from_jwt
);
use CTSMS::BulkProcessor::Projects::ETL::InquirySettings qw(
    $output_path
    $skip_errors
    $timezone
    $ctsms_base_url
    $inquiry_trial_id
    $lockfile
    $input_path
);
use CTSMS::BulkProcessor::Projects::ETL::Job qw(
    $job_id
    @job_file
    update_job
);
use CTSMS::BulkProcessor::Projects::ETL::InquiryExporter::Settings qw(
    $defaultsettings
    $defaultconfig
    $force
);
use CTSMS::BulkProcessor::Projects::ETL::ProbandCriteria qw(
    $proband_criteria_label
    $proband_criteria_category
    proband_criteria_active
    resolve_proband_criteria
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
use CTSMS::BulkProcessor::Utils qw(getscriptpath prompt cleanupdir checkrunning releaselock);
use CTSMS::BulkProcessor::Mail qw(
    cleanupmsgfiles
);
use CTSMS::BulkProcessor::SqlConnectors::CSVDB qw(cleanupcsvdirs);
use CTSMS::BulkProcessor::SqlConnectors::SQLiteDB qw(cleanupdbfiles);

use CTSMS::BulkProcessor::Projects::ETL::InquiryConnectorPool qw(destroy_all_dbs);


use CTSMS::BulkProcessor::RestRequests::ctsms::shared::JobService::Job qw(
    $PROCESSING_JOB_STATUS
    $FAILED_JOB_STATUS
    $OK_JOB_STATUS
);

use CTSMS::BulkProcessor::Projects::ETL::InquiryExport qw(
    export_inquiry_data_vertical
    export_inquiry_data_horizontal

    publish_inquiry_data_sqlite
    publish_inquiry_data_horizontal_csv
    publish_inquiry_data_sav
    publish_inquiry_data_sas
    publish_inquiry_data_xls

    publish_inquiry_data_pdfs
    publish_inquiry_data_files
);

my @TASK_OPTS = ();

my $tasks = [];

my $cleanup_task_opt = 'cleanup';
push(@TASK_OPTS,$cleanup_task_opt);

my $cleanup_all_task_opt = 'cleanup_all';
push(@TASK_OPTS,$cleanup_all_task_opt);

my $export_inquiry_data_vertical_task_opt = 'export_inquiry_data_vertical';
push(@TASK_OPTS,$export_inquiry_data_vertical_task_opt);

my $export_inquiry_data_horizontal_task_opt = 'export_inquiry_data_horizontal';
push(@TASK_OPTS,$export_inquiry_data_horizontal_task_opt);

my $publish_inquiry_data_sqlite_task_opt = 'publish_inquiry_data_sqlite';
push(@TASK_OPTS,$publish_inquiry_data_sqlite_task_opt);

my $publish_inquiry_data_horizontal_csv_task_opt = 'publish_inquiry_data_horizontal_csv';
push(@TASK_OPTS,$publish_inquiry_data_horizontal_csv_task_opt);

my $publish_inquiry_data_sav_task_opt = 'publish_inquiry_data_sav';
push(@TASK_OPTS,$publish_inquiry_data_sav_task_opt);

my $publish_inquiry_data_sas_task_opt = 'publish_inquiry_data_sas';
push(@TASK_OPTS,$publish_inquiry_data_sas_task_opt);

my $publish_inquiry_data_xls_task_opt = 'publish_inquiry_data_xls';
push(@TASK_OPTS,$publish_inquiry_data_xls_task_opt);

my $publish_inquiry_data_pdfs_task_opt = 'publish_inquiry_data_pdfs';
push(@TASK_OPTS,$publish_inquiry_data_pdfs_task_opt);

my $publish_inquiry_data_files_task_opt = 'publish_inquiry_data_files';
push(@TASK_OPTS,$publish_inquiry_data_files_task_opt);

my $upload_files = 0;
my $exported_vertical = 0;
my $exported_horizontal = 0;

if (init()) {
    my $result = main();
    # A run without --query keeps the historical exit 0. With --query, a failed
    # or refused task has to be visible to the job runner.
    exit(1) if proband_criteria_active() and not $result;
    exit(0);
} else {
    exit(1);
}

sub init {

    my $configfile = $defaultconfig;
    my $settingsfile = $defaultsettings;

    my $auth;
    return 0 unless GetOptions(
        "config=s" => \$configfile,
        "settings=s" => \$settingsfile,
        "task=s" => $tasks,
        "skip-errors" => \$skip_errors,
        "force" => \$force,
        "id=i" => \$inquiry_trial_id,
        "jid=i" => \$job_id,
        "auth=s" => \$auth,
        "upload" => \$upload_files,
        "tz=s" => \$timezone,
        "query=s" => \$proband_criteria_label,
        "query-category=s" => \$proband_criteria_category,
    );

    my $result = load_config($configfile);
    #support jwt via args for jobs:
    init_log();
    eval {
        # a job started by ctsms gets the JWT in the environment (not visible in the process list like -auth):
        $auth = $ENV{CTSMS_JWT} if (not $auth and $ENV{CTSMS_JWT});
        if ($auth) {
            $ctsmsrestapi_username = get_username_from_jwt($auth);
            my $api = get_ctsms_restapi();
            $api->jwt($auth);
            $api->extend_jwt_validity($ctsmsrestapi_jwt_validity_secs);
        }
        $result &= load_config($settingsfile,\&CTSMS::BulkProcessor::Projects::ETL::InquirySettings::update_settings,$YAML_CONFIG_TYPE);
        $result &= load_config($settingsfile,\&CTSMS::BulkProcessor::Projects::ETL::InquiryExporter::Settings::update_settings,$YAML_CONFIG_TYPE);
        $result &= load_config($settingsfile,\&CTSMS::BulkProcessor::Projects::ETL::Job::update_settings,$YAML_CONFIG_TYPE,undef,
            input_path => $input_path,
        );
    };
    if (my $err = $@) {
        $result = 0;
        # terminate()/scripterror croak inside the eval above; re-surface so the
        # console still shows the failure (e.g. invalid --id / trial id).
        chomp($err);
        warn($err . "\n");
        eval {
            update_job($FAILED_JOB_STATUS);
        };
    }

    return $result;

}

sub main {

    my @messages = ( 'Trial inquiry export/data aggregation:' );
    my @attachmentfiles = ();
    my $result = 1;
    my $completion = 0;

    update_job($PROCESSING_JOB_STATUS);
    return 0 unless checkrunning(sprintf($lockfile,$inquiry_trial_id),sub {
        scriptwarn(@_);
        update_job($FAILED_JOB_STATUS);
        return 0;
    },getlogger(getscriptpath()));
    eval {
        resolve_proband_criteria();
    };
    if (my $err = $@) {
        eval {
            update_job($FAILED_JOB_STATUS);
        };
        die $err;
    }
    if (defined $tasks and 'ARRAY' eq ref $tasks and (scalar @$tasks) > 0) {

        foreach my $task (@$tasks) {

            if (lc($cleanup_task_opt) eq lc($task)) {
                $result &= cleanup_task(\@messages,0) if taskinfo($cleanup_task_opt,\$result);

            } elsif (lc($cleanup_all_task_opt) eq lc($task)) {
                $result &= cleanup_task(\@messages,1) if taskinfo($cleanup_all_task_opt,\$result);

            } elsif (lc($export_inquiry_data_vertical_task_opt) eq lc($task)) {
                if (taskinfo($export_inquiry_data_vertical_task_opt,\$result,1)) {
                    $result &= export_inquiry_data_vertical_task(\@messages);
                    $exported_vertical = 1 if $result;
                }
            } elsif (lc($export_inquiry_data_horizontal_task_opt) eq lc($task)) {
                if (taskinfo($export_inquiry_data_horizontal_task_opt,\$result,1)) {
                    $result &= export_inquiry_data_horizontal_task(\@messages);
                    $exported_horizontal = 1 if $result;
                }

            } elsif (lc($publish_inquiry_data_sqlite_task_opt) eq lc($task)) {
                $result &= publish_inquiry_data_sqlite_task(\@messages,\@attachmentfiles) if taskinfo($publish_inquiry_data_sqlite_task_opt,\$result,1);
                $completion = $result;
            } elsif (lc($publish_inquiry_data_horizontal_csv_task_opt) eq lc($task)) {
                $result &= publish_inquiry_data_horizontal_csv_task(\@messages,\@attachmentfiles) if taskinfo($publish_inquiry_data_horizontal_csv_task_opt,\$result,1);
                $completion = $result;
            } elsif (lc($publish_inquiry_data_sav_task_opt) eq lc($task)) {
                $result &= publish_inquiry_data_sav_task(\@messages,\@attachmentfiles) if taskinfo($publish_inquiry_data_sav_task_opt,\$result,1);
                $completion = $result;
            } elsif (lc($publish_inquiry_data_sas_task_opt) eq lc($task)) {
                $result &= publish_inquiry_data_sas_task(\@messages,\@attachmentfiles) if taskinfo($publish_inquiry_data_sas_task_opt,\$result,1);
                $completion = $result;
            } elsif (lc($publish_inquiry_data_xls_task_opt) eq lc($task)) {
                $result &= publish_inquiry_data_xls_task(\@messages,\@attachmentfiles) if taskinfo($publish_inquiry_data_xls_task_opt,\$result,1);
                $completion = $result;

            } elsif (lc($publish_inquiry_data_pdfs_task_opt) eq lc($task)) {
                $result &= publish_inquiry_data_pdfs_task(\@messages,\@attachmentfiles) if taskinfo($publish_inquiry_data_pdfs_task_opt,\$result,1);
                $completion = $result;
            } elsif (lc($publish_inquiry_data_files_task_opt) eq lc($task)) {
                $result &= publish_inquiry_data_files_task(\@messages,\@attachmentfiles) if taskinfo($publish_inquiry_data_files_task_opt,\$result,1);
                $completion = $result;

            } else {
                $result = 0;
                scripterror("unknown task option '" . $task . "', must be one of " . join(', ',@TASK_OPTS),getlogger(getscriptpath()));
                last;
            }
            eval {
                update_job($PROCESSING_JOB_STATUS);
            };
        }
        destroy_all_dbs();
    } else {
        $result = 0;
        scripterror('at least one task option is required. supported tasks: ' . join(', ',@TASK_OPTS),getlogger(getscriptpath()));
    }

    push(@attachmentfiles,$attachmentlogfile);
    $cli = 1;
    eval {
        if ($result and $completion) {
            if ($upload_files) {
                push(@messages,"Visit $ctsms_base_url/trial/trial.jsf?trialid=$inquiry_trial_id to download files.");
            }
            completion(join("\n\n",@messages),\@attachmentfiles,getlogger(getscriptpath()));
        } elsif ($result) {
            done(join("\n\n",@messages),\@attachmentfiles,getlogger(getscriptpath()));
        } else {
            scriptwarn(join("\n\n",@messages),getlogger(getscriptpath()),1);
        }
    };
    # Keep terminate() catchable while posting final status (jobOutput includes completion log).
    $cli = 0;
    my $final_status = $result ? $OK_JOB_STATUS : $FAILED_JOB_STATUS;
    eval {
        update_job($final_status);
    };
    if (my $err = $@) {
        scriptwarn('update_job failed: ' . $err,getlogger(getscriptpath()));
    }
    releaselock();

    return $result;
}

sub taskinfo {
    my ($task,$result_ref,$inquiry_trial_id_required) = @_;
    scriptinfo($$result_ref ? "starting task: '$task'" : "skipping task '$task' due to previous problems",getlogger(getscriptpath()));
    if ($inquiry_trial_id_required and (not defined $inquiry_trial_id or length($inquiry_trial_id) == 0)) {
        scripterror("trial id required",getlogger(getscriptpath()));
        $$result_ref = 0;
    }
    return $$result_ref;
}

sub cleanup_task {
    my ($messages,$clean_generated) = @_;
    my $result = 0;
    if (!$clean_generated or $force or 'yes' eq lc(prompt("Type 'yes' to proceed: "))) {
        eval {
            cleanupcsvdirs() if $clean_generated;
            cleanupdbfiles() if $clean_generated;
            cleanuplogfiles(\&fileerror,\&filewarn,($currentlogfile,$attachmentlogfile));
            cleanupmsgfiles(\&fileerror,\&filewarn);
            cleanupdir($output_path,1,\&filewarn,getlogger(getscriptpath())) if $clean_generated;
            $result = 1;
        };
    }
    if ($@ or !$result) {
        push(@$messages,'working directory cleanup error');
        return 0;
    } else {
        if ($clean_generated) {
            $exported_vertical = 0;
            $exported_horizontal = 0;
        }
        push(@$messages,'- working directory folders cleaned up');
        return 1;
    }
}

sub _query_requires_same_run_export {
    my ($task,$messages,$needs_vertical,$needs_horizontal) = @_;
    return 0 unless proband_criteria_active();
    my @missing = ();
    push(@missing,$export_inquiry_data_vertical_task_opt) if $needs_vertical and not $exported_vertical;
    push(@missing,$export_inquiry_data_horizontal_task_opt) if $needs_horizontal and not $exported_horizontal;
    return 0 unless @missing;
    push(@$messages,"$task with --query requires " . join(' and ',@missing) . ' in the same run');
    return 1;
}

sub export_inquiry_data_vertical_task {
    my ($messages) = @_;
    my ($result, $warning_count) = (0,0);
    eval {
        ($result, $warning_count) = export_inquiry_data_vertical();
    };
    my $err = $@;
    if ($err or not $result) {
        push(@$messages,'export_inquiry_data_vertical error' . ($err ? ': ' . $err : ''));
        return 0;
    } else {
        push(@$messages,'- vertical inquiry data prepared');
        return 1;
    }
}

sub export_inquiry_data_horizontal_task {
    my ($messages) = @_;
    my ($result, $warning_count) = (0,0);
    eval {
        ($result, $warning_count) = export_inquiry_data_horizontal();
    };
    my $err = $@;
    if ($err or not $result) {
        push(@$messages,'export_inquiry_data_horizontal error' . ($err ? ': ' . $err : ''));
        return 0;
    } else {
        push(@$messages,'- horizontal inquiry data prepared');
        return 1;
    }
}

sub publish_inquiry_data_sqlite_task {
    my ($messages,$attachmentfiles) = @_;
    return 0 if _query_requires_same_run_export('publish_inquiry_data_sqlite',$messages,1,0);
    my $out = undef;
    eval {
        ($out,@job_file) = publish_inquiry_data_sqlite($upload_files);
    };
    my $err = $@;
    if ($err) {
        push(@$messages,'publish_inquiry_data_sqlite error: ' . $err);
        return 0;
    } else {
        push(@$messages,"- file '$out->{title}' (file ID $out->{id}) added to the '$out->{trial}->{name}' trial") if $out;
        return 1;
    }
}

sub publish_inquiry_data_horizontal_csv_task {
    my ($messages,$attachmentfiles) = @_;
    return 0 if _query_requires_same_run_export('publish_inquiry_data_horizontal_csv',$messages,0,1);
    my $out = undef;
    eval {
        ($out,@job_file) = publish_inquiry_data_horizontal_csv($upload_files);
    };
    my $err = $@;
    if ($err) {
        push(@$messages,'publish_inquiry_data_horizontal_csv error: ' . $err);
        return 0;
    } else {
        push(@$messages,"- file '$out->{title}' (file ID $out->{id}) added to the '$out->{trial}->{name}' trial") if $out;
        push(@$messages,'- publish_inquiry_data_horizontal_csv finished (specify --upload to store the files)') unless $out;
        return 1;
    }
}

sub publish_inquiry_data_sav_task {
    my ($messages,$attachmentfiles) = @_;
    return 0 if _query_requires_same_run_export('publish_inquiry_data_sav',$messages,0,1);
    my $out = undef;
    eval {
        ($out,@job_file) = publish_inquiry_data_sav($upload_files);
    };
    my $err = $@;
    if ($err) {
        push(@$messages,'publish_inquiry_data_sav error: ' . $err);
        return 0;
    } else {
        push(@$messages,"- file '$out->{title}' (file ID $out->{id}) added to the '$out->{trial}->{name}' trial") if $out;
        push(@$messages,'- publish_inquiry_data_sav finished (specify --upload to store the files)') unless $out;
        return 1;
    }
}

sub publish_inquiry_data_sas_task {
    my ($messages,$attachmentfiles) = @_;
    return 0 if _query_requires_same_run_export('publish_inquiry_data_sas',$messages,0,1);
    my $out = undef;
    eval {
        ($out,@job_file) = publish_inquiry_data_sas($upload_files);
    };
    my $err = $@;
    if ($err) {
        push(@$messages,'publish_inquiry_data_sas error: ' . $err);
        return 0;
    } else {
        push(@$messages,"- file '$out->{title}' (file ID $out->{id}) added to the '$out->{trial}->{name}' trial") if $out;
        push(@$messages,'- publish_inquiry_data_sas finished (specify --upload to store the files)') unless $out;
        return 1;
    }
}

sub publish_inquiry_data_xls_task {
    my ($messages,$attachmentfiles) = @_;
    return 0 if _query_requires_same_run_export('publish_inquiry_data_xls',$messages,1,1);
    my $out = undef;
    eval {
        ($out,@job_file) = publish_inquiry_data_xls($upload_files);
    };
    my $err = $@;
    if ($err) {
        push(@$messages,'publish_inquiry_data_xls error: ' . $err);
        return 0;
    } else {
        push(@$messages,"- file '$out->{title}' (file ID $out->{id}) added to the '$out->{trial}->{name}' trial") if $out;
        push(@$messages,'- publish_inquiry_data_xls finished (specify --upload to store the files)') unless $out;
        return 1;
    }
}

sub publish_inquiry_data_files_task {
    my ($messages,$attachmentfiles) = @_;
    my ($uploads, $errors) = (undef,undef);
    eval {
        ($uploads, $errors) = publish_inquiry_data_files($upload_files);
    };
    my $err = $@;
    if ($err) {
        push(@$messages,'publish_inquiry_data_files error: ' . $err);
        return 0;
    } else {
        foreach my $upload (@$uploads) {
            my ($out,$filename) = @$upload;
            push(@$messages,"- file '$out->{title}' (file ID $out->{id}) added to the '$out->{trial}->{name}' trial");
        }
        # files that are too large etc. do not fail the export
        push(@$messages,@$errors);
        if (not $upload_files) {
            push(@$messages,'- publish_inquiry_data_files finished (specify --upload to store the files)');
        } elsif ((scalar @$uploads) == 0 and (scalar @$errors) == 0) {
            push(@$messages,'- publish_inquiry_data_files finished (no files exported)');
        }
        return 1;
    }
}

sub publish_inquiry_data_pdfs_task {
    my ($messages,$attachmentfiles) = @_;
    my ($result, $warning_count, $uploads) = (0,0,undef);
    eval {
        ($result, $warning_count, $uploads) = publish_inquiry_data_pdfs($upload_files);
    };
    my $err = $@;
    if ($err) {
        push(@$messages,'publish_inquiry_data_pdfs error: ' . $err);
        return 0;
    } else {
        foreach my $upload (@$uploads) {
            my ($out,$filename) = @$upload;
            push(@$messages,"- file '$out->{title}' (file ID $out->{id}) added to the '$out->{trial}->{name}' trial");
        }
        push(@$messages,'- publish_inquiry_data_pdfs finished (specify --upload to store the files)') unless ('ARRAY' eq ref $uploads and (scalar @$uploads > 0));
        return 1;
    }
}
