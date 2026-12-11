package CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::Trial;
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

use CTSMS::BulkProcessor::Utils qw(booltostring);



use CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::Inquiry qw();

require Exporter;
our @ISA = qw(Exporter CTSMS::BulkProcessor::RestItem);
our @EXPORT_OK = qw(
    get_list
    get_item
    get_item_path

    get_ecrffieldmaxselectionsetvaluecount
    get_inquirymaxselectionsetvaluecount
    get_inquirycount
    get_inquiryvisits
    get_probandlistentrymaxposition

    get_signup_list

    search
);

my $default_restapi = \&get_ctsms_restapi;
my $get_item_path_query = sub {
    my ($id) = @_;
    return 'trial/' . $id;
};
my $get_signuplist_path_query = sub {
    my ($department_id) = @_;
    my %params = ();
    $params{department_id} = $department_id if defined $department_id;

    return 'trial/signup' . get_query_string(\%params);
};

my $get_list_path_query = sub {
    my ($filters) = @_;
    # PSF filters by property path (e.g. name); any_department: not only the trials of the own site
    return 'trial/' . get_query_string({ any_department => 'true', %{$filters // {}} });
};
my $get_search_path_query = sub {
    return 'search/trial/search';
};
my $get_ecrffieldmaxselectionsetvaluecount_path_query = sub {
    my ($id) = @_;
    return 'trial/' . $id . '/ecrffieldmaxselectionsetvaluecount';
};
my $get_inquirymaxselectionsetvaluecount_path_query = sub {
    my ($id) = @_;
    return 'trial/' . $id . '/inquirymaxselectionsetvaluecount';
};
my $get_inquirycount_path_query = sub {
    my ($id, $visit_id, $active, $active_signup) = @_;
    my %params = ();
    $params{visit_id} = $visit_id if defined $visit_id;
    $params{active} = booltostring($active) if defined $active;
    $params{active_signup} = booltostring($active_signup) if defined $active_signup;
    return 'trial/' . $id . '/inquirycount' . get_query_string(\%params);
};
my $get_inquiryvisits_path_query = sub {
    my ($id, $active, $active_signup) = @_;
    my %params = ();
    $params{active} = booltostring($active) if defined $active;
    $params{active_signup} = booltostring($active_signup) if defined $active_signup;
    return 'trial/' . $id . '/inquiryvisits' . get_query_string(\%params);
};
my $get_probandlistentrymaxposition_path_query = sub {
    my ($id) = @_;
    return 'trial/' . $id . '/probandlistentrymaxposition';
};

my $fieldnames = [
    "blockingPeriod",
    "blockingPeriodDays",
    "department",
    "description",
    "dutySelfAllocationLocked",
    "dutySelfAllocationLockedFrom",
    "dutySelfAllocationLockedUntil",
    "exclusiveProbands",
    "ecrfValueInputEnabled",
    "inquiryValueInputEnabled",
    "id",
    "modifiedTimestamp",
    "modifiedUser",
    "name",
    "signupDescription",
    "signupInquiries",
    "signupProbandList",
    "signupRandomize",
    "sponsoring",
    "status",
    "surveyStatus",
    "title",
    "type",
    "randomization",
    "randomizationLocked",
    "version",
    "deferredDelete",
    "deferredDeleteReason",
    "probandAliasFormat",
    "visitScheduleAppointmentVOs",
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


sub get_ecrffieldmaxselectionsetvaluecount {

    my ($id,$restapi,$headers) = @_;
    my $api = _get_api($restapi,$default_restapi);
    return $api->get(&$get_ecrffieldmaxselectionsetvaluecount_path_query($id),$headers);

}

sub get_inquirycount {

    # the inquiries of the visit, without visit the inquiries that are not assigned to visits
    my ($id,$visit_id,$active,$active_signup,$restapi,$headers) = @_;
    my $api = _get_api($restapi,$default_restapi);
    return $api->get(&$get_inquirycount_path_query($id,$visit_id,$active,$active_signup),$headers);

}

sub get_inquiryvisits {

    # the visits (plain rows) that inquiries of the trial are assigned to
    my ($id,$active,$active_signup,$restapi,$headers) = @_;
    my $api = _get_api($restapi,$default_restapi);
    return $api->get(&$get_inquiryvisits_path_query($id,$active,$active_signup),$headers);

}

sub get_inquirymaxselectionsetvaluecount {

    my ($id,$restapi,$headers) = @_;
    my $api = _get_api($restapi,$default_restapi);
    return $api->get(&$get_inquirymaxselectionsetvaluecount_path_query($id),$headers);

}

sub get_probandlistentrymaxposition {

    my ($id,$restapi,$headers) = @_;
    my $api = _get_api($restapi,$default_restapi);
    return $api->get(&$get_probandlistentrymaxposition_path_query($id),$headers);

}

sub get_signup_list {

    my ($department_id,$p,$sf,$load_recursive,$restapi,$headers) = @_;
    my $api = _get_api($restapi,$default_restapi);
    return builditems_fromrows($api->extract_collection_items($api->get($api->get_collection_page_query_uri(&$get_signuplist_path_query($department_id),$p,$sf),$headers),$p),$load_recursive,$restapi);

}

sub get_list {

    my ($filters,$p,$sf,$load_recursive,$restapi,$headers) = @_;
    my $api = _get_api($restapi,$default_restapi);
    return builditems_fromrows($api->extract_collection_items($api->get($api->get_collection_page_query_uri(&$get_list_path_query($filters),$p,$sf),$headers),$p),$load_recursive,$restapi);

}

sub search {

    my ($in,$p,$sf,$load_recursive,$restapi,$headers) = @_;
    my $api = _get_api($restapi,$default_restapi);
    return builditems_fromrows($api->extract_collection_items($api->post($api->get_collection_page_query_uri(&$get_search_path_query(),$p,$sf),$in,$headers),$p),$load_recursive,$restapi);

}


sub builditems_fromrows {

    my ($rows,$load_recursive,$restapi) = @_;

    my $item;

    if (defined $rows and ref $rows eq 'ARRAY') {
        my @items = ();
        foreach my $row (@$rows) {
            $item = __PACKAGE__->new($row);

            # transformations go here ...
            transformitem($item,$load_recursive,$restapi);

            push @items,$item;
        }
        return \@items;
    } elsif (defined $rows and ref $rows eq 'HASH') {
        $item = __PACKAGE__->new($rows);
        transformitem($item,$load_recursive,$restapi);
        return $item;
    }
    return undef;

}

sub locked {
    my $self = shift;
    if ($self->{status}->{lockdown}) {
        return 1;
    }
    return 0;
}

sub transformitem {
    my ($item,$load_recursive,$restapi) = @_;
    if ($load_recursive) {
        $load_recursive = {} unless ref $load_recursive;
        override_fields($item,$load_recursive);
        my $field = "_activeInquiryCount";
        if ($load_recursive->{$field}) {
            # the inquiries that are not assigned to visits. those of a visit are counted when its values are loaded (Signup visit link)
            set_active_inquiry_count($item,get_inquirycount($item->{id},undef,undef,1,$restapi) || 0);
        }
    }
}

sub set_active_inquiry_count {
    my ($item,$count) = @_;
    $item->{_activeInquiryCount} = $count;
    $item->{_listentryInquiriesNa} = ((($item->{inquiryValueInputEnabled} and not $item->{status}->{lockdown}) and $item->{_activeInquiryCount} > 0) ? 0 : 1);
    $item->{_signupInquiriesNa} = ((($item->{inquiryValueInputEnabled} and not $item->{status}->{lockdown}) and $item->{signupInquiries} and $item->{_activeInquiryCount} > 0) ? 0 : 1);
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
