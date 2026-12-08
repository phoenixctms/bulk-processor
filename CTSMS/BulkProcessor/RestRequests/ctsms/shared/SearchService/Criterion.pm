package CTSMS::BulkProcessor::RestRequests::ctsms::shared::SearchService::Criterion;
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
use CTSMS::BulkProcessor::RestRequests::ctsms::shared::SearchService::Criteria qw();


require Exporter;
our @ISA = qw(Exporter CTSMS::BulkProcessor::RestItem);
our @EXPORT_OK = qw(
    get_items
    get_items_path
    parse_criterion_text

);



my $default_restapi = \&get_ctsms_restapi;
my $get_items_path_query = sub {
    my ($criteria_id) = @_;
    return 'search/' . $criteria_id . '/criterions/';
};

my $get_criterion_text_path_query = sub {
    my ($db_module) = @_;
    return 'search/' . CTSMS::BulkProcessor::RestRequests::ctsms::shared::SearchService::Criteria::get_module($db_module) . '/criteriontext';
};

my $fieldnames = [
    "booleanValue",
    "criteria",
    "dateValue",
    "floatValue",
    "id",
    "longValue",
    "position",
    "property",
    "restriction",
    "stringValue",
    "tie",
    "timeValue",
    "timestampValue",
];

sub new {

    my $class = shift;
    my $self = CTSMS::BulkProcessor::RestItem->new($class,$fieldnames);

    copy_row($self,shift,$fieldnames);

    return $self;

}

sub get_items {

    my ($criteria_id,$load_recursive,$restapi,$headers) = @_;
    my $api = _get_api($restapi,$default_restapi);
    return builditems_fromrows($api->get(&$get_items_path_query($criteria_id),$headers),$load_recursive,$restapi);

}

sub parse_criterion_text {

    # criterion text (here its JSON form) to CriterionInVO rows, with names
    # and name keys of entities resolved to ids by the server
    my ($db_module,$text,$restapi,$headers) = @_;
    my $api = _get_api($restapi,$default_restapi);
    return $api->post(&$get_criterion_text_path_query($db_module),$text,{
        %{$headers // {}},
        'Content-Type' => 'text/plain; charset=UTF-8',
    });

}

sub builditems_fromrows {

    my ($rows,$load_recursive,$restapi) = @_;

    my $item;

    if (defined $rows and ref $rows eq 'ARRAY') {
        my @items = ();
        foreach my $row (@$rows) {
            $item = __PACKAGE__->new($row);

            # transformations go here ...

            push @items,$item;
        }
        return \@items;
    } elsif (defined $rows and ref $rows eq 'HASH') {
        $item = __PACKAGE__->new($rows);
        return $item;
    }
    return undef;

}

sub get_items_path {

    my ($criteria_id) = @_;
    return &$get_items_path_query($criteria_id);

}

sub TO_JSON {

    my $self = shift;
    return { %{$self} };

}

1;
