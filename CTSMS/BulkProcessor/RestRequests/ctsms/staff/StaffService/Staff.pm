package CTSMS::BulkProcessor::RestRequests::ctsms::staff::StaffService::Staff;
use strict;

## no critic

use CTSMS::BulkProcessor::ConnectorPool qw(
    get_ctsms_restapi
);

use CTSMS::BulkProcessor::RestProcessor qw(
    copy_row
    get_query_string
);

use CTSMS::BulkProcessor::RestConnectors::CtsmsRestApi qw(_get_api);
use CTSMS::BulkProcessor::RestItem qw();

use CTSMS::BulkProcessor::RestRequests::ctsms::staff::StaffService::StaffContactDetailValue qw();
use CTSMS::BulkProcessor::RestRequests::ctsms::staff::StaffService::StaffAddress qw();
use CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::TeamMember qw();

use CTSMS::BulkProcessor::Utils qw(booltostring);

require Exporter;
our @ISA = qw(Exporter CTSMS::BulkProcessor::RestItem);
our @EXPORT_OK = qw(
    get_item
    get_item_path
    
    add_item
    update_item
    get_defaults
    get_person_duplicates
    get_organisation_duplicates
    get_contactdetailvalues
    get_addresses
    get_trialmemberships
);

my $default_restapi = \&get_ctsms_restapi;
my $get_item_path_query = sub {
    my ($id) = @_;
    return 'staff/' . $id;
};
my $get_add_path_query = sub {
    return 'staff/';
};
my $get_update_path_query = sub {
    return 'staff/';
};
my $get_defaults_path_query = sub {
    return 'staff/defaults';
};
my $get_personduplicates_path_query = sub {
    my ($first_name,$last_name,$date_of_birth,$exclude_id) = @_;
    my %params = ( firstName => $first_name, lastName => $last_name, );
    $params{dateOfBirth} = $date_of_birth if length($date_of_birth);
    $params{excludeId} = $exclude_id if defined $exclude_id;
    return 'staff/personduplicates' . get_query_string(\%params);
};
my $get_organisationduplicates_path_query = sub {
    my ($organisation_name,$exclude_id) = @_;
    my %params = ( organisationName => $organisation_name, );
    $params{excludeId} = $exclude_id if defined $exclude_id;
    return 'staff/organisationduplicates' . get_query_string(\%params);
};
my $get_sublist_path_query = sub {
    my ($id,$resource) = @_;
    return 'staff/' . $id . '/list/' . $resource;
};

my $fieldnames = [
    "age",
    "allocatable",
    "category",
    "children",
    "childrenCount",
    "citizenship",
    "cvAcademicTitle",
    "cvOrganisationName",
    "dateOfBirth",
    "deferredDelete",
    "deferredDeleteReason",
    "department",
    "employee",
    "firstName",
    "gender",
    "hasImage",
    "id",
    "imageShowCv",
    "initials",
    "lastName",
    "maxOverlappingShifts",
    "modifiedTimestamp",
    "modifiedUser",
    "name",
    "nameSortable",
    "nameWithTitles",
    "organisationName",
    "parent",
    "person",
    "postpositionedTitle1",
    "postpositionedTitle2",
    "postpositionedTitle3",
    "prefixedTitle1",
    "prefixedTitle2",
    "prefixedTitle3",
    "supervisor",
    "version",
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

sub add_item {

    my ($in,$load_recursive,$restapi,$headers) = @_;
    my $api = _get_api($restapi,$default_restapi);
    return builditems_fromrows($api->post(&$get_add_path_query(),$in,$headers),$load_recursive,$restapi);

}

sub update_item {

    my ($in,$load_recursive,$restapi,$headers) = @_;
    my $api = _get_api($restapi,$default_restapi);
    return builditems_fromrows($api->put(&$get_update_path_query(),$in,$headers),$load_recursive,$restapi);

}

sub get_defaults {

    my (,$load_recursive,$restapi,$headers) = @_;
    my $api = _get_api($restapi,$default_restapi);
    return builditems_fromrows($api->get(&$get_defaults_path_query(),$headers),$load_recursive,$restapi);

}

sub get_person_duplicates {

    my ($first_name,$last_name,$date_of_birth,$exclude_id,$load_recursive,$restapi,$headers) = @_;
    my $api = _get_api($restapi,$default_restapi);
    return builditems_fromrows($api->get(&$get_personduplicates_path_query($first_name,$last_name,$date_of_birth,$exclude_id),$headers),$load_recursive,$restapi);

}

sub get_organisation_duplicates {

    my ($organisation_name,$exclude_id,$load_recursive,$restapi,$headers) = @_;
    my $api = _get_api($restapi,$default_restapi);
    return builditems_fromrows($api->get(&$get_organisationduplicates_path_query($organisation_name,$exclude_id),$headers),$load_recursive,$restapi);

}

sub get_contactdetailvalues {

    my ($id,$p,$sf,$restapi,$headers) = @_;
    my $api = _get_api($restapi,$default_restapi);
    return CTSMS::BulkProcessor::RestRequests::ctsms::staff::StaffService::StaffContactDetailValue::builditems_fromrows(
        $api->extract_collection_items($api->get($api->get_collection_page_query_uri(&$get_sublist_path_query($id,'staffcontactdetailvalue'),$p,$sf),$headers),$p));

}

sub get_addresses {

    my ($id,$p,$sf,$restapi,$headers) = @_;
    my $api = _get_api($restapi,$default_restapi);
    return CTSMS::BulkProcessor::RestRequests::ctsms::staff::StaffService::StaffAddress::builditems_fromrows(
        $api->extract_collection_items($api->get($api->get_collection_page_query_uri(&$get_sublist_path_query($id,'staffaddress'),$p,$sf),$headers),$p));

}

sub get_trialmemberships {

    my ($id,$p,$sf,$restapi,$headers) = @_;
    my $api = _get_api($restapi,$default_restapi);
    return CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::TeamMember::builditems_fromrows(
        $api->extract_collection_items($api->get($api->get_collection_page_query_uri(&$get_sublist_path_query($id,'trialmembership'),$p,$sf),$headers),$p));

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
