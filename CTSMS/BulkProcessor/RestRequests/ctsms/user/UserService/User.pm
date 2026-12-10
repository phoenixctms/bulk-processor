package CTSMS::BulkProcessor::RestRequests::ctsms::user::UserService::User;
use strict;

## no critic

use CTSMS::BulkProcessor::ConnectorPool qw(
    get_ctsms_restapi

);

use CTSMS::BulkProcessor::RestProcessor qw(
    copy_row
    get_query_string
    override_fields
);

use CTSMS::BulkProcessor::RestConnectors::CtsmsRestApi qw(_get_api);
use CTSMS::BulkProcessor::RestItem qw();

require Exporter;
our @ISA = qw(Exporter CTSMS::BulkProcessor::RestItem);
our @EXPORT_OK = qw(
    get_item
    get_item_path

    search
    add_item
    get_list
    get_defaults
    get_password
    set_password
    set_permission_profiles
);

my $default_restapi = \&get_ctsms_restapi;
my $get_item_path_query = sub {
    my ($id) = @_;
    return 'user/' . $id;
};
my $get_search_path_query = sub {
    return 'search/user/search';
};
my $get_add_path_query = sub {
    return 'user/';
};
my $get_list_path_query = sub {
    my ($filters) = @_;
    # PSF filters by property path (e.g. name, identity.id); any_department: not only the users of the own site
    return 'user/' . get_query_string({ any_department => 'true', %{$filters // {}} });
};
my $get_defaults_path_query = sub {
    return 'user/defaults';
};
my $get_password_path_query = sub {
    my ($id) = @_;
    return 'user/' . $id . '/password';
};
my $get_permissionprofiles_path_query = sub {
    my ($id) = @_;
    return 'user/' . $id . '/permissionprofiles';
};

my $fieldnames = [
   "id",
   "name",
   "version",
   "modifiedTimestamp",
   "locked",
   "lockedUntrusted",
   "locale",
   "timeZone",
   "dateFormat",
   "decimalSeparator",
   "theme",
   "authMethod",
   "authProvider",
   "showTooltips",
   "decrypt",
   "decryptUntrusted",
   "deferredDelete",
   "deferredDeleteReason",
   "enableInventoryModule",
   "enableStaffModule",
   "enableCourseModule",
   "enableTrialModule",
   "enableInputFieldModule",
   "enableProbandModule",
   "enableMassMailModule",
   "enableUserModule",
   "visibleInventoryTabList",
   "visibleStaffTabList",
   "visibleCourseTabList",
   "visibleTrialTabList",
   "visibleProbandTabList",
   "visibleInputFieldTabList",
   "visibleUserTabList",
   "visibleMassMailTabList",
   "identity",
   "department",
   "parent",
   "children",
   "tabOrientation",
   "dutyRosterCalendarFilters",
   "inventoryBookingCalendarFilters",
   "inheritedProperties",
   "childrenCount",
   "inheritedPermissionProfileGroups",
   "enableDepartmentModule",
   "visibleDepartmentTabList",
];

sub new {

    my $class = shift;
    my $self = CTSMS::BulkProcessor::RestItem->new($class,$fieldnames);

    copy_row($self,shift,$fieldnames);

    return $self;

}

sub get_item {

    my ($id,$load_recursive,$restapi,$headers) = @_;
    my $api = _get_api($restapi,$default_restapi);
    return builditems_fromrows($api->get(&$get_item_path_query($id),$headers),$load_recursive,$restapi);

}

sub search {

    my ($in,$p,$sf,$load_recursive,$restapi,$headers) = @_;
    my $api = _get_api($restapi,$default_restapi);
    return builditems_fromrows($api->extract_collection_items($api->post($api->get_collection_page_query_uri(&$get_search_path_query(),$p,$sf),$in,$headers),$p),$load_recursive,$restapi);

}

sub add_item {

    my ($in,$plain_department_password,$load_recursive,$restapi,$headers) = @_;
    my $api = _get_api($restapi,$default_restapi);
    return builditems_fromrows($api->post(&$get_add_path_query(),{
        user => $in,
        plainDepartmentPassword => $plain_department_password,
    },$headers),$load_recursive,$restapi);

}

sub get_list {

    my ($filters,$p,$sf,$load_recursive,$restapi,$headers) = @_;
    my $api = _get_api($restapi,$default_restapi);
    return builditems_fromrows($api->extract_collection_items($api->get($api->get_collection_page_query_uri(&$get_list_path_query($filters),$p,$sf),$headers),$p),$load_recursive,$restapi);

}

# the presets of a new user without a parent (a plain hash, a UserInVO):
sub get_defaults {

    my ($restapi,$headers) = @_;
    my $api = _get_api($restapi,$default_restapi);
    return $api->get(&$get_defaults_path_query(),$headers);

}

# the settings of the current password of a user (a plain hash, a PasswordOutVO), undef if it has none:
sub get_password {

    my ($id,$restapi,$headers) = @_;
    my $api = _get_api($restapi,$default_restapi);
    return $api->get(&$get_password_path_query($id),$headers);

}

sub set_password {

    my ($id,$password_in,$plain_department_password,$reset_otp_secret,$restapi,$headers) = @_;
    my $api = _get_api($restapi,$default_restapi);
    return $api->post(&$get_password_path_query($id),{
        password => $password_in,
        plainDepartmentPassword => $plain_department_password,
        resetOtpSecret => ($reset_otp_secret ? \1 : \0),
    },$headers);

}

sub set_permission_profiles {

    my ($id,$profiles,$inherited_permission_profile_groups,$restapi,$headers) = @_;
    my $api = _get_api($restapi,$default_restapi);
    return $api->put(&$get_permissionprofiles_path_query($id),{
        profiles => $profiles // [],
        inheritedPermissionProfileGroups => $inherited_permission_profile_groups // [],
    },$headers);

}

sub builditems_fromrows {

    my ($rows,$load_recursive,$restapi) = @_;

    my $item;

    if (defined $rows and ref $rows eq 'ARRAY') {
        my @items = ();
        foreach my $row (@$rows) {
            $item = __PACKAGE__->new($row);

            push @items,$item;
        }
        return \@items;
    } elsif (defined $rows and ref $rows eq 'HASH') {
        $item = __PACKAGE__->new($rows);

        return $item;
    }
    return undef;

}

sub get_item_path {

    my ($id) = @_;
    return &$get_item_path_query($id);

}

sub TO_JSON {

    my $self = shift;
    return { %{$self} };

}

1;
