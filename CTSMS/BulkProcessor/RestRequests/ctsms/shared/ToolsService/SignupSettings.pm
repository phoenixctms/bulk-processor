package CTSMS::BulkProcessor::RestRequests::ctsms::shared::ToolsService::SignupSettings;
use strict;

## no critic

use HTTP::Status qw(HTTP_NO_CONTENT);
use URI::Escape qw(uri_escape_utf8);

use CTSMS::BulkProcessor::ConnectorPool qw(
    get_ctsms_restapi
);

use CTSMS::BulkProcessor::RestConnectors::CtsmsRestApi qw(_get_api);

require Exporter;
our @ISA = qw(Exporter);
our @EXPORT_OK = qw(
    get_signup_settings
    report_signup_settings
);

my $default_restapi = \&get_ctsms_restapi;
my $get_signup_settings_path_query = sub {
    my ($name) = @_;
    return 'tools/signupsettings/' . uri_escape_utf8($name);
};
my $get_report_signup_settings_path_query = sub {
    my ($name) = @_;
    return 'tools/signupsettings/' . uri_escape_utf8($name) . '/report';
};

sub get_signup_settings {

    # the settings of the signup instance saved in ctsms (site module, signup settings tab):
    # { name => ..., settings => YAML, version => n, ... }, undef if there are none (204 no content).
    # dies if they cannot be retrieved.
    my ($name, $restapi, $headers) = @_;
    my $api = _get_api($restapi, $default_restapi);
    my $settings = $api->get(&$get_signup_settings_path_query($name), $headers);
    return undef if $api->response->code == HTTP_NO_CONTENT;
    die("invalid signup settings\n") unless ('HASH' eq ref $settings and exists $settings->{settings});
    return $settings;

}

sub report_signup_settings {

    # tells ctsms (shown on the signup settings tab) what became of the fetched settings:
    # { reportedVersion => n, reportMessage => undef if applied, else why not, reportedSites => [ site keys of settings.yml ],
    # reporter => host name }. dies if the report cannot be sent.
    my ($name, $in, $restapi, $headers) = @_;
    my $api = _get_api($restapi, $default_restapi);
    return $api->put(&$get_report_signup_settings_path_query($name), $in, $headers);

}

1;
