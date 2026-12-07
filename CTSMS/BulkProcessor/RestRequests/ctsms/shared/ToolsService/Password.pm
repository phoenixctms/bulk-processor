package CTSMS::BulkProcessor::RestRequests::ctsms::shared::ToolsService::Password;
use strict;

## no critic

use CTSMS::BulkProcessor::ConnectorPool qw(
    get_ctsms_restapi
);

use CTSMS::BulkProcessor::RestConnectors::CtsmsRestApi qw(_get_api);

require Exporter;
our @ISA = qw(Exporter);
our @EXPORT_OK = qw(
    get_new_password
    get_user_inheritable_properties
);

my $default_restapi = \&get_ctsms_restapi;
my $get_newpassword_path_query = sub {
    return 'tools/newpassword';
};
my $get_userinheritableproperties_path_query = sub {
    return 'tools/userinheritableproperties';
};

# a new password with the policy and the logon limitation presets (a plain hash, a PasswordInVO), as the Generate button:
sub get_new_password {

    my ($restapi,$headers) = @_;
    my $api = _get_api($restapi,$default_restapi);
    return $api->get(&$get_newpassword_path_query(),$headers);

}

# the names of the user properties a user can inherit from its parent:
sub get_user_inheritable_properties {

    my ($restapi,$headers) = @_;
    my $api = _get_api($restapi,$default_restapi);
    return $api->get(&$get_userinheritableproperties_path_query(),$headers);

}

1;
