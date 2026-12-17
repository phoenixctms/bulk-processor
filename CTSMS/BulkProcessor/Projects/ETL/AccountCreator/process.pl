use strict;

## no critic

use File::Basename;
use Cwd;
use lib Cwd::abs_path(File::Basename::dirname(__FILE__) . '/../../../../../');

use Getopt::Long qw(GetOptions);

use CTSMS::BulkProcessor::Globals qw(
    $ctsmsrestapi_username
    $ctsmsrestapi_jwt_validity_secs
    $emailenable
    $working_path
    create_path
);
use CTSMS::BulkProcessor::ConnectorPool qw(
    get_ctsms_restapi
);
use CTSMS::BulkProcessor::RestConnector qw(
    get_username_from_jwt
);
use CTSMS::BulkProcessor::Projects::ETL::Job qw(
    $job_id
    @job_file
    update_job
);
use CTSMS::BulkProcessor::Projects::ETL::AccountCreator::Settings qw(
    $defaultsettings
    $defaultconfig
    $force
    $upload
    $timezone
    $account_trial_id
    $input_path
    $lockfile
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
    $YAML_CONFIG_TYPE
);
use CTSMS::BulkProcessor::Utils qw(getscriptpath prompt checkrunning releaselock);
use CTSMS::BulkProcessor::Mail qw(
    cleanupmsgfiles
);

use CTSMS::BulkProcessor::RestRequests::ctsms::shared::JobService::Job qw(
    $PROCESSING_JOB_STATUS
    $FAILED_JOB_STATUS
    $OK_JOB_STATUS
);

use CTSMS::BulkProcessor::Projects::ETL::AccountCreator qw(
    check_accounts
    create_accounts
    reset_passwords
    send_mails
    write_output_file
);

my @TASK_OPTS = ();

my $tasks = [];
my $file;

my $cleanup_task_opt = 'cleanup';
push(@TASK_OPTS,$cleanup_task_opt);

# dry run: validate and resolve each row, nothing is written:
my $check_accounts_task_opt = 'check_accounts';
push(@TASK_OPTS,$check_accounts_task_opt);

my $create_accounts_task_opt = 'create_accounts';
push(@TASK_OPTS,$create_accounts_task_opt);

# new passwords (and mail texts) for the existing users of the rows:
my $reset_password_task_opt = 'reset_password';
push(@TASK_OPTS,$reset_password_task_opt);

# sends the mail texts of the preceding tasks of this run:
my $send_mail_task_opt = 'send_mail';
push(@TASK_OPTS,$send_mail_task_opt);

# the input file (personal data) and output file (passwords) of a job, deleted when it ends: ctsms keeps them encrypted
my $job_input_file = undef;
my $job_output_file = undef;
END {
    unlink(grep { defined $_; } $job_input_file,$job_output_file);
}

# the output file holds the passwords, the input file personal data: for the user of this process only
umask 0077;

if (init()) {
    exit(main() ? 0 : 1);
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
        "force" => \$force,
        "upload" => \$upload,
        "id=i" => \$account_trial_id,
        "jid=i" => \$job_id,
        "auth=s" => \$auth,
        "file=s" => \$file,
        "tz=s" => \$timezone,
    );

    my $result = load_config($configfile);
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
        # the job first, so an error in the settings file (e.g. a missing secret) is reported there:
        if (defined $job_id) {
            my ($path_result,$job_input_path) = create_path($working_path . 'input',$input_path,1,\&fileerror,getlogger(getscriptpath()));
            $result &= $path_result;
            $result &= CTSMS::BulkProcessor::Projects::ETL::Job::update_settings({},$settingsfile,input_path => $job_input_path);
            $job_input_file = $job_file[0] if scalar @job_file;
        }
        $result &= load_config($settingsfile,\&CTSMS::BulkProcessor::Projects::ETL::AccountCreator::Settings::update_settings,$YAML_CONFIG_TYPE);
    };
    if (my $err = $@) {
        $result = 0;
        chomp($err);
        warn($err . "\n");
    }
    unless ($result) {
        eval {
            update_job($FAILED_JOB_STATUS);
        };
    }

    return $result;

}

