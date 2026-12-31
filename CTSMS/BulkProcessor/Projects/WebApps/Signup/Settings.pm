package CTSMS::BulkProcessor::Projects::WebApps::Signup::Settings;
use strict;

## no critic


use Storable qw(dclone);
use Digest::MD5 qw(md5_hex);

use CTSMS::BulkProcessor::Globals qw(
    $working_path
    $ctsmsrestapi_username
    $enablemultithreading
    $cpucount
    $local_fqdn
    create_path
    parse_credentials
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

use CTSMS::BulkProcessor::LoadConfig qw(
    split_tuple
    parse_yaml_text
    parse_regexp
    get_secret
);

use CTSMS::BulkProcessor::ConnectorPool qw(
    get_ctsms_restapi
);

use CTSMS::BulkProcessor::Utils qw(format_number prompt get_year_month stringtobool utf8_encoded);
use CTSMS::BulkProcessor::RestRequests::ctsms::shared::SelectionSetService::Department qw();
use CTSMS::BulkProcessor::RestRequests::ctsms::shared::SelectionSetService::ProbandCategory qw();
use CTSMS::BulkProcessor::RestRequests::ctsms::shared::SelectionSetService::ContactDetailType qw();
use CTSMS::BulkProcessor::RestRequests::ctsms::shared::SelectionSetService::AddressType qw();
use CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::Trial qw();
use CTSMS::BulkProcessor::RestRequests::ctsms::massmail::MassMailService::MassMail qw();
use CTSMS::BulkProcessor::RestRequests::ctsms::shared::ToolsService::SignupSettings qw();

require Exporter;
our @ISA = qw(Exporter);
our @EXPORT_OK = qw(
    update_settings
    refresh_ctsms_settings
    get_ctsms_site_lang_restapi
    get_ctsms_site_lang
    get_ctsms_site_langs

    $defaultsettings
    $defaultconfig

    $dancer_sessions_path
    $dancer_environment
    $default_language_code
    $dancer_maketext_options
    $system_timezone
    $convert_timezone
    $default_timezone
    $default_date_format
    $default_decimal_separator
    $address_show_province
    $address_show_country
    $address_country
    $address_province

    $ctsms_sites
    $default_site
    $decimal_point

    $proband_create_interval_limit
    $phone_number_prefix_preset
    $email_notify_preset
    $phone_notify_preset
    $proband_agreed_preset
    $language_menu

    $google_maps_api_url
    $enable_geolocation_services
    $force_default_geolocation

    $ctsms_base_uri

    $google_site_verification
    $favicon
    $content_security_policy

    $rest_api_jwt_reissue_on_ajax
    $input_field_integer_text

    $file_uploads_path
    $input_field_file_size_limit
);

our $defaultconfig = 'config.cfg';
our $defaultsettings = 'settings.yml';

our $dancer_sessions_path = $working_path . 'sessions/';
our $file_uploads_path = $working_path . 'uploads/';
our $dancer_environment = 'development';
our $default_language_code = 'en';
our $dancer_maketext_options = { Style => 'gettext' };
our $system_timezone = 'UTC';
our $default_timezone = $system_timezone;
our $convert_timezone = 0; # 1 for clientside user timezone conversion
our $default_date_format = 'yyyy-MM-dd';
our $default_decimal_separator = '.'; # expected by the user
our $address_show_province = 1;
our $address_show_country = 1;
our $address_country;
our $address_province;

our $ctsms_sites = {};
our $default_site = undef;

our $decimal_point = '.'; # expected by the rest-api

our $proband_create_interval_limit = 300; #less than session timeout
our $phone_number_prefix_preset = '+43';
our $email_notify_preset = 1;
our $phone_notify_preset = 1;
our $proband_agreed_preset = 0;
our $language_menu = 0;

our $google_maps_api_url = 'https://www.google.at/maps/api/js?sensor=false';
our $enable_geolocation_services = 0;
our $force_default_geolocation = 1;

our $ctsms_base_uri = undef;

our $google_site_verification = undef;
our $favicon = undef;

# Sources added to the directives of the content security policy of the pages (see Utils::_get_content_security_policy),
# e.g. for a script of another host loaded by the views of the configuration:
# content_security_policy:
#   script-src: 'https://stats.example.org'
#   connect-src: [ 'https://stats.example.org' ]
# Views with inline scripts or inline event handlers need script-src: "'unsafe-inline'".
our $content_security_policy = undef;

# When set, every Dancer JSON AJAX response re-issues RestApi JWT (tools/login).
# FieldCalculation handleInit (inquiry load_all_js_values) and full page render always re-issue regardless.
# Default off: AJAX renew only if it could expire before the session, or was refused (get_rest_api_jwt).
our $rest_api_jwt_reissue_on_ajax = 0;

# When true, INTEGER inquiry fields use a text box (like FLOAT/decimal) instead of puispinner.
# Set input_field_integer_text: false in settings.yml to restore the spinner.
our $input_field_integer_text = 1;

# Max. size (bytes) of a FILE inquiry upload, checked before it is kept for saving. The limit is the ctsms
# input_field_file_value_size_limit (tools/inputfieldvaluefileuploadsizelimit), this setting can only lower it,
# e.g. to stay below the mod_fcgid FcgidMaxRequestLen. It is also the limit while ctsms cannot be asked.
# Default: undef, no lower limit here.
our $input_field_file_size_limit = undef;

# The settings of this signup instance saved in ctsms (site module, signup settings tab) are sites, by their key in
# ctsms_sites (without ctsms_sites), laid over the sites of this settings.yml: a key of a site replaces that key of the
# same site of the file (a site not in the file is taken as it is), e.g. only the default flags of two sites. The other
# settings (addresses, time zone, presets, ctsms_settings_refresh_secs) come from this file only. The signup instance
# is named by signup_instance_name (settings.yml; empty: no settings are fetched). The settings are fetched (with the
# REST API user of config.cfg, or the default site of this file, see _get_settings_restapi) when the app starts, then
# every ctsms_settings_refresh_secs seconds (settings.yml; 0: not fetched), and applied when their version changed.
our $signup_instance_name = undef;
our $ctsms_settings_refresh_secs = 300;

# the settings applied by _update_settings: each application starts from their defaults (so a setting removed from
# the saved ctsms settings goes back to the file's value or the default), and a failed one goes back to the settings
# in use without asking ctsms again
my @setting_refs = (
    \$dancer_environment,
    \$proband_create_interval_limit,
    \$phone_number_prefix_preset,
    \$email_notify_preset,
    \$phone_notify_preset,
    \$proband_agreed_preset,
    \$default_language_code,
    \$system_timezone,
    \$default_timezone,
    \$default_date_format,
    \$default_decimal_separator,
    \$address_show_province,
    \$address_show_country,
    \$address_country,
    \$address_province,
    \$language_menu,
    \$ctsms_base_uri,
    \$google_site_verification,
    \$favicon,
    \$content_security_policy,
    \$rest_api_jwt_reissue_on_ajax,
    \$input_field_integer_text,
    \$input_field_file_size_limit,
    \$ctsms_settings_refresh_secs,
    \$ctsms_sites,
    \$default_site,
);

sub _get_settings_state {
    return [ map { my $value = $$_; ref $value ? dclone($value) : $value; } @setting_refs ];
}

sub _set_settings_state {
    my ($state) = @_;
    for (my $i = 0; $i < scalar @setting_refs; $i++) {
        my $value = $state->[$i];
        ${$setting_refs[$i]} = (ref $value ? dclone($value) : $value);
    }
}

my $settings_defaults = _get_settings_state();
# the language of the fetch login when settings.yml has none (not changed by the saved ctsms settings)
my $default_language_code_default = $default_language_code;
my $file_settings = undef; # the settings.yml data, unchanged
my $file_settings_source = undef;
my $ctsms_settings = undef; # the data of the saved signup settings
my $ctsms_settings_revision = ''; # the portal and version fetched last, see _get_settings_revision
my $ctsms_settings_checked = undef;
my $ctsms_settings_failure = undef; # the portal, version and message of the last failed application, logged once
my $ctsms_settings_report_failure = undef; # why the last report could not be sent, logged once
my $ctsms_settings_pending_report = undef; # source, settings and message of that report, sent again at the next refresh

# identifies fetched settings: the id of the portal and the version, as a portal deleted and created again starts at the
# same version; '' if there are none
sub _get_settings_revision {
    my ($settings) = @_;
    return defined $settings ? $settings->{id} . ':' . $settings->{version} : '';
}

# the site keys of settings.yml (the saved settings lay their sites over them by these keys)
sub _get_file_site_names {
    my $sites = ('HASH' eq ref $file_settings ? $file_settings->{ctsms_sites} : undef);
    return ('HASH' eq ref $sites ? [ sort keys %$sites ] : []);
}

# a site of the saved settings whose key matches no site of settings.yml is a new site (with credentials of its own):
# the keys of the file, e.g. for a key without the order prefix of the file's keys
sub _get_site_hint {
    my ($site_name) = @_;
    my $file_site_names = _get_file_site_names();
    return '' if (not defined $file_settings or grep { $_ eq $site_name; } @$file_site_names);
    return " (not a site of settings.yml, which has " . (scalar @$file_site_names ? join(', ', @$file_site_names) : 'none') . ")";
}

# tells ctsms what became of the fetched version (shown on the signup settings tab): applied (no message) or why not,
# with the site keys of settings.yml (suggested in the editor) and this host. A report that cannot be sent (e.g. an
# older ctsms, or one just restarting) is logged once and sent again at the next refresh, as long as ctsms has that
# version; it changes nothing else.
sub _report_ctsms_settings {
    my ($source,$settings,$message) = @_;
    return unless defined $settings;
    if (defined $message) {
        $message =~ s/^configuration file \Q$source\E:\s*//;
        $message =~ s/\s+$//;
    }
    eval {
        CTSMS::BulkProcessor::RestRequests::ctsms::shared::ToolsService::SignupSettings::report_signup_settings($signup_instance_name, {
            reportedVersion => $settings->{version},
            reportMessage => $message,
            reportedSites => _get_file_site_names(),
            reporter => $local_fqdn,
        }, _get_settings_restapi());
    };
    if ($@) {
        my $failure = $@;
        configurationwarn($source,'report cannot be sent: ' . $failure,getlogger(__PACKAGE__)) unless (defined $ctsms_settings_report_failure and $ctsms_settings_report_failure eq $failure);
        $ctsms_settings_report_failure = $failure;
        $ctsms_settings_pending_report = [ $source, $settings, $message ];
    } else {
        $ctsms_settings_report_failure = undef;
        $ctsms_settings_pending_report = undef;
    }
}

sub _merge_settings {
    my ($file,$ctsms) = @_;
    my %merged = ('HASH' eq ref $file ? %$file : ());
    # the saved settings are sites: the keys of a saved site replace those of the same site of the file (e.g. only its
    # default flag), a site that is not in the file is taken as it is
    if ('HASH' eq ref $ctsms and scalar keys %$ctsms) {
        my %sites = ('HASH' eq ref $merged{ctsms_sites} ? %{$merged{ctsms_sites}} : ());
        foreach my $site_name (keys %$ctsms) {
            my $site = $ctsms->{$site_name};
            if ('HASH' eq ref $site and 'HASH' eq ref $sites{$site_name}) {
                $sites{$site_name} = { %{$sites{$site_name}}, %$site };
            } else {
                $sites{$site_name} = $site;
            }
        }
        $merged{ctsms_sites} = \%sites;
    }
    # the settings are changed while they are applied (e.g. a site's department name key becomes the department):
    return dclone(\%merged);
}

# The settings are fetched with the REST API user of config.cfg (ctsmsrestapi_username/ctsmsrestapi_password; it needs
# the permission of DepartmentService.getSignupInstanceByName, e.g. the PROBAND_SIGNUP profile), or if none is set, with
# the default site and language of settings.yml. Never with the credentials of the settings saved in ctsms: settings
# saved there that make another site the default, or give it other credentials, cannot keep Signup from fetching a
# correction.
sub _get_settings_restapi {
    if (defined $ctsmsrestapi_username and length($ctsmsrestapi_username) > 0) {
        return get_ctsms_restapi('signup_settings');
    }
    my $sites = ('HASH' eq ref $file_settings ? $file_settings->{ctsms_sites} : undef);
    die("no ctsms_sites in settings.yml\n") unless 'HASH' eq ref $sites;
    my ($site_name) = grep { 'HASH' eq ref $sites->{$_} and $sites->{$_}->{default}; } sort keys %$sites;
    die("no default site in settings.yml\n") unless defined $site_name;
    # a language the default site has credentials for: default_language_code, else the site's first language
    my $lang = get_ctsms_site_lang($site_name,$file_settings->{default_language_code} // $default_language_code_default,$sites);
    return get_ctsms_site_lang_restapi($site_name,$lang,$sites);
}

sub update_settings {

    my ($data,$configfile) = @_;

    if (defined $data) {
        $file_settings = dclone($data);
        $file_settings_source = $configfile;
        # from the file only: the saved ctsms settings cannot rename the signup instance
        $signup_instance_name = $data->{signup_instance_name};
        return _update_settings(_merge_settings($file_settings,$ctsms_settings),$configfile);
    }
    return 0;

}

# Fetches the signup settings saved in ctsms (when due, or always with $force) and applies them if they changed.
# A failure (ctsms not reachable, invalid settings) is logged and the settings in use are kept. Returns 1 if applied.
my $signup_instance_name_missing_logged = 0;

sub refresh_ctsms_settings {

    my ($force) = @_;
    return 0 unless defined $file_settings;
    unless (defined $signup_instance_name and length($signup_instance_name) > 0) {
        configurationinfo('no signup_instance_name: no signup settings are fetched from ctsms',getlogger(__PACKAGE__)) unless $signup_instance_name_missing_logged++;
        return 0;
    }
    return 0 unless $ctsms_settings_refresh_secs;
    my $now = time();
    return 0 if (not $force and defined $ctsms_settings_checked and $now - $ctsms_settings_checked < $ctsms_settings_refresh_secs);
    $ctsms_settings_checked = $now;
    my $source = 'ctsms signup settings ' . $signup_instance_name;
    my ($settings,$data);
    eval {
        $settings = CTSMS::BulkProcessor::RestRequests::ctsms::shared::ToolsService::SignupSettings::get_signup_settings($signup_instance_name,
            _get_settings_restapi());
    };
    if ($@) {
        configurationwarn($source,'cannot be retrieved: ' . $@,getlogger(__PACKAGE__));
        return 0;
    }
    my $version = (defined $settings ? $settings->{version} : undef);
    my $revision = _get_settings_revision($settings);
    _report_ctsms_settings(@$ctsms_settings_pending_report)
        if (defined $ctsms_settings_pending_report and $revision eq _get_settings_revision($ctsms_settings_pending_report->[1]));
    return 0 if $revision eq $ctsms_settings_revision;
    eval {
        $data = (defined $settings ? parse_yaml_text($settings->{settings},$source) : undef);
        die("not a mapping of sites\n") if (defined $data and 'HASH' ne ref $data);
    };
    if ($@) {
        my $error = $@;
        configurationwarn($source,'version ' . $version . ' not applied: ' . $error,getlogger(__PACKAGE__));
        $ctsms_settings_revision = $revision; # not tried again until they change
        _report_ctsms_settings($source,$settings,$error);
        return 0;
    }
    my $result = 0;
    my $in_use = _get_settings_state();
    eval {
        $result = _update_settings(_merge_settings($file_settings,$data),$source);
    };
    if ($@ or not $result) {
        my $error = ($@ ? $@ : 'invalid settings');
        my $failure = (defined $version ? $version : '-') . ': ' . $error;
        # the version is tried again at the next refresh (e.g. ctsms was not reachable for the per-site lookups), the
        # same failure is logged (and reported) once:
        unless (defined $ctsms_settings_failure and $ctsms_settings_failure eq $revision . ' ' . $failure) {
            configurationwarn($source,'version ' . $failure . ' not applied',getlogger(__PACKAGE__));
            _report_ctsms_settings($source,$settings,$error);
        }
        $ctsms_settings_failure = $revision . ' ' . $failure;
        # back to the settings in use (as they were applied, no REST lookups again):
        _set_settings_state($in_use);
        return 0;
    }
    $ctsms_settings_failure = undef;
    $ctsms_settings = $data;
    $ctsms_settings_revision = $revision;
    configurationinfo($source . ' version ' . (defined $version ? $version : '-') . ' applied',getlogger(__PACKAGE__));
    _report_ctsms_settings($source,$settings,undef);
    return 1;

}

sub _update_settings {

    my ($data,$configfile) = @_;

    if (defined $data) {

        _set_settings_state($settings_defaults);

        my $result = 1;

        $result &= _prepare_working_paths(1);

        $dancer_environment = $data->{dancer_environment} if exists $data->{dancer_environment};
        $proband_create_interval_limit = $data->{proband_create_interval_limit} if exists $data->{proband_create_interval_limit};
        $phone_number_prefix_preset = $data->{phone_number_prefix_preset} if exists $data->{phone_number_prefix_preset};
        $email_notify_preset = stringtobool($data->{email_notify_preset}) if exists $data->{email_notify_preset};
        $phone_notify_preset = stringtobool($data->{phone_notify_preset}) if exists $data->{phone_notify_preset};
        $proband_agreed_preset = stringtobool($data->{proband_agreed_preset}) if exists $data->{proband_agreed_preset};
        $default_language_code = $data->{default_language_code} if exists $data->{default_language_code};
        $system_timezone = $data->{system_timezone} if exists $data->{system_timezone};
        $default_timezone = $data->{default_timezone} if exists $data->{default_timezone};
        $default_date_format = $data->{default_date_format} if exists $data->{default_date_format};
        $default_decimal_separator = $data->{default_decimal_separator} if exists $data->{default_decimal_separator}; # expected by the user entry

        $address_show_province = stringtobool($data->{address_show_province}) if exists $data->{address_show_province};
        $address_show_country = stringtobool($data->{address_show_country}) if exists $data->{address_show_country};
        $address_country = $data->{address_country} if exists $data->{address_country};
        $address_province = $data->{address_province} if exists $data->{address_province};
        $language_menu = stringtobool($data->{language_menu}) if exists $data->{language_menu};

        $ctsms_base_uri = $data->{ctsms_base_uri} if exists $data->{ctsms_base_uri};

        $google_site_verification = $data->{google_site_verification} if exists $data->{google_site_verification};
        $favicon = $data->{favicon} if exists $data->{favicon};
        $content_security_policy = $data->{content_security_policy} if exists $data->{content_security_policy};
        $rest_api_jwt_reissue_on_ajax = stringtobool($data->{rest_api_jwt_reissue_on_ajax}) if exists $data->{rest_api_jwt_reissue_on_ajax};
        $input_field_integer_text = stringtobool($data->{input_field_integer_text}) if exists $data->{input_field_integer_text};
        $input_field_file_size_limit = $data->{input_field_file_size_limit} if exists $data->{input_field_file_size_limit};
        $ctsms_settings_refresh_secs = $data->{ctsms_settings_refresh_secs} if exists $data->{ctsms_settings_refresh_secs};

        $ctsms_sites = $data->{ctsms_sites} if exists $data->{ctsms_sites};
        $default_site = undef;

        if ('HASH' eq ref $ctsms_sites) {
            foreach my $site_name (keys %$ctsms_sites) {
                my $site = $ctsms_sites->{$site_name};
                if ('HASH' eq ref $site) {
                    if ($site->{default}) {
                        if (defined $default_site) {
                            configurationwarn($configfile,"$site_name - default site already defined",getlogger(__PACKAGE__));
                        } else {
                            $default_site = $site_name;
                        }
                    }
                    $site->{timezone} = $default_timezone unless $site->{timezone};
                    $site->{date_format} = $default_date_format unless $site->{date_format};
                    $site->{decimal_separator} = $default_decimal_separator unless $site->{decimal_separator};
                    my $credentials = $site->{credentials};
                    if ('HASH' eq ref $credentials) {
                        unless ('HASH' eq ref $site->{mass_mail}) {
                            $site->{mass_mail} = { map { $_ => $site->{mass_mail}; } keys %$credentials };
                        }
                        foreach my $lang (keys %$credentials) {
                            if ('HASH' eq ref $credentials->{$lang} and defined $credentials->{$lang}->{secret} and defined $credentials->{$lang}->{password}) {
                                configurationerror($configfile,"$site_name - credentials $lang: password or secret, not both",getlogger(__PACKAGE__));
                            }
                            my $departments = CTSMS::BulkProcessor::RestRequests::ctsms::shared::SelectionSetService::Department::get_items(0,get_ctsms_site_lang_restapi($site_name,$lang));
                            my $department_nameL10nKey = (ref $site->{department} ? $site->{department}->{nameL10nKey} : $site->{department});
                            my $department;
                            $department = [ grep { local $_ = $_; $_->{nameL10nKey} eq $department_nameL10nKey; } @$departments ]->[0] if $department_nameL10nKey;
                            configurationerror($configfile,"$site_name - no or unknown department",getlogger(__PACKAGE__)) unless defined $department;
                            if (ref $site->{department}) {
                                $site->{department}->{name}->{$lang} = $department->{name};
                            } else {
                                $site->{department} = $department;
                                $site->{department}->{name} = { $lang => $department->{name} };
                            }

                            my $trial_department_nameL10nKey = (ref $site->{trial_department} ? $site->{trial_department}->{nameL10nKey} : $site->{trial_department});
                            if ($trial_department_nameL10nKey) {
                                my $trial_department = [ grep { local $_ = $_; $_->{nameL10nKey} eq $trial_department_nameL10nKey; } @$departments ]->[0];
                                configurationerror($configfile,"$site_name - no or unknown trial site",getlogger(__PACKAGE__)) unless defined $trial_department;

                                    if (ref $site->{trial_department}) {
                                        $site->{trial_department}->{name}->{$lang} = $trial_department->{name};
                                    } else {
                                        $site->{trial_department} = dclone($trial_department);
                                        $site->{trial_department}->{name} = { $lang => $trial_department->{name} };
                                    }




                            }

                            my $probandcategory = CTSMS::BulkProcessor::RestRequests::ctsms::shared::SelectionSetService::ProbandCategory::get_preset_item(1,1,0,get_ctsms_site_lang_restapi($site_name,$lang));
                            configurationerror($configfile,"$site_name - no proband category preset found",getlogger(__PACKAGE__)) unless defined $probandcategory;
                            if (ref $site->{proband_category}) {
                                $site->{proband_category}->{name}->{$lang} = $probandcategory->{name};
                            } else {
                                $site->{proband_category} = $probandcategory;
                                $site->{proband_category}->{name} = { $lang => $probandcategory->{name} };
                            }

                            my $contactdetailtypes = CTSMS::BulkProcessor::RestRequests::ctsms::shared::SelectionSetService::ContactDetailType::get_proband_items(1,undef,0,get_ctsms_site_lang_restapi($site_name,$lang));
                            my $phonecontactdetailtype_nameL10nKey = (ref $site->{phone_contact_detail_type} ? $site->{phone_contact_detail_type}->{nameL10nKey} : $site->{phone_contact_detail_type});
                            my $phonecontactdetailtype;
                            $phonecontactdetailtype = [ grep { local $_ = $_; $_->{nameL10nKey} eq $phonecontactdetailtype_nameL10nKey; } @$contactdetailtypes ]->[0] if $phonecontactdetailtype_nameL10nKey;
                            configurationerror($configfile,"$site_name - no or unknown phone contact detail type",getlogger(__PACKAGE__)) unless defined $phonecontactdetailtype;
                            if (ref $site->{phone_contact_detail_type}) {
                                $site->{phone_contact_detail_type}->{name}->{$lang} = $phonecontactdetailtype->{name};
                            } else {
                                $site->{phone_contact_detail_type} = $phonecontactdetailtype;
                                $site->{phone_contact_detail_type}->{name} = { $lang => $phonecontactdetailtype->{name} };
                            }
                            my $emailcontactdetailtype_nameL10nKey = (ref $site->{email_contact_detail_type} ? $site->{email_contact_detail_type}->{nameL10nKey} : $site->{email_contact_detail_type});
                            my $emailcontactdetailtype;
                            $emailcontactdetailtype = [ grep { local $_ = $_; $_->{nameL10nKey} eq $emailcontactdetailtype_nameL10nKey; } @$contactdetailtypes ]->[0] if $emailcontactdetailtype_nameL10nKey;
                            configurationerror($configfile,"$site_name - no or unknown email contact detail type",getlogger(__PACKAGE__)) unless defined $emailcontactdetailtype;
                            if (ref $site->{email_contact_detail_type}) {
                                $site->{email_contact_detail_type}->{name}->{$lang} = $emailcontactdetailtype->{name};
                            } else {
                                $site->{email_contact_detail_type} = $emailcontactdetailtype;
                                $site->{email_contact_detail_type}->{name} = { $lang => $emailcontactdetailtype->{name} };
                            }

                            my $addresstypes = CTSMS::BulkProcessor::RestRequests::ctsms::shared::SelectionSetService::AddressType::get_proband_items(1,undef,0,get_ctsms_site_lang_restapi($site_name,$lang));
                            my $addresstype_nameL10nKey = (ref $site->{address_type} ? $site->{address_type}->{nameL10nKey} : $site->{address_type});
                            my $addresstype;
                            $addresstype = [ grep { local $_ = $_; $_->{nameL10nKey} eq $addresstype_nameL10nKey; } @$addresstypes ]->[0] if $addresstype_nameL10nKey;
                            configurationerror($configfile,"$site_name - no or unknown address type",getlogger(__PACKAGE__)) unless defined $addresstype;
                            if (ref $site->{address_type}) {
                                $site->{address_type}->{name}->{$lang} = $addresstype->{name};
                            } else {
                                $site->{address_type} = $addresstype;
                                $site->{address_type}->{name} = { $lang => $addresstype->{name} };
                            }

                            if (ref $site->{inquiry_trial}) {

                            } elsif (defined $site->{inquiry_trial} and length($site->{inquiry_trial}) > 0) {
                                $site->{inquiry_trial} = CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::Trial::get_item(
                                    $site->{inquiry_trial},
                                    { _activeInquiryCount => 1, _overrides => { signupInquiries => \1, }, },
                                    get_ctsms_site_lang_restapi($site_name,$lang)
                                );
                                configurationerror($configfile,"$site_name - default inquiry form has no form fields",getlogger(__PACKAGE__)) unless $site->{inquiry_trial}->{_activeInquiryCount};
                            }

                            if (ref $site->{mass_mail}->{$lang}) {

                            } elsif (defined $site->{mass_mail}->{$lang} and length($site->{mass_mail}->{$lang}) > 0) {
                                my @mails = map { CTSMS::BulkProcessor::RestRequests::ctsms::massmail::MassMailService::MassMail::get_item($_,0,get_ctsms_site_lang_restapi($site_name,$lang)); } split_tuple($site->{mass_mail}->{$lang});
                                $site->{mass_mail}->{$lang} = \@mails;

                            }

                        }
                    } else {
                        configurationerror($configfile,"$site_name - credentials hash required" . _get_site_hint($site_name),getlogger(__PACKAGE__));
                    }
                } else {
                    configurationerror($configfile,"$site_name - hash required" . _get_site_hint($site_name),getlogger(__PACKAGE__));
                }
            }
        } else {
            configurationerror($configfile,"ctsms_sites hash required",getlogger(__PACKAGE__));
        }
        configurationerror($configfile,"no default site specified",getlogger(__PACKAGE__)) unless defined $default_site;

        return $result;

    }
    return 0;

}

# the languages of a site: those of its credentials. The settings per language (credentials, mass mails, and the
# department/type names fetched with these credentials) exist only for them, so only they can be selected.
sub get_ctsms_site_langs {
    my ($site_name,$sites) = @_;
    my $site = ($sites // $ctsms_sites)->{$site_name};
    return [] unless (ref $site eq 'HASH' and ref $site->{credentials} eq 'HASH');
    return [ sort grep { ref $site->{credentials}->{$_} eq 'HASH'; } keys %{$site->{credentials}} ];
}

# the language a site uses for a UI language: the language itself if the site has it, else default_language_code if
# the site has that, else the site's first language
sub get_ctsms_site_lang {
    my ($site_name,$lang,$sites) = @_;
    my $site_langs = get_ctsms_site_langs($site_name,$sites);
    return $lang unless @$site_langs;
    return $lang if grep { $_ eq $lang; } @$site_langs;
    return $default_language_code if grep { $_ eq $default_language_code; } @$site_langs;
    return $site_langs->[0];
}

sub get_ctsms_site_lang_restapi {
    my ($site_name,$lang,$sites) = @_;
    my $site = ($sites // $ctsms_sites)->{$site_name};
    my $login;
    if (ref $site eq 'HASH'
        and ref $site->{credentials} eq 'HASH'
        and ref $site->{credentials}->{$lang} eq 'HASH') {
        $login = $site->{credentials}->{$lang};
    }
    my ($username,$password) = ($login ? ($login->{username},$login->{password}) : (undef,undef));
    if ($login and defined $login->{secret} and length($login->{secret}) > 0) {
        # the credentials secret is read with each call: a password change in ctsms
        # updates its password= line (if its username= line names the user), and the next request uses the new one
        my $jwt;
        ($username,$password,$jwt) = parse_credentials($username,get_secret($login->{secret}));
        configurationerror("secret '$login->{secret}'","$site_name - jwt= credentials are not supported, use username= and password= lines",getlogger(__PACKAGE__)) if defined $jwt;
    }
    my @args = ((ref $site eq 'HASH' ? $site->{uri} : undef),
        $username,
        $password,
        (ref $site eq 'HASH' ? $site->{realm} : undef));
    # one client per credentials: the settings saved in ctsms (refresh_ctsms_settings) or the credentials secret can
    # change them while the app runs, and a client keeps the credentials it was set up with
    return get_ctsms_restapi($site_name . '_' . $lang . '_' . md5_hex(utf8_encoded(join("\0", map { defined $_ ? '1' . $_ : '0'; } @args))),@args);
}

sub _prepare_working_paths {

    my ($create) = @_;
    my $result = 1;
    my $path_result;

    ($path_result,$dancer_sessions_path) = create_path($working_path . 'sessions',$dancer_sessions_path,$create,\&fileerror,getlogger(__PACKAGE__));
    $result &= $path_result;
    ($path_result,$file_uploads_path) = create_path($working_path . 'uploads',$file_uploads_path,$create,\&fileerror,getlogger(__PACKAGE__));
    $result &= $path_result;





    return $result;

}

1;
