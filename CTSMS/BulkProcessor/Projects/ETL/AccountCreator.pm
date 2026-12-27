package CTSMS::BulkProcessor::Projects::ETL::AccountCreator;
use strict;

## no critic

use utf8;
use Encode qw();
use Unicode::Normalize qw();

use Excel::Writer::XLSX qw();

use CTSMS::BulkProcessor::Globals qw(
    $ctsmsrestapi_username
    $sender_address
);

use CTSMS::BulkProcessor::Projects::ETL::AccountCreator::Settings qw(
    $account_trial_id
    $output_path
    $ctsms_base_url
    $account_import_filename
    $mail_templates_path
    $default_language
    $auth_method
    $auth_provider
    $ldap_account_label
    $oidc_account_label
    $signature_email
    $sender_first_name
    $handbook_link_pattern
    $default_role
    $institution_category
    $department_category
    $email_contact_detail_type
    $mobile_contact_detail_type
    $address_type
    $email_notify
    $cc_job_user
    @bcc
    $default_country
    @default_permission_profiles
    $department_password_secret
    $password_validity
    $enable_2fa
    $otp_type
    $trusted_host_2fa_required
);

use CTSMS::BulkProcessor::Projects::ETL::Job qw(
    update_job
    @job_file
);

use CTSMS::BulkProcessor::Projects::ETL::Import qw(
    get_input_filename
    get_importer
    mark_utf8
    valid_excel_to_date
);

use CTSMS::BulkProcessor::Logging qw(
    getlogger
    scriptinfo
);
use CTSMS::BulkProcessor::LogError qw(
    scriptwarn
    scripterror
);

use CTSMS::BulkProcessor::LoadConfig qw(get_secret);
use CTSMS::BulkProcessor::Mail qw(send_email);
use CTSMS::BulkProcessor::Utils qw(trim timestampdigits);

use CTSMS::BulkProcessor::RestRequests::ctsms::shared::HyperlinkService::Hyperlink qw();
use CTSMS::BulkProcessor::RestRequests::ctsms::shared::JobService::Job qw(
    $PROCESSING_JOB_STATUS
);
use CTSMS::BulkProcessor::RestRequests::ctsms::shared::SelectionSetService::Department qw();
use CTSMS::BulkProcessor::RestRequests::ctsms::shared::SelectionSetService::StaffCategory qw();
use CTSMS::BulkProcessor::RestRequests::ctsms::shared::SelectionSetService::TeamMemberRole qw();
use CTSMS::BulkProcessor::RestRequests::ctsms::shared::SelectionSetService::Locale qw();
use CTSMS::BulkProcessor::RestRequests::ctsms::shared::SelectionSetService::OTPAuthenticatorType qw();
use CTSMS::BulkProcessor::RestRequests::ctsms::shared::SelectionSetService::PermissionProfile qw();
use CTSMS::BulkProcessor::RestRequests::ctsms::shared::SelectionSetService::ContactDetailType qw();
use CTSMS::BulkProcessor::RestRequests::ctsms::shared::SelectionSetService::AddressType qw();
use CTSMS::BulkProcessor::RestRequests::ctsms::shared::ToolsService::Password qw();
use CTSMS::BulkProcessor::RestRequests::ctsms::staff::StaffService::Staff qw();
use CTSMS::BulkProcessor::RestRequests::ctsms::staff::StaffService::StaffContactDetailValue qw();
use CTSMS::BulkProcessor::RestRequests::ctsms::staff::StaffService::StaffAddress qw();
use CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::Trial qw();
use CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::TeamMember qw();
use CTSMS::BulkProcessor::RestRequests::ctsms::user::UserService::User qw();

require Exporter;
our @ISA = qw(Exporter);
our @EXPORT_OK = qw(
    check_accounts
    create_accounts
    reset_passwords
    send_mails
    write_output_file
);

# the fixed column order of the input file:
my @COLUMNS = qw(
    site
    prefixed_title
    first_name
    last_name
    postpositioned_title
    date_of_birth
    sex
    category
    email
    mobile
    institution
    department
    trial
    user_site
    language
    otp_type
    password_validity
    role
    username
    auth_method
    auth_provider
    parent_user
    address_for
    street
    house_number
    entrance
    door_number
    zip_code
    city
    province
    country
    sign
    resolve
    verify
    unblind
    setup
);
my @ADDRESS_VALUE_COLUMNS = qw(street house_number entrance door_number zip_code city province);
# team member flags with a column (yes/no; empty: the trial's presets for a new team member, unchanged for an existing one):
my %TEAM_MEMBER_FLAG_COLUMNS = (sign => 'sign', resolve => 'resolve', verify => 'verify',
    unblind => 'unblind', setup => 'setup');
my %YES = map { $_ => 1; } qw(yes y true 1 x ja j);
my %NO = map { $_ => 1; } qw(no n false 0 nein);
my @SEXES = qw(MALE FEMALE TRANSGENDER_MALE TRANSGENDER_FEMALE NOT_KNOWN NOT_APPLICABLE);
my @AUTH_METHODS = qw(LOCAL LDAP OIDC);
my @ADDRESS_TARGETS = qw(person department institution);
my $NO_OTP = 'NONE';
my $NEVER_EXPIRES = 'NEVER';
my $comment_char = '#';
my $page_size = 100;

# the password settings copied from an ancestor user's current password:
my %PASSWORD_BOOLEAN_SETTINGS = map { $_ => 1; } qw(expires prolongable limitLogons limitWrongPasswordAttempts enable2fa);
my @PASSWORD_SETTINGS = qw(
    expires
    prolongable
    validityPeriod
    validityPeriodDays
    limitLogons
    maxSuccessfulLogons
    limitWrongPasswordAttempts
    maxWrongPasswordAttemptsSinceLastSuccessfulLogon
    enable2fa
    otpType
);

# results of this run (report and mail texts), for write_output_file and send_mails:
my @report = ();
my @mails = ();

sub check_accounts {
    my ($file) = @_;
    return _process_file($file,'check');
}

sub create_accounts {
    my ($file) = @_;
    return _process_file($file,'create');
}

sub reset_passwords {
    my ($file) = @_;
    return _process_file($file,'reset');
}

sub _process_file {

    my ($file,$mode) = @_;

    my $context = {};
    my $result = _init_context($context);
    return (0,0,0) unless $result;

    $file = get_input_filename($file,$account_import_filename);
    my $rows = _read_rows($context,$file);
    return (0,0,0) unless defined $rows;

    my ($ok_count,$refused_count) = (0,0);
    my $rownum_max = (scalar @$rows ? $rows->[-1]->{rownum} : 0);
    foreach my $row (@$rows) {
        update_job($PROCESSING_JOB_STATUS,$row->{rownum},$rownum_max);
        my $plan = _resolve_row($context,$row,$mode);
        _describe_plan($plan,$mode) unless @{$plan->{errors}};
        if (not @{$plan->{errors}} and $mode ne 'check') {
            eval {
                _apply_row($context,$plan,$mode);
            };
            if (my $err = $@) {
                chomp($err);
                $err =~ s/ at \S+ line \d+\.?$//;
                push(@{$plan->{errors}},$err);
            }
        }
        _commit_member($context,$plan,$mode) if (not @{$plan->{errors}} or $plan->{member_written});
        if (@{$plan->{errors}}) {
            $refused_count++;
            scriptwarn("row $row->{rownum}: " . join('; ',@{$plan->{errors}})
                . (@{$plan->{actions}} ? ' (done before: ' . join(', ',@{$plan->{actions}}) . '; a re-run completes the row)' : ''),getlogger(__PACKAGE__));
        } else {
            $ok_count++;
            scriptinfo("row $row->{rownum}: " . join(', ',@{$plan->{actions}}),getlogger(__PACKAGE__));
        }
        scriptwarn("row $row->{rownum}: " . $_,getlogger(__PACKAGE__)) foreach @{$plan->{warnings}};
        push(@report,_report_row($plan,$mode));
    }
    return (1,$ok_count,$refused_count);

}

# --- context ---------------------------------------------------------------

