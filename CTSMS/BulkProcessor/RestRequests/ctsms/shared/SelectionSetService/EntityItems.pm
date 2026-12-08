package CTSMS::BulkProcessor::RestRequests::ctsms::shared::SelectionSetService::EntityItems;
use strict;

## no critic

use CTSMS::BulkProcessor::ConnectorPool qw(
    get_ctsms_restapi

);

use CTSMS::BulkProcessor::RestConnectors::CtsmsRestApi qw(_get_api);

require Exporter;
our @ISA = qw(Exporter);
our @EXPORT_OK = qw(
    get_all_items
    get_all_items_path
);

# all items of a reference entity such as CourseCategory or TrialStatusType,
# from the SelectionSetService getAll... method (getAllCourseCategories etc.);
# dies if there is no such method (e.g. for Trial or InputField)

my $default_restapi = \&get_ctsms_restapi;
my $get_all_items_path_query = sub {
    my ($entity_name) = @_;
    my $plural = $entity_name;
    $plural =~ s/y$/ie/;
    return 'selectionset/all' . lc($plural) . 's';
};

sub get_all_items {

    my ($entity_name,$restapi,$headers) = @_;
    my $api = _get_api($restapi,$default_restapi);
    return $api->get(&$get_all_items_path_query($entity_name),$headers);

}

sub get_all_items_path {

    my ($entity_name) = @_;
    return &$get_all_items_path_query($entity_name);

}

1;
