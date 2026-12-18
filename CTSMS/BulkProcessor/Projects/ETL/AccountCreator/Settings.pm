package CTSMS::BulkProcessor::Projects::ETL::AccountCreator::Settings;
use strict;

## no critic

use utf8;

use File::Basename qw();
use Cwd qw();

use CTSMS::BulkProcessor::Globals qw(
    $working_path
    create_path
    $ctsmsrestapi_path
);

use CTSMS::BulkProcessor::Logging qw(
    getlogger
    scriptinfo
    configurationinfo
);

use CTSMS::BulkProcessor::LogError qw(
    fileerror
    configurationwarn
    configurationerror
);

use CTSMS::BulkProcessor::ConnectorPool qw(
    get_ctsms_restapi
);

require Exporter;
our @ISA = qw(Exporter);
our @EXPORT_OK = qw(
    update_settings

    $defaultsettings
    $defaultconfig

    $force
    $upload
    $timezone
    $account_trial_id
    $input_path
    $output_path
    $lockfile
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

our $defaultconfig = 'config.cfg';
our $defaultsettings = 'settings.yml';

our $force = 0;
our $upload = 0;
our $timezone = undef;
our $account_trial_id = undef;

our $input_path = $working_path . 'input/';
our $output_path = $working_path . 'output/';
our $lockfile = undef;
our $ctsms_base_url = undef;

# the input file of a CLI run, if not given by --file:
our $account_import_filename = undef;
# mail_templates/<locale>/{local,ldap,oidc,2fa_totp,2fa_email,2fa_sms,2fa_trusted_hosts,handbook}.txt, default: next to process.pl:
our $mail_templates_path = undef;
our $default_language = 'en';

# the users' authentication method if the auth_method column is empty (LOCAL, LDAP, OIDC), and its provider:
our $auth_method = 'LOCAL';
our $auth_provider = undef;
# the name of the LDAP credentials in the mail text (e.g. "MedUni"), or one per provider, e.g. { 1: MedUni, 2: Students }:
our $ldap_account_label = 'LDAP';
# the name of the OpenID provider in the mail text, as the ctsms setting oidc_<provider>_name, or one per provider:
our $oidc_account_label = 'OpenID Connect';
our $signature_email = '';
# default: the first name of the running user's person:
our $sender_first_name = undef;
# the user handbook of the trial in the mail text: the active trial hyperlink of the user's site with an address of this
# pattern (the first one), empty: none
our $handbook_link_pattern = '^https://www\.phoenixctms\.org/handbooks/';

# team member role (name l10n key) if the role column is empty:
our $default_role = undef;
# staff categories (name l10n keys) of created institution and department records:
our $institution_category = undef;
our $department_category = undef;
# staff contact detail types and address type (name l10n keys) of the e-mail, mobile phone and address columns:
our $email_contact_detail_type = 'business_email_address';
our $mobile_contact_detail_type = 'mobile_phone_number';
our $address_type = 'business';
# a new e-mail contact detail is marked for notification (always with the one-time codes by e-mail):
our $email_notify = 1;
# the account mails go to the e-mail addresses of the running user (the job's user) as CC, passwords included:
our $cc_job_user = 1;
# the account mails also go to these e-mail addresses as BCC, passwords included (not visible to the other recipients):
our @bcc = ();
our $default_country = 'AUSTRIA';
# permission profiles of a user without a parent user:
our @default_permission_profiles = ();

# the secret holding the department password of a site, by the site's name l10n key:
our $department_password_secret = 'departments/%s';

# password settings without a parent (or ancestor) user's password; the otp_type/password_validity columns override:
our $password_validity = 'YEAR';
our $enable_2fa = 1;
# empty: the installation's default OTP type (logon_otp_authenticator):
our $otp_type = '';
# as the ctsms web setting trusted_host_2fa_required: 0 = no code asked from trusted hosts (hint in the mail):
our $trusted_host_2fa_required = 0;

sub update_settings {

    my ($data,$configfile) = @_;

    if (defined $data) {

        my $result = 1;

        $result &= _prepare_working_paths(1);

        $force = $data->{force} if exists $data->{force};
        $timezone = $data->{timezone} if exists $data->{timezone};
        $account_trial_id = $data->{account_trial_id} if exists $data->{account_trial_id};
        $lockfile = $data->{lockfile} if exists $data->{lockfile};
        $ctsms_base_url = $data->{ctsms_base_uri} if exists $data->{ctsms_base_uri};
        $ctsms_base_url = _get_ctsms_baseuri() unless $ctsms_base_url;
        $ctsms_base_url .= '/' if $ctsms_base_url !~ m!/$!;

        $account_import_filename = $data->{account_import_filename} if exists $data->{account_import_filename};
        $mail_templates_path = $data->{mail_templates_path} if exists $data->{mail_templates_path};
        $mail_templates_path = File::Basename::dirname(Cwd::abs_path($0)) . '/mail_templates/' unless length($mail_templates_path);
        $mail_templates_path .= '/' if $mail_templates_path !~ m![/\\]$!;
        $default_language = $data->{default_language} if exists $data->{default_language};

        $auth_method = $data->{auth_method} if exists $data->{auth_method};
        $auth_provider = $data->{auth_provider} if exists $data->{auth_provider};
        $ldap_account_label = $data->{ldap_account_label} if exists $data->{ldap_account_label};
        $oidc_account_label = $data->{oidc_account_label} if exists $data->{oidc_account_label};
        $signature_email = $data->{signature_email} if exists $data->{signature_email};
        $sender_first_name = $data->{sender_first_name} if exists $data->{sender_first_name};
        $handbook_link_pattern = $data->{handbook_link_pattern} if exists $data->{handbook_link_pattern};
        if (length($handbook_link_pattern) and not eval { qr/$handbook_link_pattern/; }) {
            configurationerror($configfile,"handbook_link_pattern '$handbook_link_pattern' is no regular expression",getlogger(__PACKAGE__));
            $result = 0;
        }

        $default_role = $data->{default_role} if exists $data->{default_role};
        $institution_category = $data->{institution_category} if exists $data->{institution_category};
        $department_category = $data->{department_category} if exists $data->{department_category};
        $email_contact_detail_type = $data->{email_contact_detail_type} if exists $data->{email_contact_detail_type};
        $mobile_contact_detail_type = $data->{mobile_contact_detail_type} if exists $data->{mobile_contact_detail_type};
        $address_type = $data->{address_type} if exists $data->{address_type};
        $email_notify = $data->{email_notify} if exists $data->{email_notify};
        $cc_job_user = $data->{cc_job_user} if exists $data->{cc_job_user};
        if (exists $data->{bcc}) {
            if ('ARRAY' eq ref $data->{bcc}) {
                @bcc = grep { length($_); } @{$data->{bcc}};
            } elsif (not ref $data->{bcc}) {
                @bcc = grep { length($_); } split(/[\s,;]+/,$data->{bcc} // '');
            } else {
                configurationerror($configfile,'bcc must be a list or an e-mail address',getlogger(__PACKAGE__));
                $result = 0;
            }
        }
        $default_country = $data->{default_country} if exists $data->{default_country};
        if (exists $data->{default_permission_profiles}) {
            if ('ARRAY' eq ref $data->{default_permission_profiles}) {
                @default_permission_profiles = @{$data->{default_permission_profiles}};
            } else {
                configurationerror($configfile,'default_permission_profiles must be a list',getlogger(__PACKAGE__));
                $result = 0;
            }
        }

        $department_password_secret = $data->{department_password_secret} if exists $data->{department_password_secret};

        $password_validity = $data->{password_validity} if exists $data->{password_validity};
        $enable_2fa = $data->{enable_2fa} if exists $data->{enable_2fa};
        $otp_type = $data->{otp_type} if exists $data->{otp_type};
        $trusted_host_2fa_required = $data->{trusted_host_2fa_required} if exists $data->{trusted_host_2fa_required};

        return $result;

    }
    return 0;

}

sub _prepare_working_paths {

    my ($create) = @_;
    my $result = 1;
    my $path_result;

    ($path_result,$input_path) = create_path($working_path . 'input',$input_path,$create,\&fileerror,getlogger(__PACKAGE__));
    $result &= $path_result;
    ($path_result,$output_path) = create_path($working_path . 'output',$output_path,$create,\&fileerror,getlogger(__PACKAGE__));
    $result &= $path_result;

    return $result;

}

sub _get_ctsms_baseuri {
    my $api = get_ctsms_restapi();
    my $path = $api->path // '';
    $path =~ s!/*$ctsmsrestapi_path/*$!!;
    $path .= '/' if $path !~ m!/$!;
    my $uri = $api->baseuri;
    $uri->path_query($path);
    return $uri->as_string();
}

1;