sub main {

    my @messages = ( 'Account creation:' );
    my @attachmentfiles = ();
    my $result = 1;
    my $completion = 0;
    my $output = 0;

    update_job($PROCESSING_JOB_STATUS);
    # one run at a time: institutions, persons and usernames are shared by all trials. The lock file is opened by jobs
    # (tomcat) and runs on the command line (other users).
    umask 0000;
    my $locked = checkrunning($lockfile,sub {
        scriptwarn(@_);
        update_job($FAILED_JOB_STATUS);
        return 0;
    },getlogger(getscriptpath()));
    umask 0077;
    return 0 unless $locked;
    # all task names are checked first: an unknown one must not stop the run after accounts were changed
    my @unknown_tasks = grep { my $task = $_; not grep { lc($_) eq lc($task); } @TASK_OPTS; } @{$tasks // []};
    if (@unknown_tasks) {
        scriptwarn("unknown task option(s) '" . join("', '",@unknown_tasks) . "', must be one of " . join(', ',@TASK_OPTS),getlogger(getscriptpath()));
        update_job($FAILED_JOB_STATUS);
        releaselock();
        return 0;
    }
    if (defined $tasks and 'ARRAY' eq ref $tasks and (scalar @$tasks) > 0) {

        foreach my $task (@$tasks) {

            if (lc($cleanup_task_opt) eq lc($task)) {
                $result &= cleanup_task(\@messages) if taskinfo($cleanup_task_opt,\$result);

            } elsif (lc($check_accounts_task_opt) eq lc($task)) {
                $result &= accounts_task(\@messages,$check_accounts_task_opt,\&check_accounts) if taskinfo($check_accounts_task_opt,\$result);
                $output = 1;

            } elsif (lc($create_accounts_task_opt) eq lc($task)) {
                $result &= accounts_task(\@messages,$create_accounts_task_opt,\&create_accounts) if taskinfo($create_accounts_task_opt,\$result,
                    check_force => 1,
                    messages => \@messages,
                );
                $output = 1;
                $completion = $result;

            } elsif (lc($reset_password_task_opt) eq lc($task)) {
                $result &= accounts_task(\@messages,$reset_password_task_opt,\&reset_passwords) if taskinfo($reset_password_task_opt,\$result,
                    check_force => 1,
                    messages => \@messages,
                );
                $output = 1;
                $completion = $result;

            } elsif (lc($send_mail_task_opt) eq lc($task)) {
                $result &= send_mail_task(\@messages) if taskinfo($send_mail_task_opt,\$result,
                    check_force => 1,
                    messages => \@messages,
                );

            } else {
                $result = 0;
                scripterror("unknown task option '" . $task . "', must be one of " . join(', ',@TASK_OPTS),getlogger(getscriptpath()));
                last;
            }
            eval {
                update_job($PROCESSING_JOB_STATUS);
            };
        }
    } else {
        $result = 0;
        scripterror('at least one task option is required. supported tasks: ' . join(', ',@TASK_OPTS),getlogger(getscriptpath()));
    }

    # the report and the mail texts (passwords!): output dir, and in a job (--upload) the job file, which ctsms keeps encrypted:
    if ($output) {
        eval {
            my ($outfile,$row_count,$mail_count) = write_output_file($upload and defined $job_id);
            $job_output_file = $outfile if ($upload and defined $job_id);
            push(@messages,"- output file $outfile ($row_count rows, $mail_count mail texts)" . (($upload and defined $job_id) ? ', attached to the job' : ''));
        };
        if (my $err = $@) {
            push(@messages,'output file error: ' . $err);
            $result = 0;
        }
    }

    push(@attachmentfiles,$attachmentlogfile);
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
    $cli = 0;

    my $final_status = $result ? $OK_JOB_STATUS : $FAILED_JOB_STATUS;
    eval {
        update_job($final_status);
    };
    if (my $err = $@) {
        scriptwarn('update_job failed: ' . $err,getlogger(getscriptpath()));
        # ctsms did not get the passwords of the accounts just created: the output file is the only copy
        if (defined $job_output_file) {
            scriptwarn('the output file is kept: ' . $job_output_file,getlogger(getscriptpath()));
            $job_output_file = undef;
        }
    }
    releaselock();

    return $result;
}

sub taskinfo {
    my ($task,$result_ref,%params) = @_;
    my ($check_force,
        $messages) = @params{qw/
        check_force
        messages
    /};
    scriptinfo($$result_ref ? "starting task: '$task'" : "skipping task '$task' due to previous problems",getlogger(getscriptpath()));
    unless (!$check_force or $force or 'yes' eq lc(prompt("Type 'yes' to proceed: "))) {
        push(@$messages,"task '$task' skipped by user") if $messages;
        $$result_ref = 0;
    }
    return $$result_ref;
}

sub cleanup_task {
    my ($messages) = @_;
    my $result = 0;
    eval {
        cleanuplogfiles(\&fileerror,\&filewarn,($currentlogfile,$attachmentlogfile));
        cleanupmsgfiles(\&fileerror,\&filewarn);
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

sub accounts_task {
    my ($messages,$task,$code) = @_;
    my ($result,$ok_count,$refused_count) = (0,0,0);
    eval {
        ($result,$ok_count,$refused_count) = &$code($file);
    };
    my $err = $@;
    if ($err) {
        push(@$messages,"$task error: " . $err);
        return 0;
    } elsif (not $result) {
        push(@$messages,"$task failed");
        return 0;
    } else {
        push(@$messages,"- $task: $ok_count rows ok, $refused_count rows refused");
        return 1;
    }
}

sub send_mail_task {
    my ($messages) = @_;
    # the job always has this task: no failure of an installation that sends no mails (the mail texts are in the output file)
    unless ($emailenable) {
        push(@$messages,'- send_mail: sending mails is disabled (emailenable)');
        return 1;
    }
    my ($sent,$total) = (0,0);
    eval {
        ($sent,$total) = send_mails();
    };
    if (my $err = $@) {
        push(@$messages,'send_mail error: ' . $err);
        return 0;
    }
    push(@$messages,"- send_mail: $sent of $total mails sent");
    return ($sent == $total ? 1 : 0);
}
