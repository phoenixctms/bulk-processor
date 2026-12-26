package CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::TeamMember;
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

use CTSMS::BulkProcessor::Utils qw(booltostring);

require Exporter;
our @ISA = qw(Exporter CTSMS::BulkProcessor::RestItem);
our @EXPORT_OK = qw(
    get_item
    get_item_path
    
    add_item
    update_item
    delete_item
    get_defaults
    get_trial_list
);

my $default_restapi = \&get_ctsms_restapi;
my $get_item_path_query = sub {
    my ($id) = @_;
    return 'teammember/' . $id;
};
my $get_add_path_query = sub {
    return 'teammember/';
};
my $get_update_path_query = sub {
    return 'teammember/';
};
my $get_delete_path_query = sub {
    my ($id) = @_;
    return 'teammember/' . $id;
};
my $get_defaults_path_query = sub {
    my ($trial_id) = @_;
    my %params = ();
    $params{trialId} = $trial_id if defined $trial_id;
    return 'teammember/defaults' . get_query_string(\%params);
};
my $get_trial_path_query = sub {
    my ($trial_id) = @_;
    return 'trial/' . $trial_id . '/list/teammember';
};

my $fieldnames = [
    "access",
    "ecrfDesign",
    "ecrfEntry",
    "id",
    "modifiedTimestamp",
    "modifiedUser",
    "notifyEcrfFieldStatus",
    "notifyEcrfReviewStatus",
    "notifyEcrfValidatedStatus",
    "notifyEcrfVerifiedStatus",
    "notifyOther",
    "notifyTimelineEvent",
    "resolve",
    "role",
    "setup",
    "sign",
    "staff",
    "trial",
    "unblind",
    "verify",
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

sub delete_item {

    my ($id,$load_recursive,$restapi,$headers) = @_;
    my $api = _get_api($restapi,$default_restapi);
    return builditems_fromrows($api->delete(&$get_delete_path_query($id),$headers),$load_recursive,$restapi);

}

# the presets of the editor (a plain hash, an *InVO):
sub get_defaults {

    my ($trial_id,$restapi,$headers) = @_;
    my $api = _get_api($restapi,$default_restapi);
    return $api->get(&$get_defaults_path_query($trial_id),$headers);

}

sub get_trial_list {

    my ($trial_id,$p,$sf,$load_recursive,$restapi,$headers) = @_;
    my $api = _get_api($restapi,$default_restapi);
    return builditems_fromrows($api->extract_collection_items($api->get($api->get_collection_page_query_uri(&$get_trial_path_query($trial_id),$p,$sf),$headers),$p),$load_recursive,$restapi);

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