sub _init_context {

    my ($context) = @_;
    my $result = 1;
    eval {
        $context->{departments} = { map { $_->{nameL10nKey} => $_; } @{CTSMS::BulkProcessor::RestRequests::ctsms::shared::SelectionSetService::Department::get_items()} };
        my $categories = CTSMS::BulkProcessor::RestRequests::ctsms::shared::SelectionSetService::StaffCategory::get_items();
        $context->{person_categories} = { map { $_->{nameL10nKey} => $_; } grep { $_->{person}; } @$categories };
        $context->{organisation_categories} = { map { $_->{nameL10nKey} => $_; } grep { $_->{organisation}; } @$categories };
        $context->{roles} = { map { $_->{nameL10nKey} => $_; } @{CTSMS::BulkProcessor::RestRequests::ctsms::shared::SelectionSetService::TeamMemberRole::get_items()} };
        $context->{locales} = { map { $_->{language} => $_; } @{CTSMS::BulkProcessor::RestRequests::ctsms::shared::SelectionSetService::Locale::get_items()} };
        $context->{otp_types} = { map { $_->{type} => $_; } @{CTSMS::BulkProcessor::RestRequests::ctsms::shared::SelectionSetService::OTPAuthenticatorType::get_items()} };
        $context->{profile_groups} = {};
        $context->{profiles} = {};
        foreach my $profile (@{CTSMS::BulkProcessor::RestRequests::ctsms::shared::SelectionSetService::PermissionProfile::get_items()}) {
            my $group = (ref $profile->{profileGroup} ? $profile->{profileGroup}->{profileGroup} : $profile->{profileGroup});
            $context->{profile_groups}->{$group} = 1;
            $context->{profiles}->{$profile->{profile}} = $group;
        }
        $context->{contact_types} = CTSMS::BulkProcessor::RestRequests::ctsms::shared::SelectionSetService::ContactDetailType::get_staff_items();
        $context->{address_types} = CTSMS::BulkProcessor::RestRequests::ctsms::shared::SelectionSetService::AddressType::get_staff_items();
        $context->{inheritable_properties} = CTSMS::BulkProcessor::RestRequests::ctsms::shared::ToolsService::Password::get_user_inheritable_properties();
        $context->{auth_providers} = { map { $_ => CTSMS::BulkProcessor::RestRequests::ctsms::shared::ToolsService::Password::get_auth_providers($_); } qw(LDAP OIDC) };
        $context->{user_defaults} = CTSMS::BulkProcessor::RestRequests::ctsms::user::UserService::User::get_defaults();
        $context->{staff_defaults} = CTSMS::BulkProcessor::RestRequests::ctsms::staff::StaffService::Staff::get_defaults();
        $context->{address_defaults} = CTSMS::BulkProcessor::RestRequests::ctsms::staff::StaffService::StaffAddress::get_defaults();
        $context->{team_member_defaults} = {};
        $context->{me} = _find_user_by_name($ctsmsrestapi_username);
        $context->{trial} = CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::Trial::get_item($account_trial_id) if defined $account_trial_id;
    };
    if (my $err = $@) {
        chomp($err);
        scripterror('error loading the master data: ' . $err,getlogger(__PACKAGE__));
        return 0;
    }
    unless (defined $context->{me}) {
        scripterror("running user '$ctsmsrestapi_username' not found",getlogger(__PACKAGE__));
        return 0;
    }

    $context->{email_type} = _find_type($context->{contact_types},$email_contact_detail_type);
    $context->{mobile_type} = _find_type($context->{contact_types},$mobile_contact_detail_type);
    $context->{address_type} = _find_type($context->{address_types},$address_type);
    unless ($context->{email_type}) {
        scripterror("unknown staff contact detail type '$email_contact_detail_type' (email_contact_detail_type)",getlogger(__PACKAGE__));
        $result = 0;
    }
    if (length($institution_category) and not $context->{organisation_categories}->{$institution_category}) {
        scripterror("institution_category '$institution_category' is not an organisation category",getlogger(__PACKAGE__));
        $result = 0;
    }
    if (length($department_category) and not $context->{organisation_categories}->{$department_category}) {
        scripterror("department_category '$department_category' is not an organisation category",getlogger(__PACKAGE__));
        $result = 0;
    }
    foreach my $profile (@default_permission_profiles) {
        unless (exists $context->{profiles}->{$profile}) {
            scripterror("unknown permission profile '$profile' in default_permission_profiles",getlogger(__PACKAGE__));
            $result = 0;
        }
    }
    # CC of the account mails: the e-mail addresses of the running user (the job's user), contact details not marked n/a
    $context->{cc} = [];
    if ($cc_job_user and ref $context->{me}->{identity}) {
        eval {
            my %seen = ();
            $context->{cc} = [ grep { length($_) and not $seen{lc($_)}++; } map { $_->{value} // ''; }
                grep { ref $_->{type} and _is_true($_->{type}->{email}) and not _is_true($_->{na}); }
                @{_get_all(sub { return CTSMS::BulkProcessor::RestRequests::ctsms::staff::StaffService::Staff::get_contactdetailvalues($context->{me}->{identity}->{id},shift); })} ];
        };
        if (my $err = $@) {
            chomp($err);
            scriptwarn("e-mail addresses of the running user '$context->{me}->{name}' not available, no CC: $err",getlogger(__PACKAGE__));
        }
    }
    $context->{sender_first_name} = (length($sender_first_name) ? $sender_first_name
        : (ref $context->{me}->{identity} ? $context->{me}->{identity}->{firstName} : '')) // '';
    return $result;

}

# a selection set item by its name l10n key:
sub _find_type {
    my ($types,$key) = @_;
    return undef unless length($key);
    foreach my $type (@$types) {
        return $type if $type->{nameL10nKey} eq $key;
    }
    return undef;
}

# all pages of a REST list
sub _get_all {
    my ($code) = @_;
    my @items = ();
    my $page_num = 1;
    while (1) {
        my $items = &$code({ page_size => $page_size, page_num => $page_num, total_count_expected => 0, });
        last unless (defined $items and scalar @$items);
        push(@items,@$items);
        last if scalar @$items < $page_size;
        $page_num++;
    }
    return \@items;
}

sub _find_user_by_name {
    my ($name) = @_;
    foreach my $user (@{_get_all(sub { return CTSMS::BulkProcessor::RestRequests::ctsms::user::UserService::User::get_list({ name => $name },shift); })}) {
        return $user if $user->{name} eq $name;
    }
    return undef;
}

# --- input -----------------------------------------------------------------

sub _read_rows {

    my ($context,$file) = @_;
    unless (length($file) and -f $file) {
        scripterror('no input file' . (length($file) ? " $file" : ''),getlogger(__PACKAGE__));
        return undef;
    }
    # CSV files with unix line ends as well:
    my %params = ();
    if ($file =~ /\.(csv|txt)$/i) {
        local *F;
        if (open(F,'<:raw',$file)) {
            local $/ = undef;
            my $content = <F>;
            close(F);
            $params{line_separator} = "\n" if index($content,"\r\n") < 0;
        }
    }
    my $importer = get_importer($context,$file,numofthreads => 1,blocksize => 100,%params);
    my @rows = ();
    foreach my $sheet_name ($importer->get_sheet_names($file)) {
        $importer->process(
            file => $file,
            sheet_name => $sheet_name,
            process_code => sub {
                my ($process_context,$rows,$row_offset) = @_;
                my $rownum = $row_offset;
                foreach my $row (@$rows) {
                    $rownum++;
                    next unless (scalar @$row);
                    my @values = map { my $v = trim($_ // ''); utf8::is_utf8($v) ? $v : mark_utf8($v); } @$row;
                    next unless (scalar grep { length($_) > 0; } @values);
                    next if substr($values[0],0,length($comment_char)) eq $comment_char;
                    my %record = ();
                    for (my $i = 0; $i < scalar @COLUMNS; $i++) {
                        $record{$COLUMNS[$i]} = $values[$i] // '';
                    }
                    push(@rows,{ rownum => $rownum, record => \%record, });
                }
                return 1;
            },
            init_process_context_code => sub {},
            uninit_process_context_code => sub {},
            multithreading => 0,
        );
        last; # first sheet only
    }
    return \@rows;

}

sub _normalize_date {
    my ($v) = @_;
    return '' unless length($v);
    return $1 if $v =~ /^(\d{4}-\d{2}-\d{2})/;
    if (my $excel_date = valid_excel_to_date($v)) {
        return substr($excel_date,0,10);
    }
    return sprintf('%04d-%02d-%02d',$3,$2,$1) if $v =~ m{^(\d{1,2})\.(\d{1,2})\.(\d{4})$};
    return undef;
}

# first letter of the first name + last name, lower case, umlauts transcribed, other accents dropped, letters and digits only:
sub _derive_username {
    my ($first_name,$last_name) = @_;
    my $name = lc(substr($first_name,0,1) . $last_name);
    my %umlauts = ( "\x{e4}" => 'ae', "\x{f6}" => 'oe', "\x{fc}" => 'ue', "\x{df}" => 'ss' );
    $name =~ s/([\x{e4}\x{f6}\x{fc}\x{df}])/$umlauts{$1}/g;
    $name = Unicode::Normalize::NFKD($name);
    $name =~ s/\p{Mn}//g;
    $name =~ s/[^a-z0-9]//g;
    return $name;
}

# --- resolve (read only) ---------------------------------------------------

sub _resolve_row {

    my ($context,$row,$mode) = @_;
    my $r = $row->{record};
    my $plan = { rownum => $row->{rownum}, record => $r, errors => [], warnings => [], actions => [], };
    my $errors = $plan->{errors};
    eval {
        _resolve_values($context,$plan);
        _resolve_records($context,$plan) unless @$errors;
        _resolve_changes($context,$plan,$mode) unless (@$errors or $mode eq 'reset');
        _resolve_user($context,$plan,$mode) unless @$errors;
    };
    if (my $err = $@) {
        chomp($err);
        push(@$errors,$err);
    }
    return $plan;

}

sub _resolve_values {

    my ($context,$plan) = @_;
    my $r = $plan->{record};
    my $errors = $plan->{errors};

    foreach my $column (qw(site first_name last_name sex category email)) {
        push(@$errors,"$column missing") unless length($r->{$column});
    }
    # organisations are optional: none (the person gets no parent organisation), one level (institution or department
    # only: the person goes below it) or both
    return if @$errors;

    $plan->{site} = $context->{departments}->{$r->{site}}
        or push(@$errors,"unknown site '$r->{site}', valid: " . join(', ',sort keys %{$context->{departments}}));
    $plan->{user_site} = (length($r->{user_site}) ? $context->{departments}->{$r->{user_site}} : $plan->{site})
        or push(@$errors,"unknown user_site '$r->{user_site}', valid: " . join(', ',sort keys %{$context->{departments}}));
    push(@$errors,"unknown sex '$r->{sex}', valid: " . join(', ',@SEXES)) unless grep { $_ eq $r->{sex}; } @SEXES;
    $plan->{category} = $context->{person_categories}->{$r->{category}}
        or push(@$errors,"unknown person category '$r->{category}', valid: " . _names($context->{person_categories}));
    # several e-mail addresses (separated by , ; or blanks): all become contact details and get the mails and e-mail codes
    my %seen = ();
    $plan->{emails} = [ grep { length($_) and not $seen{lc($_)}++; } split(/[\s,;]+/,$r->{email}) ];
    push(@$errors,"no e-mail address in email '$r->{email}'") unless @{$plan->{emails}};
    foreach my $email (@{$plan->{emails}}) {
        push(@$errors,"invalid email '$email'") unless $email =~ /^[^@\s]+@[^@\s]+\.[^@\s]+$/;
    }
    $plan->{flags} = {};
    foreach my $column (sort keys %TEAM_MEMBER_FLAG_COLUMNS) {
        next unless length($r->{$column});
        if ($YES{lc($r->{$column})}) {
            $plan->{flags}->{$TEAM_MEMBER_FLAG_COLUMNS{$column}} = 1;
        } elsif ($NO{lc($r->{$column})}) {
            $plan->{flags}->{$TEAM_MEMBER_FLAG_COLUMNS{$column}} = 0;
        } else {
            push(@$errors,"invalid $column '$r->{$column}' (yes or no)");
        }
    }
    if (length($r->{date_of_birth})) {
        $plan->{date_of_birth} = _normalize_date($r->{date_of_birth});
        push(@$errors,"invalid date_of_birth '$r->{date_of_birth}' (yyyy-mm-dd)") unless defined $plan->{date_of_birth};
    }

    # trial:
    if (defined $context->{trial}) {
        $plan->{trial} = $context->{trial};
        push(@$errors,"trial '$r->{trial}' is not the trial of the job ('$context->{trial}->{name}')")
            if (length($r->{trial}) and lc($r->{trial}) ne lc($context->{trial}->{name}));
    } elsif (length($r->{trial})) {
        my @trials = grep { lc($_->{name}) eq lc($r->{trial}); }
            @{_get_all(sub { return CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::Trial::get_list({ name => $r->{trial} },shift); })};
        # several trials of that name (e.g. in different sites): refused, the person's site does not tell the trial
        if (scalar @trials == 1) {
            $plan->{trial} = $trials[0];
        } elsif (scalar @trials > 1) {
            push(@$errors,"several trials named '$r->{trial}': " . join(', ',map { "ID $_->{id} ($_->{department}->{nameL10nKey})"; } @trials) . ' (run the job of the trial instead)');
        } else {
            push(@$errors,"no trial named '$r->{trial}'");
        }
    } else {
        push(@$errors,'trial missing');
    }

    # user and password values:
    if (length($r->{language})) {
        push(@$errors,"unknown language '$r->{language}', valid: " . join(', ',sort keys %{$context->{locales}})) unless exists $context->{locales}->{$r->{language}};
    }
    if (length($r->{otp_type})) {
        push(@$errors,"unknown otp_type '$r->{otp_type}', valid: " . join(', ',(sort keys %{$context->{otp_types}}),$NO_OTP))
            unless ($r->{otp_type} eq $NO_OTP or exists $context->{otp_types}->{$r->{otp_type}});
    }
    if (length($r->{password_validity})) {
        push(@$errors,"invalid password_validity '$r->{password_validity}' (a period such as YEAR, a number of days, or $NEVER_EXPIRES)")
            unless $r->{password_validity} =~ /^(\d+|[A-Z_]+)$/;
    }
    $plan->{role} = $context->{roles}->{length($r->{role}) ? $r->{role} : ($default_role // '')}
        or push(@$errors,'unknown or missing role' . (length($r->{role}) ? " '$r->{role}'" : '') . ', valid: ' . _names($context->{roles}));
    $plan->{auth_method} = (length($r->{auth_method}) ? $r->{auth_method} : $auth_method);
    # the LDAP server or OpenID provider, by its key in the ctsms settings or its name:
    $plan->{auth_provider} = (length($r->{auth_provider}) ? $r->{auth_provider} : (length($r->{auth_method}) ? undef : $auth_provider));
    push(@$errors,"unknown auth_method '$plan->{auth_method}', valid: " . join(', ',@AUTH_METHODS)) unless grep { $_ eq $plan->{auth_method}; } @AUTH_METHODS;
    push(@$errors,"auth_method '$plan->{auth_method}' needs an auth_provider")
        if ($plan->{auth_method} =~ /^(LDAP|OIDC)$/ and not length($plan->{auth_provider}));
    $plan->{auth_provider} = _resolve_auth_provider($context,$plan->{auth_method},$plan->{auth_provider},$errors)
        if (length($plan->{auth_provider}) and $context->{auth_providers}->{$plan->{auth_method}});
    push(@$errors,"auth_method 'LOCAL' has no auth_provider") if ($plan->{auth_method} eq 'LOCAL' and length($plan->{auth_provider}));
    $plan->{ldap} = ($plan->{auth_method} eq 'LDAP');
    $plan->{username} = (length($r->{username}) ? $r->{username} : _derive_username($r->{first_name},$r->{last_name}));
    push(@$errors,"invalid username '$plan->{username}'") unless length($plan->{username});
    if (length($r->{mobile})) {
        push(@$errors,"unknown staff contact detail type '$mobile_contact_detail_type' (mobile_contact_detail_type)") unless $context->{mobile_type};
    }
    # the format check of the contact detail types (as ctsms does when saving):
    foreach my $contact ((map { ['email',$_,$context->{email_type}]; } @{$plan->{emails}}),['mobile',$r->{mobile},$context->{mobile_type}]) {
        my ($column,$value,$type) = @$contact;
        next unless (length($value) and $type and length($type->{regExp}));
        my $matches = eval { $value =~ /^(?:$type->{regExp})$/ ? 1 : 0; };
        push(@$errors,"$column '$value' does not match the format of '$type->{name}'") if (defined $matches and not $matches);
    }

    # address:
    if (grep { length($r->{$_}); } @ADDRESS_VALUE_COLUMNS) {
        my @targets = map { trim($_); } split(/,/,$r->{address_for});
        push(@$errors,'address_for missing') unless @targets;
        foreach my $target (@targets) {
            push(@$errors,"unknown address_for '$target', valid: " . join(', ',@ADDRESS_TARGETS)) unless grep { $_ eq $target; } @ADDRESS_TARGETS;
            push(@$errors,"address_for '$target' needs the $target column") if ($target =~ /^(institution|department)$/ and not length($r->{$target}));
        }
        foreach my $column (qw(street house_number zip_code city)) {
            push(@$errors,"address: $column missing") unless length($r->{$column});
        }
        push(@$errors,"unknown staff address type '$address_type' (address_type)") unless $context->{address_type};
        $plan->{address_targets} = \@targets;
    } else {
        $plan->{address_targets} = [];
    }

    # department password of the user site:
    if ($plan->{user_site} and $plan->{user_site}->{id} != $context->{me}->{department}->{id}) {
        my $name = sprintf($department_password_secret,$plan->{user_site}->{nameL10nKey});
        eval {
            $plan->{department_password} = get_secret($name);
        };
        if (my $err = $@ or not length($plan->{department_password})) {
            $err //= '';
            chomp($err);
            $err =~ s/ at \S+ line \d+\.?$//;
            push(@$errors,"department password of site '$plan->{user_site}->{nameL10nKey}' not available (secret '$name'"
                . (length($err) ? ": $err" : '') . ')');
        }
    }

}

sub _names {
    my ($map) = @_;
    return join(', ',map { $_ . ' (' . $map->{$_}->{name} . ')'; } sort keys %$map);
}

# the key of the LDAP server or OpenID provider with the given key or name; upper and lower case, spaces and
# punctuation of the name do not matter:
sub _resolve_auth_provider {

    my ($context,$method,$value,$errors) = @_;
    my $providers = $context->{auth_providers}->{$method};
    return $value if grep { $_->{key} eq $value; } @$providers;
    my $normalize = sub {
        my $name = lc(shift // '');
        $name =~ s/[\W_]+//g;
        return $name;
    };
    my $name = &$normalize($value);
    my @found = (length($name) ? (grep { &$normalize($_->{name}) eq $name; } @$providers) : ());
    return $found[0]->{key} if scalar @found == 1;
    push(@$errors,(@found ? 'ambiguous' : 'unknown') . " auth_provider '$value', valid for $method: "
        . (join(', ',map { $_->{key} . ' (' . ($_->{name} // '') . ')'; } @$providers) || 'none'));
    return undef;

}

sub _resolve_records {

    my ($context,$plan) = @_;
    my $r = $plan->{record};
    my $errors = $plan->{errors};
    my $site_id = $plan->{site}->{id};

    # institution and department (optional): an organisation of that name in the site of the row; without one there, the
    # one of another site is reused (so a name is not created once per site) and reported with its site.
    # The duplicate check of the core also returns organisations named by a part of the words only (a hint for the UI,
    # e.g. 'Innere Medizin' for 'Klinik für Innere Medizin'): only the ones of the whole name count here.
    my $pick = sub {
        my ($label,$where,$candidates) = @_;
        my @in_site = grep { $_->{department}->{id} == $site_id; } @$candidates;
        my @found = (@in_site ? @in_site : @$candidates);
        if (scalar @found > 1) {
            push(@$errors,"several ${label}s like '$r->{$label}'$where" . (@in_site ? ' in the site' : ' in other sites') . ': ' . _candidates(\@found));
            return undef;
        }
        return $found[0];
    };
    my @institutions = (not length($r->{institution})) ? () : grep { not $_->{person} and _organisation_key($_->{organisationName} // $_->{name}) eq _organisation_key($r->{institution}); }
        @{CTSMS::BulkProcessor::RestRequests::ctsms::staff::StaffService::Staff::get_organisation_duplicates($r->{institution})};
    $plan->{institution} = $pick->('institution','',\@institutions);
    delete $plan->{institution} unless $plan->{institution};
    if (length($r->{institution}) and not $plan->{institution} and not @institutions) {
        push(@$errors,'institution_category is not configured') unless length($institution_category);
    }
    # (the duplicate check returns the records without their parent: load the candidates)
    # a department anywhere below the institution (the institution can be the topmost organisation, e.g. in the export
    # of the team member tab); a new department goes directly below the institution. Without an institution: a top-level
    # organisation (one level only), a new department gets no parent.
    my @same_name = (not length($r->{department})) ? () : grep { not $_->{person} and _organisation_key($_->{organisationName} // $_->{name}) eq _organisation_key($r->{department}); }
        @{CTSMS::BulkProcessor::RestRequests::ctsms::staff::StaffService::Staff::get_organisation_duplicates($r->{department})};
    my @departments = (@$errors or (length($r->{institution}) and not $plan->{institution})) ? ()
        : grep { length($r->{institution}) ? _is_below($context,$_,$plan->{institution}->{id}) : not $_->{parent}; }
        map { CTSMS::BulkProcessor::RestRequests::ctsms::staff::StaffService::Staff::get_item($_->{id}); } @same_name;
    $plan->{department} = $pick->('department',(length($r->{institution}) ? ' in the institution' : ' without a parent'),\@departments) unless @$errors;
    delete $plan->{department} unless $plan->{department};
    if (length($r->{department}) and not $plan->{department} and not @departments) {
        push(@$errors,'department_category is not configured') unless length($department_category);
        # a new department must not go unnoticed next to organisations of the same name elsewhere:
        push(@{$plan->{warnings}},"department '$r->{department}' is new " . (length($r->{institution}) ? "below institution '$r->{institution}'" : 'without a parent')
            . ', organisations of the same name: ' . _candidates(\@same_name)) if (@same_name and not @$errors);
    }
    foreach my $label (qw(institution department)) {
        my $organisation = $plan->{$label};
        next unless ($organisation and $organisation->{department}->{id} != $site_id);
        $plan->{$label . '_site'} = $organisation->{department}->{nameL10nKey};
        push(@{$plan->{warnings}},"$label $organisation->{id} is in site '$organisation->{department}->{nameL10nKey}'") if $label eq 'department';
    }

    # person: duplicates by name only (name variants, e.g. Rene/René), in any site; the date of birth does not count
    my @persons = grep { $_->{person}; }
        @{CTSMS::BulkProcessor::RestRequests::ctsms::staff::StaffService::Staff::get_person_duplicates($r->{first_name},$r->{last_name},undef)};
    if (scalar @persons > 1) {
        push(@$errors,"several persons like '$r->{first_name} $r->{last_name}': " . _candidates(\@persons));
    } elsif (scalar @persons == 1) {
        $plan->{person} = CTSMS::BulkProcessor::RestRequests::ctsms::staff::StaffService::Staff::get_item($persons[0]->{id});
        push(@{$plan->{warnings}},"person $plan->{person}->{id} is in site '$plan->{person}->{department}->{nameL10nKey}'")
            if $plan->{person}->{department}->{id} != $site_id;
        my $organisation = $plan->{department} // $plan->{institution};
        push(@{$plan->{warnings}},"person $plan->{person}->{id} is not in " . ($plan->{department} ? "department '$r->{department}'" : "institution '$r->{institution}'"))
            if ($organisation and not _is_below($context,$plan->{person},$organisation->{id})); # anywhere below, as the department
    }

}

# a re-run updates the existing records: the person (a filled column replaces the value, an empty one keeps it), the
# team member (role, flag columns) and the addresses (the row's address replaces the one of the address type)
sub _resolve_changes {

    my ($context,$plan,$mode) = @_;
    my $r = $plan->{record};

    if (my $person = $plan->{person}) {
        my $in = _staff_in($person);
        my @changes = ();
        my $change = sub {
            my ($label,$key,$old,$new,$old_text,$new_text) = @_;
            return if (($old // '') eq ($new // ''));
            $in->{$key} = $new;
            push(@changes,"$label " . _quote($old_text // $old) . ' -> ' . _quote($new_text // $new));
        };
        $change->('prefixed title','prefixedTitle1',$person->{prefixedTitle1},$r->{prefixed_title}) if length($r->{prefixed_title});
        $change->('postpositioned title','postpositionedTitle1',$person->{postpositionedTitle1},$r->{postpositioned_title}) if length($r->{postpositioned_title});
        $change->('sex','gender',$in->{gender},$r->{sex});
        $change->('category','categoryId',$in->{categoryId},$plan->{category}->{id},
            (ref $person->{category} ? $person->{category}->{nameL10nKey} : undef),$r->{category});
        if (length($plan->{date_of_birth}) and substr($person->{dateOfBirth} // '',0,10) ne $plan->{date_of_birth}) {
            $change->('date of birth','dateOfBirth',$person->{dateOfBirth},$plan->{date_of_birth} . ' 00:00:00',
                substr($person->{dateOfBirth} // '',0,10),$plan->{date_of_birth});
        }
        if (@changes) {
            $plan->{person_in} = $in;
            $plan->{person_changes} = \@changes;
        }

        # a person can be a team member of a trial several times with different roles: the membership with the row's role,
        # else the only one not taken by an earlier row of the file (a role change); all taken: a new membership (another role).
        # Roles as the earlier ok rows of the file left them (a check run does not write, see _commit_member).
        my @members = grep { $_->{trial}->{id} == $plan->{trial}->{id}; }
            @{_get_all(sub { return CTSMS::BulkProcessor::RestRequests::ctsms::staff::StaffService::Staff::get_trialmemberships($person->{id},shift); })};
        my $role_of = sub {
            my $m = shift;
            return $context->{member_roles}->{$m->{id}} if exists $context->{member_roles}->{$m->{id}};
            return (ref $m->{role} ? $m->{role}->{id} : undef);
        };
        my ($member) = grep { ($role_of->($_) // 0) == $plan->{role}->{id}; } @members;
        my $earlier_row;
        if (not $member and $earlier_row = $context->{planned_members}->{join(':',$person->{id},$plan->{trial}->{id},$plan->{role}->{id})}) {
            # check run: an earlier row adds this membership
            $plan->{member_planned} = 1;
        } elsif (not $member) {
            my @free = grep { not $context->{taken_members}->{$_->{id}}; } @members;
            if (scalar @free == 1) {
                $member = $free[0];
            } elsif (scalar @free > 1) {
                push(@{$plan->{errors}},"several team memberships in the trial (roles " . join(', ',map { ref $_->{role} ? $_->{role}->{nameL10nKey} : $_->{id}; } @free)
                    . "), none with role '$plan->{role}->{nameL10nKey}'");
            }
        }
        $earlier_row = $context->{taken_members}->{$member->{id}} if $member;
        if ($earlier_row) {
            # the same person, trial and role in two rows: refused, as core refuses a second team membership with the same
            # role (else the later row would overwrite the flags of the earlier one, which a check run can not show)
            push(@{$plan->{errors}},"same team member (role '$plan->{role}->{nameL10nKey}') as row $earlier_row, a person has one team membership per role");
            return;
        }
        if ($member) {
            $plan->{member} = $member;
            my $member_in = _team_member_in($member);
            $member_in->{roleId} = $role_of->($member) if exists $context->{member_roles}->{$member->{id}};
            my @member_changes = ();
            if ($member_in->{roleId} != $plan->{role}->{id}) {
                push(@member_changes,'role ' . _quote(ref $member->{role} ? $member->{role}->{nameL10nKey} : $member_in->{roleId}) . ' -> ' . _quote($plan->{role}->{nameL10nKey}));
                $member_in->{roleId} = $plan->{role}->{id};
            }
            foreach my $flag (sort keys %{$plan->{flags}}) {
                next if (_is_true($member_in->{$flag}) == $plan->{flags}->{$flag});
                $member_in->{$flag} = _json_bool($plan->{flags}->{$flag});
                push(@member_changes,"$flag " . ($plan->{flags}->{$flag} ? 'on' : 'off'));
            }
            if (@member_changes) {
                $plan->{member_in} = $member_in;
                $plan->{member_changes} = \@member_changes;
            }
        }
    }

    # addresses of existing records:
    $plan->{address_changes} = {};
    foreach my $target (@{$plan->{address_targets}}) {
        my $staff = $plan->{$target eq 'person' ? 'person' : ($target eq 'department' ? 'department' : 'institution')};
        next unless $staff;
        my $addresses = CTSMS::BulkProcessor::RestRequests::ctsms::staff::StaffService::Staff::get_addresses($staff->{id},{ page_size => $page_size, page_num => 1, total_count_expected => 0, });
        my ($address) = grep { $_->{type}->{id} == $context->{address_type}->{id}; } @{$addresses // []};
        next unless $address;
        my $in = _address_in($address);
        my %new = _address_values($r);
        my @changes = ();
        foreach my $key (sort keys %new) {
            next if (($in->{$key} // '') eq ($new{$key} // ''));
            push(@changes,"$key " . _quote($in->{$key}) . ' -> ' . _quote($new{$key}));
            $in->{$key} = $new{$key};
        }
        $plan->{address_changes}->{$target} = { address => $address, in => $in, changes => \@changes, };
    }

}

sub _quote {
    my ($value) = @_;
    return (length($value // '') ? "'$value'" : 'empty');
}

# the *InVOs of existing records (as the editors' copy*OutToIn):
sub _staff_in {
    my ($out) = @_;
    my %in = map { $_ => $out->{$_}; } qw(id version citizenship dateOfBirth firstName lastName organisationName cvOrganisationName
        postpositionedTitle1 postpositionedTitle2 postpositionedTitle3 prefixedTitle1 prefixedTitle2 prefixedTitle3 cvAcademicTitle maxOverlappingShifts);
    $in{$_} = _json_bool($out->{$_}) foreach qw(allocatable employee supervisor person);
    $in{categoryId} = (ref $out->{category} ? $out->{category}->{id} : undef);
    $in{departmentId} = (ref $out->{department} ? $out->{department}->{id} : undef);
    $in{parentId} = (ref $out->{parent} ? $out->{parent}->{id} : undef);
    $in{gender} = (ref $out->{gender} ? $out->{gender}->{sex} : $out->{gender});
    return \%in;
}

sub _team_member_in {
    my ($out) = @_;
    my %in = (id => $out->{id}, version => $out->{version}, roleId => $out->{role}->{id}, trialId => $out->{trial}->{id}, staffId => $out->{staff}->{id});
    $in{$_} = _json_bool($out->{$_}) foreach qw(access sign resolve verify unblind setup ecrfEntry ecrfDesign notifyTimelineEvent notifyEcrfValidatedStatus
        notifyEcrfReviewStatus notifyEcrfVerifiedStatus notifyEcrfFieldStatus notifyOther);
    return \%in;
}

sub _address_in {
    my ($out) = @_;
    my %in = map { $_ => $out->{$_}; } qw(id version careOf cityName countryName doorNumber entrance houseNumber streetName zipCode province);
    $in{$_} = _json_bool($out->{$_}) foreach qw(afnus cv deliver);
    $in{staffId} = $out->{staff}->{id};
    $in{typeId} = $out->{type}->{id};
    return \%in;
}

# the address fields of a row (empty columns are empty fields):
sub _address_values {
    my ($r) = @_;
    my %values = (
        streetName => $r->{street},
        houseNumber => $r->{house_number},
        entrance => $r->{entrance},
        doorNumber => $r->{door_number},
        zipCode => $r->{zip_code},
        cityName => $r->{city},
        province => $r->{province},
        countryName => (length($r->{country}) ? $r->{country} : $default_country),
    );
    $values{$_} = undef foreach grep { not length($values{$_} // ''); } keys %values;
    return %values;
}

# whether a staff record is below the staff record with the given id (its parent chain contains it)
sub _is_below {
    my ($context,$staff,$ancestor_id) = @_;
    my %visited = ();
    my $parent = $staff->{parent};
    while ($parent and not $visited{$parent->{id}}++) {
        return 1 if $parent->{id} == $ancestor_id;
        $parent = ($context->{staff_parents}->{$parent->{id}} //=
            [ CTSMS::BulkProcessor::RestRequests::ctsms::staff::StaffService::Staff::get_item($parent->{id})->{parent} ])->[0];
    }
    return 0;
}

# the normalized organisation name of the core (CommonUtil.normalizeName): no diacritics, case, hyphens, underscores and spaces
sub _organisation_key {
    my ($name) = @_;
    $name = Unicode::Normalize::NFKD($name // '');
    $name =~ s/\p{M}//g;
    $name = lc($name);
    $name =~ s/[_\-\s]+//g;
    return $name;
}

sub _candidates {
    my ($items) = @_;
    return join(', ',map { $_->{name} . ' (ID ' . $_->{id} . ', ' . $_->{department}->{nameL10nKey} . ')'; } @$items);
}

sub _resolve_user {

    my ($context,$plan,$mode) = @_;
    my $r = $plan->{record};
    my $errors = $plan->{errors};

    if ($plan->{person}) {
        my @users = @{_get_all(sub { return CTSMS::BulkProcessor::RestRequests::ctsms::user::UserService::User::get_list({ 'identity.id' => $plan->{person}->{id} },shift); })};
        # the user given by the username column, else the person's only user:
        my @named = (length($r->{username}) ? grep { $_->{name} eq $r->{username}; } @users : ());
        if (scalar @named) {
            $plan->{user} = $named[0];
        } elsif (scalar @users == 1) {
            $plan->{user} = $users[0];
            push(@{$plan->{warnings}},"the person's user is '$plan->{user}->{name}', not '$plan->{username}'") if length($r->{username});
        } elsif (scalar @users > 1) {
            if ($mode eq 'reset') {
                push(@$errors,'the person has several users, set the username column: ' . join(', ',map { $_->{name}; } @users));
            } else {
                $plan->{user} = $users[0];
                push(@{$plan->{warnings}},'the person has several users: ' . join(', ',map { $_->{name}; } @users));
            }
        }
    }
    if ($mode eq 'reset') {
        push(@$errors,'no user to reset the password of') unless ($plan->{user} or @$errors);
        return if @$errors;
    }
    if ($plan->{user}) {
        # an existing user keeps its authentication method; a user without a password (a run that stopped after
        # creating it) is completed:
        my $method = (ref $plan->{user}->{authMethod} ? $plan->{user}->{authMethod}->{method} : $plan->{user}->{authMethod});
        my $provider = $plan->{user}->{authProvider};
        push(@$errors,"the user '$plan->{user}->{name}' has the auth_method '$method', not '$r->{auth_method}'")
            if (length($r->{auth_method}) and $r->{auth_method} ne $method);
        push(@$errors,"the user '$plan->{user}->{name}' has the auth_provider '" . ($provider // '') . "', not '$r->{auth_provider}'")
            if (length($r->{auth_provider}) and length($plan->{auth_provider}) and $plan->{auth_provider} ne ($provider // ''));
        $plan->{auth_method} = $method;
        $plan->{auth_provider} = $provider;
        $plan->{ldap} = ($method eq 'LDAP');
        my $password = CTSMS::BulkProcessor::RestRequests::ctsms::user::UserService::User::get_password($plan->{user}->{id});
        $plan->{incomplete} = ((ref $password eq 'HASH' and keys %$password) ? 0 : 1);
        $plan->{parent} = $plan->{user}->{parent};
        # the codes of the current password go to the row's contacts as well (notify), without a new password:
        $plan->{otp_type} = (ref $password->{otpType} ? $password->{otpType}->{type} : $password->{otpType})
            if (not $plan->{incomplete} and _is_true($password->{enable2fa}));
    }
    $plan->{set_password} = ((not $plan->{user} or $mode eq 'reset' or $plan->{incomplete}) ? 1 : 0);

    unless ($plan->{user}) {
        my $taken = _find_user_by_name($plan->{username});
        push(@$errors,"username '$plan->{username}' is taken (user ID $taken->{id}), set the username column") if $taken;
        # parent user:
        if (length($r->{parent_user})) {
            $plan->{parent} = _find_user_by_name($r->{parent_user})
                or push(@$errors,"parent user '$r->{parent_user}' not found");
        } else {
            my $trial_name = $plan->{trial}->{name};
            my @parents = grep { index(lc($_->{name}),lc($trial_name)) >= 0 and $_->{department}->{id} == $plan->{user_site}->{id}; }
                @{_get_all(sub { return CTSMS::BulkProcessor::RestRequests::ctsms::user::UserService::User::get_list({ name => $trial_name },shift); })};
            if (scalar @parents > 1) {
                push(@$errors,"several users with '$trial_name' in their name, set the parent_user column: " . join(', ',map { $_->{name}; } @parents));
            } elsif (scalar @parents == 1) {
                $plan->{parent} = $parents[0];
            }
        }
    }
    return if @$errors;

    _resolve_password($context,$plan) if $plan->{set_password};

}

# the password settings: base (new password presets + settings), else the nearest ancestor user's password, then the row
sub _resolve_password {

    my ($context,$plan) = @_;
    my $r = $plan->{record};
    my $errors = $plan->{errors};

    my $new_password = CTSMS::BulkProcessor::RestRequests::ctsms::shared::ToolsService::Password::get_new_password();
    my $in = _vo_in($new_password);
    # a random one for each user, also for LDAP users: before their first logon it is all a REST API login needs
    $in->{password} = $new_password->{password};
    # an existing user (reset_password): its own current password first, as the password tab presets it
    my $ancestor = ($plan->{user} and not $plan->{incomplete}) ? $plan->{user} : $plan->{parent};
    my $ancestor_password = undef;
    my %visited = ();
    while ($ancestor and not $visited{$ancestor->{id}}++) {
        $ancestor_password = CTSMS::BulkProcessor::RestRequests::ctsms::user::UserService::User::get_password($ancestor->{id});
        last if (ref $ancestor_password eq 'HASH' and keys %$ancestor_password);
        $ancestor_password = undef;
        my $user = CTSMS::BulkProcessor::RestRequests::ctsms::user::UserService::User::get_item($ancestor->{id});
        $ancestor = $user->{parent};
    }
    # LDAP: validity and logon limits from the presets of the password tab (core checks no expiry or logon limits of an
    # LDAP user's local password), 2FA as for a local user (ancestor password, settings, row)
    my @ldap_settings = qw(enable2fa otpType);
    push(@{$plan->{warnings}},'password_validity ignored for an LDAP user (password presets)') if ($plan->{ldap} and length($r->{password_validity}));
    if ($ancestor_password) {
        foreach my $setting (@PASSWORD_SETTINGS) {
            next if ($plan->{ldap} and not grep { $_ eq $setting; } @ldap_settings);
            my $value = $ancestor_password->{$setting};
            $value = $value->{period} if ($setting eq 'validityPeriod' and ref $value);
            $value = $value->{type} if ($setting eq 'otpType' and ref $value);
            $value = _json_bool($value) if exists $PASSWORD_BOOLEAN_SETTINGS{$setting};
            $in->{$setting} = $value;
        }
        $plan->{password_from} = ($plan->{ldap} ? 'presets (LDAP), 2FA from the ' : '') . 'password of user ' . $ancestor->{name};
    } else {
        _set_validity($in,$password_validity) if (length($password_validity) and not $plan->{ldap});
        $in->{enable2fa} = ($enable_2fa ? \1 : \0);
        $in->{otpType} = $otp_type if length($otp_type);
        $plan->{password_from} = ($plan->{ldap} ? 'presets (LDAP), 2FA from the ' : '') . 'settings';
    }
    if (length($r->{password_validity}) and not $plan->{ldap}) {
        _set_validity($in,$r->{password_validity});
    }
    if (length($r->{otp_type})) {
        if ($r->{otp_type} eq $NO_OTP) {
            $in->{enable2fa} = \0;
        } else {
            $in->{enable2fa} = \1;
            $in->{otpType} = $r->{otp_type};
        }
    }
    # as the password tab before saving (PasswordBean.sanitizeInVals):
    $in->{prolongable} = \0 unless _is_true($in->{expires});
    $plan->{password_in} = $in;
    $plan->{otp_type} = (_is_true($in->{enable2fa}) ? (ref $in->{otpType} ? $in->{otpType}->{type} : $in->{otpType}) : undef);
    if (defined $plan->{otp_type}) {
        push(@$errors,"OTP type '$plan->{otp_type}' is not available (an SMS needs the SMS gateway)") unless exists $context->{otp_types}->{$plan->{otp_type}};
        push(@$errors,'OTP type SMS needs a mobile number') if ($plan->{otp_type} eq 'SMS' and not length($r->{mobile}));
    }

}

# the membership of a row for the later rows of the file: taken (no role change by a later row) with the row's role; a
# check run also remembers a planned new membership of an existing person. Both keep the row number (for the error of a later row with the same membership).
sub _commit_member {
    my ($context,$plan,$mode) = @_;
    return unless ($plan->{trial} and $plan->{role});
    if ($plan->{member}) {
        $context->{taken_members}->{$plan->{member}->{id}} //= $plan->{rownum};
        $context->{member_roles}->{$plan->{member}->{id}} = $plan->{role}->{id};
    } elsif ($mode eq 'check' and $plan->{person} and $plan->{person}->{id} and not $plan->{member_planned}) {
        $context->{planned_members}->{join(':',$plan->{person}->{id},$plan->{trial}->{id},$plan->{role}->{id})} //= $plan->{rownum};
    }
}

sub _set_validity {
    my ($in,$validity) = @_;
    if ($validity eq $NEVER_EXPIRES) {
        $in->{expires} = \0;
        $in->{validityPeriod} = undef;
        $in->{validityPeriodDays} = undef;
        return;
    }
    $in->{expires} = \1;
    if ($validity =~ /^\d+$/) {
        $in->{validityPeriod} = 'EXPLICIT';
        $in->{validityPeriodDays} = $validity + 0;
    } else {
        $in->{validityPeriod} = $validity;
        $in->{validityPeriodDays} = undef;
    }
}

sub _is_true {
    my ($value) = @_;
    return 0 unless defined $value;
    return ($$value ? 1 : 0) if 'SCALAR' eq ref $value;
    return ($value ? 1 : 0) unless ref $value;
    return ($value ? 1 : 0); # JSON::PP::Boolean
}

# what a row will do (dry run) or found (before the writes):
sub _describe_plan {
    my ($plan,$mode) = @_;
    return unless $mode eq 'check';
    my $r = $plan->{record};
    my $describe = sub {
        my ($label,$item,$name) = @_;
        return $item ? "$label $item->{id} reused" . (length($plan->{$label . '_site'}) ? " (site $plan->{$label . '_site'})" : '') : "$label '$name' new";
    };
    push(@{$plan->{actions}},
        (length($r->{institution}) ? $describe->('institution',$plan->{institution},$r->{institution}) : 'no institution'),
        (length($r->{department}) ? $describe->('department',$plan->{department},$r->{department}) : 'no department'),
        $describe->('person',$plan->{person},$r->{first_name} . ' ' . $r->{last_name}),
        ($plan->{person_changes} ? 'person update: ' . join(', ',@{$plan->{person_changes}}) : ()),
        ($plan->{member} ? 'team member ' . $plan->{member}->{id} . ($plan->{member_changes} ? ' update: ' . join(', ',@{$plan->{member_changes}}) : ' unchanged')
            : $plan->{member_planned} ? 'team member added by an earlier row'
            : 'team member new (' . $plan->{role}->{nameL10nKey} . join('',map { ", $_ " . ($plan->{flags}->{$_} ? 'on' : 'off'); } sort keys %{$plan->{flags}}) . ')'),
        (map { my $c = $plan->{address_changes}->{$_}; @{$c->{changes}} ? "$_ address update: " . join(', ',@{$c->{changes}}) : "$_ address unchanged"; }
            grep { exists $plan->{address_changes}->{$_}; } @{$plan->{address_targets}}),
        (map { "$_ address new"; } grep { not exists $plan->{address_changes}->{$_}; } @{$plan->{address_targets}}),
        ($plan->{user} ? "user '$plan->{user}->{name}' exists" . ($plan->{incomplete} ? ' without password (completed)' : '')
            : "user '$plan->{username}' new ($plan->{auth_method}" . (length($plan->{auth_provider}) ? " $plan->{auth_provider}" : '') . ($plan->{parent} ? ", below '$plan->{parent}->{name}'" : ', no parent') . ')'),
        ($plan->{set_password} ? 'password settings from the ' . $plan->{password_from} . ', 2FA: ' . ($plan->{otp_type} // 'off') : 'no new password'),
    );
}

# --- apply (writes) --------------------------------------------------------

sub _apply_row {

    my ($context,$plan,$mode) = @_;
    my $r = $plan->{record};
    my $actions = $plan->{actions};

    if ($mode eq 'create') {
        # institution, department, person:
        # (an organisation of another site is named in the real run as in the check run)
        push(@$actions,map { "$_ $plan->{$_}->{id} reused (site $plan->{$_ . '_site'})"; } grep { length($plan->{$_ . '_site'}); } qw(institution department));
        if (length($r->{institution}) and not $plan->{institution}) {
            $plan->{institution} = _add_staff($context,{
                person => \0,
                organisationName => $r->{institution},
                categoryId => $context->{organisation_categories}->{$institution_category}->{id},
                departmentId => $plan->{site}->{id},
            });
            push(@$actions,"institution $plan->{institution}->{id} created");
        }
        if (length($r->{department}) and not $plan->{department}) {
            $plan->{department} = _add_staff($context,{
                person => \0,
                organisationName => $r->{department},
                categoryId => $context->{organisation_categories}->{$department_category}->{id},
                departmentId => $plan->{site}->{id},
                parentId => ($plan->{institution} // {})->{id},
            });
            push(@$actions,"department $plan->{department}->{id} created");
        }
        unless ($plan->{person}) {
            $plan->{person} = _add_staff($context,{
                person => \1,
                prefixedTitle1 => $r->{prefixed_title},
                firstName => $r->{first_name},
                lastName => $r->{last_name},
                postpositionedTitle1 => $r->{postpositioned_title},
                dateOfBirth => (length($plan->{date_of_birth}) ? $plan->{date_of_birth} . ' 00:00:00' : undef),
                gender => $r->{sex},
                categoryId => $plan->{category}->{id},
                departmentId => $plan->{site}->{id},
                parentId => ($plan->{department} // $plan->{institution} // {})->{id},
            });
            push(@$actions,"person $plan->{person}->{id} created");
        } elsif ($plan->{person_in}) {
            $plan->{person} = CTSMS::BulkProcessor::RestRequests::ctsms::staff::StaffService::Staff::update_item(_nulls($plan->{person_in}));
            push(@$actions,"person $plan->{person}->{id} updated: " . join(', ',@{$plan->{person_changes}}));
        } else {
            push(@$actions,"person $plan->{person}->{id} reused");
        }

        # contact details (notify for the e-mail/SMS one-time codes, every e-mail address):
        my $contacts = CTSMS::BulkProcessor::RestRequests::ctsms::staff::StaffService::Staff::get_contactdetailvalues($plan->{person}->{id},{ page_size => $page_size, page_num => 1, total_count_expected => 0, });
        for (my $i = 0; $i < scalar @{$plan->{emails}}; $i++) {
            _set_contact($plan,$contacts,$context->{email_type},$plan->{emails}->[$i],(defined $plan->{otp_type} and $plan->{otp_type} eq 'EMAIL'),
                "e-mail $plan->{emails}->[$i]",$email_notify);
        }
        _set_contact($plan,$contacts,$context->{mobile_type},$r->{mobile},(defined $plan->{otp_type} and $plan->{otp_type} eq 'SMS'),'mobile') if length($r->{mobile});

        # addresses:
        foreach my $target (@{$plan->{address_targets}}) {
            if (my $change = $plan->{address_changes}->{$target}) {
                if (@{$change->{changes}}) {
                    CTSMS::BulkProcessor::RestRequests::ctsms::staff::StaffService::StaffAddress::update_item($change->{in});
                    push(@$actions,"$target address $change->{address}->{id} updated: " . join(', ',@{$change->{changes}}));
                } else {
                    push(@$actions,"$target address exists");
                }
            } else {
                _add_address($context,$plan,($target eq 'person' ? $plan->{person} : ($target eq 'department' ? $plan->{department} : $plan->{institution})),$target);
            }
        }

        # team member:
        if ($plan->{member_in}) {
            CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::TeamMember::update_item($plan->{member_in});
            $plan->{member_written} = 1;
            push(@$actions,"team member $plan->{member}->{id} updated: " . join(', ',@{$plan->{member_changes}}));
        } elsif ($plan->{member}) {
            push(@$actions,'already a team member');
        } else {
            my $defaults = ($context->{team_member_defaults}->{$plan->{trial}->{id}} //=
                CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::TeamMember::get_defaults($plan->{trial}->{id}));
            my $member = CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::TeamMember::add_item({
                %{_vo_in($defaults)},
                trialId => $plan->{trial}->{id},
                staffId => $plan->{person}->{id},
                roleId => $plan->{role}->{id},
                (map { $_ => _json_bool($plan->{flags}->{$_}); } keys %{$plan->{flags}}),
            });
            $plan->{member} = $member;
            $plan->{member_written} = 1;
            push(@$actions,"team member $member->{id} added");
        }

        # user:
        if ($plan->{user} and not $plan->{incomplete}) {
            push(@$actions,"user '$plan->{user}->{name}' exists, no new password");
            return;
        } elsif ($plan->{user}) {
            # created by a run that stopped before its password: the default profiles (again, they are only added) and the password
            push(@$actions,"user '$plan->{user}->{name}' exists without password, completed");
            _set_default_profiles($plan) unless $plan->{parent};
        } else {
            $plan->{user} = _add_user($context,$plan);
            push(@$actions,"user '$plan->{user}->{name}' ($plan->{user}->{id}) created" . ($plan->{parent} ? " below '$plan->{parent}->{name}'" : ''));
        }
    }

    # password: the mail text first, so a template problem stops the row before the password changes
    $plan->{password} = $plan->{password_in}->{password};
    my $mail = _build_mail($context,$plan);
    CTSMS::BulkProcessor::RestRequests::ctsms::user::UserService::User::set_password($plan->{user}->{id},$plan->{password_in},$plan->{department_password},0);
    push(@$actions,'password set (settings from the ' . $plan->{password_from} . ')');
    push(@mails,$mail);

}

sub _add_staff {
    my ($context,$in) = @_;
    my $staff = _nulls({ %{_vo_in($context->{staff_defaults})}, %$in, });
    # as the staff editor before saving (StaffBean.sanitizeInVals):
    if (_is_true($staff->{person})) {
        $staff->{$_} = undef foreach qw(organisationName cvOrganisationName);
    } else {
        $staff->{$_} = undef foreach qw(citizenship dateOfBirth firstName gender lastName postpositionedTitle1 postpositionedTitle2
            postpositionedTitle3 prefixedTitle1 prefixedTitle2 prefixedTitle3 cvAcademicTitle);
        $staff->{allocatable} = \0;
        $staff->{employee} = \0;
    }
    $staff->{allocatable} = \0 unless _is_true($staff->{employee});
    $staff->{maxOverlappingShifts} = 0 unless _is_true($staff->{allocatable});
    return CTSMS::BulkProcessor::RestRequests::ctsms::staff::StaffService::Staff::add_item($staff);
}

# an *InVO from a defaults response: drops ids/versions and the "set..." flags of the JSON. The REST client decodes JSON
# booleans to 0/1, which ctsms does not take for booleans: a primitive field (it has a "set..." flag) with 0/1 is a
# boolean again.
sub _vo_in {
    my ($vo) = @_;
    my %in = ();
    foreach my $key (keys %{$vo // {}}) {
        next if $key =~ /^set[A-Z]/;
        next if ($key eq 'id' or $key eq 'version');
        my $value = $vo->{$key};
        $value = _json_bool($value) if (exists $vo->{'set' . ucfirst($key)} and defined $value and not ref $value and $value =~ /^[01]$/);
        $in{$key} = $value;
    }
    return \%in;
}

# empty strings as null, as the editors send them (e.g. the person fields of an organisation must be null):
sub _nulls {
    my ($in) = @_;
    foreach my $key (keys %$in) {
        $in->{$key} = undef if (defined $in->{$key} and not ref $in->{$key} and $in->{$key} eq '');
    }
    return $in;
}

sub _json_bool {
    my ($value) = @_;
    return (_is_true($value) ? \1 : \0);
}

# $notify: required (one-time codes): an existing contact is set to notify too; $notify_new: a new contact notifies
sub _set_contact {
    my ($plan,$contacts,$type,$value,$notify,$label,$notify_new) = @_;
    my $normalized = _normalize_contact($type,$value);
    # an existing e-mail address/phone number counts whatever its contact detail type (e.g. a business phone number for the mobile column)
    foreach my $contact (@{$contacts // []}) {
        next unless ($contact->{type}->{id} == $type->{id}
            or (_is_true($type->{email}) and _is_true($contact->{type}->{email}))
            or (_is_true($type->{phone}) and _is_true($contact->{type}->{phone})));
        next unless _normalize_contact($type,$contact->{value}) eq $normalized;
        $label .= " ($contact->{type}->{nameL10nKey})" if $contact->{type}->{id} != $type->{id};
        if ($notify and not _is_true($contact->{notify})) {
            CTSMS::BulkProcessor::RestRequests::ctsms::staff::StaffService::StaffContactDetailValue::update_item({
                id => $contact->{id},
                version => $contact->{version},
                staffId => $plan->{person}->{id},
                typeId => $contact->{type}->{id},
                value => $contact->{value},
                comment => $contact->{comment},
                na => _json_bool($contact->{na}),
                notify => \1,
            });
            push(@{$plan->{actions}},"$label set to notify");
        } else {
            push(@{$plan->{actions}},"$label exists");
        }
        return;
    }
    my $contact = CTSMS::BulkProcessor::RestRequests::ctsms::staff::StaffService::StaffContactDetailValue::add_item({
        staffId => $plan->{person}->{id},
        typeId => $type->{id},
        value => $value,
        na => \0,
        notify => (($notify or $notify_new or _is_true($type->{notifyPreset})) ? \1 : \0),
    });
    push(@{$plan->{actions}},"$label $contact->{id} added");
}

# compare e-mail addresses case-insensitive without blanks, phone numbers also without separators (as core's SMS recipients)
sub _normalize_contact {
    my ($type,$value) = @_;
    my $normalized = lc($value // '');
    $normalized =~ s/\s+//g;
    $normalized =~ s/[\-\/().]//g if _is_true($type->{phone});
    return $normalized;
}

sub _add_address {
    my ($context,$plan,$staff,$target) = @_;
    my $r = $plan->{record};
    my $addresses = CTSMS::BulkProcessor::RestRequests::ctsms::staff::StaffService::Staff::get_addresses($staff->{id},{ page_size => $page_size, page_num => 1, total_count_expected => 0, });
    # never a second address: a record with an address of the address type keeps it (a different one in the row is a warning)
    foreach my $address (@{$addresses // []}) {
        next unless $address->{type}->{id} == $context->{address_type}->{id};
        push(@{$plan->{actions}},"$target address exists");
        push(@{$plan->{warnings}},"the $target has the address '" . join(' ',grep { length($_); } map { $address->{$_} // ''; } qw(streetName houseNumber zipCode cityName))
            . "', the row's address is not added")
            unless (lc($address->{streetName} // '') eq lc($r->{street}) and lc($address->{houseNumber} // '') eq lc($r->{house_number})
                and ($address->{zipCode} // '') eq $r->{zip_code});
        return;
    }
    my $address = CTSMS::BulkProcessor::RestRequests::ctsms::staff::StaffService::StaffAddress::add_item(_nulls({
        %{_vo_in($context->{address_defaults})},
        staffId => $staff->{id},
        typeId => $context->{address_type}->{id},
        streetName => $r->{street},
        houseNumber => $r->{house_number},
        entrance => $r->{entrance},
        doorNumber => $r->{door_number},
        zipCode => $r->{zip_code},
        cityName => $r->{city},
        province => $r->{province},
        countryName => (length($r->{country}) ? $r->{country} : $default_country),
    }));
    push(@{$plan->{actions}},"$target address $address->{id} added");
}

sub _add_user {

    my ($context,$plan) = @_;
    my $r = $plan->{record};
    my $in = _vo_in($context->{user_defaults});
    $in->{name} = $plan->{username};
    $in->{authMethod} = $plan->{auth_method};
    $in->{authProvider} = $plan->{auth_provider};
    $in->{departmentId} = $plan->{user_site}->{id};
    $in->{identityId} = $plan->{person}->{id};
    $in->{locale} = $r->{language} if length($r->{language});
    if ($plan->{parent}) {
        $in->{parentId} = $plan->{parent}->{id};
        $in->{inheritedProperties} = [ grep { not (length($r->{language}) and $_ eq 'locale'); } @{$context->{inheritable_properties}} ];
        $in->{inheritedPermissionProfileGroups} = [ sort keys %{$context->{profile_groups}} ];
    } else {
        $in->{parentId} = undef;
        $in->{inheritedProperties} = [];
        $in->{inheritedPermissionProfileGroups} = [];
    }
    my $user = CTSMS::BulkProcessor::RestRequests::ctsms::user::UserService::User::add_item(_nulls($in),$plan->{department_password});
    _set_default_profiles($plan,$user) unless $plan->{parent};
    return $user;
}

# the permission profiles of a user without a parent user:
sub _set_default_profiles {
    my ($plan,$user) = @_;
    $user //= $plan->{user};
    return unless @default_permission_profiles;
    CTSMS::BulkProcessor::RestRequests::ctsms::user::UserService::User::set_permission_profiles($user->{id},
        [ map { { profile => $_, active => \1, }; } @default_permission_profiles ],[]);
    push(@{$plan->{actions}},'default permission profiles set');

}

# --- mail text ---------------------------------------------------------------

# a label for all providers, or one per provider ({ <provider> => <label>, ... })
sub _provider_label {

    my ($label,$plan) = @_;
    return $label unless ref $label eq 'HASH';
    my $provider = $plan->{auth_provider} // '';
    return $label->{$provider} // $provider;

}

sub _build_mail {

    my ($context,$plan) = @_;
    my $r = $plan->{record};
    my $locale = (length($r->{language}) ? $r->{language} : undef);
    $locale //= $plan->{user}->{locale} if $plan->{user};
    $locale = $default_language unless length($locale);
    my $two_factor_hint = '';
    if (defined $plan->{otp_type}) {
        $two_factor_hint = _template($plan,$locale,'2fa_' . lc($plan->{otp_type}));
        $two_factor_hint =~ s/\{trusted_hosts_hint\}/($trusted_host_2fa_required ? '' : _template($plan,$locale,'2fa_trusted_hosts'))/ge;
    }
    # a user of an OpenID provider has a local password as a local user, typed at the first logon:
    my $text = _template($plan,$locale,($plan->{ldap} ? 'ldap' : ($plan->{auth_method} eq 'OIDC' ? 'oidc' : 'local')));
    # the hint is a paragraph of its own; without 2FA, its line goes away:
    if (length($two_factor_hint)) {
        $two_factor_hint .= "\n";
    } else {
        $text =~ s/^[ \t]*\{two_factor_hint\}[ \t]*\n//m;
    }
    # the same for the user handbook of the trial, if the mail text has a place for it:
    my ($handbook_link,$handbook_hint) = (undef,'');
    $handbook_link = _handbook_link($context,$plan) if $text =~ /\{handbook_hint\}/;
    if (defined $handbook_link) {
        $handbook_hint = _template($plan,$locale,'handbook') . "\n";
    } else {
        $text =~ s/^[ \t]*\{handbook_hint\}[ \t]*\n//m;
    }
    my %values = (
        username => $plan->{user}->{name},
        password => $plan->{password},
        trial => $plan->{trial}->{name},
        trial_link => $ctsms_base_url . 'trial/trial.jsf?trialid=' . $plan->{trial}->{id},
        ldap_account_label => _provider_label($ldap_account_label,$plan),
        oidc_account_label => _provider_label($oidc_account_label,$plan),
        sender_first_name => $context->{sender_first_name},
        signature_email => $signature_email,
        email => join(', ',@{$plan->{emails}}),
        mobile => $r->{mobile},
        two_factor_hint => $two_factor_hint,
        handbook_hint => $handbook_hint,
        handbook_link => $handbook_link,
    );
    foreach my $pass (1,2) { # the hints hold placeholders too
        $text =~ s{\{(\w+)\}}{exists $values{$1} ? ($values{$1} // '') : '{' . $1 . '}'}ge;
    }
    my $subject = '';
    if ($text =~ s/^Subject:[ \t]*([^\r\n]*)\r?\n//) {
        $subject = $1;
    }
    # an address gets the mail once: To before CC before BCC
    my %seen = map { lc($_) => 1; } @{$plan->{emails}};
    my @cc = grep { my $cc = lc($_); not $seen{$cc}++; } @{$context->{cc}};
    return {
        rownum => $plan->{rownum},
        to => join(', ',@{$plan->{emails}}),
        cc => join(', ',@cc),
        bcc => join(', ',grep { my $bcc = lc($_); not $seen{$bcc}++; } @bcc),
        subject => $subject,
        text => $text,
    };

}

# the address of the trial's user handbook: a trial hyperlink as the user will see it in the trial (active, for the site
# of the user), with an address of the handbook pattern
sub _handbook_link {

    my ($context,$plan) = @_;
    return undef unless length($handbook_link_pattern);
    my $trial_id = $plan->{trial}->{id};
    unless (exists $context->{trial_links}->{$trial_id}) {
        $context->{trial_links}->{$trial_id} = eval {
            [ sort { $a->{id} <=> $b->{id}; } grep { _is_true($_->{active}) and ($_->{url} // '') =~ /$handbook_link_pattern/; }
                @{_get_all(sub { return CTSMS::BulkProcessor::RestRequests::ctsms::shared::HyperlinkService::Hyperlink::get_trial_list($trial_id,shift); })} ];
        };
        if (my $err = $@) {
            chomp($err);
            scriptwarn("hyperlinks of trial '$plan->{trial}->{name}' not available, no handbook link in the mails: $err",getlogger(__PACKAGE__));
        }
    }
    # the site of the user itself (an existing user can be in another site than the row says):
    my $site_id = ((ref $plan->{user} and ref $plan->{user}->{department}) ? $plan->{user}->{department} : $plan->{user_site})->{id};
    # a link released for the user's site, else one released for all sites ("allDepartments", also sites created
    # later; its site list is then ignored):
    my @trial_links = @{$context->{trial_links}->{$trial_id} // []};
    my @links = grep { my $link = $_; not _is_true($link->{allDepartments}) and grep { $_->{id} == $site_id; } @{$link->{departments} // []}; } @trial_links;
    @links = grep { _is_true($_->{allDepartments}); } @trial_links unless @links;
    return undef unless @links;
    push(@{$plan->{warnings}},'several handbook links of the trial: ' . join(', ',map { $_->{url}; } @links) . ', the first is used') if scalar @links > 1;
    return trim($links[0]->{url});

}

sub _template {
    my ($plan,$locale,$name) = @_;
    foreach my $l ($locale,$default_language,'en') {
        my $file = $mail_templates_path . $l . '/' . $name . '.txt';
        next unless -f $file;
        local *T;
        open(T,'<:encoding(UTF-8)',$file) or die("cannot read mail template $file: $!\n");
        local $/ = undef;
        my $text = <T>;
        close(T);
        push(@{$plan->{warnings}},"no '$name' mail template for '$locale', '$l' used") if $l ne $locale;
        $text =~ s/\r\n/\n/g;
        $text =~ s/\s+\z// if $name =~ /^(2fa|handbook$)/;
        return $text;
    }
    die("mail template '$name' not found in $mail_templates_path\n");
}

# --- output ----------------------------------------------------------------

sub _report_row {
    my ($plan,$mode) = @_;
    my $r = $plan->{record};
    return {
        row => $plan->{rownum},
        name => trim(join(' ',$r->{first_name} // '',$r->{last_name} // '')),
        result => (@{$plan->{errors}} ? 'refused' : ($mode eq 'check' ? 'ok' : 'done')),
        errors => join("\n",@{$plan->{errors}}),
        warnings => join("\n",@{$plan->{warnings}}),
        actions => join("\n",@{$plan->{actions}}),
        institution_id => ($plan->{institution} ? $plan->{institution}->{id} : ''),
        department_id => ($plan->{department} ? $plan->{department}->{id} : ''),
        staff_id => ($plan->{person} ? $plan->{person}->{id} : ''),
        user => ($plan->{user} ? $plan->{user}->{name} : $plan->{username}),
        parent_user => ($plan->{parent} ? $plan->{parent}->{name} : ''),
        trial => ($plan->{trial} ? $plan->{trial}->{name} : ''),
    };
}

# the report and the mail texts (with the passwords) as .xlsx; in a job, it becomes the job file (encrypted by ctsms)
sub write_output_file {

    my ($attach_to_job) = @_;
    my $filename = 'accounts_' . timestampdigits() . '.xlsx';
    my $file = $output_path . $filename;
    my $workbook = Excel::Writer::XLSX->new($file) or die("cannot create $file: $!\n");
    my $bold = $workbook->add_format(bold => 1);
    my $wrap = $workbook->add_format(text_wrap => 1, valign => 'top');
    my @report_columns = qw(row name result errors warnings actions trial institution_id department_id staff_id user parent_user);
    _write_sheet($workbook->add_worksheet('report'),\@report_columns,\@report,$bold,$wrap);
    _write_sheet($workbook->add_worksheet('mails'),[qw(rownum to cc bcc subject text sent)],\@mails,$bold,$wrap);
    $workbook->close();
    @job_file = ($file,$filename,'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet') if $attach_to_job;
    return ($file,scalar @report,scalar @mails);

}

sub _write_sheet {
    my ($sheet,$columns,$rows,$bold,$wrap) = @_;
    for (my $c = 0; $c < scalar @$columns; $c++) {
        $sheet->write_string(0,$c,$columns->[$c],$bold);
    }
    my $r = 1;
    foreach my $row (@$rows) {
        for (my $c = 0; $c < scalar @$columns; $c++) {
            $sheet->write_string($r,$c,$row->{$columns->[$c]} // '',$wrap);
        }
        $r++;
    }
}

sub send_mails {

    # mails sent by an earlier send_mail task of this run are not sent again (they stay in the output file)
    my ($sent,$total) = (0,0);
    foreach my $mail (grep { not $_->{sent}; } @mails) {
        $total++;
        my $result = send_email({
            to => $mail->{to},
            (length($mail->{cc}) ? (cc => $mail->{cc}) : ()),
            (length($mail->{bcc}) ? (bcc => $mail->{bcc}) : ()),
            subject => Encode::encode('MIME-Header',$mail->{subject}),
            body => Encode::encode('UTF-8',$mail->{text}),
        },undef,undef,sub { scriptwarn(join(' ',grep { defined $_; } @_[0..1]),getlogger(__PACKAGE__)); });
        if ($result == 1) {
            $sent++;
            $mail->{sent} = 'yes';
        } else {
            scriptwarn("row $mail->{rownum}: mail to $mail->{to} not sent",getlogger(__PACKAGE__));
        }
    }
    return ($sent,$total);

}

1;
