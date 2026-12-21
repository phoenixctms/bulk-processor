package CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::EcrfFieldValue;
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

use CTSMS::BulkProcessor::Utils qw(utf8bytes_to_string booltostring);
use CTSMS::BulkProcessor::Array qw(array_to_map);

use CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::ProbandListEntry qw();
use CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::EcrfField qw();
use CTSMS::BulkProcessor::RestRequests::ctsms::shared::InputFieldService::InputFieldSelectionSetValue qw();
use CTSMS::BulkProcessor::RestRequests::ctsms::shared::FileService::File qw();

use CTSMS::BulkProcessor::RestRequests::ctsms::shared::SelectionSetService::InputFieldType qw(
    $CHECKBOX
    $DATE
    $TIME
    $TIMESTAMP

    $INTEGER
    $FLOAT

    $FILE
);

require Exporter;
our @ISA = qw(Exporter CTSMS::BulkProcessor::RestItem);
our @EXPORT_OK = qw(
    get_item
    get_item_path

    clear

    get_file
    download_file
);

my $default_restapi = \&get_ctsms_restapi;
my $get_item_path_query = sub {
    my ($id) = @_;
    return 'ecrffieldvalue/' . $id;
};
my $get_file_path_query = sub {
    my ($id) = @_;
    return 'ecrffieldvalue/' . $id . '/file/head';
};
my $download_file_path_query = sub {
    my ($id) = @_;
    return 'ecrffieldvalue/' . $id . '/file';
};
my $get_clear_path_query = sub {
    my ($listentry_id, $ecrf_id, $visit_id, $section, $repeat_index) = @_;
    my %params = ();
    $params{visit_id} = $visit_id if defined $visit_id;
    $params{repeat_index} = $repeat_index if defined $repeat_index;
    $params{section} = $section if defined $section;
    return 'ecrfstatusentry/' . $listentry_id . '/' . $ecrf_id . '/ecrffieldvalues' . get_query_string(\%params);
};

my $fieldnames = [
    "booleanValue",
    "changeComment",
    "dateValue",
    "ecrfField",
    "fileValue",
    "floatValue",
    "id",
    "index",
    "inkValues",
    "lastFieldStatuses",
    "lastUnresolvedFieldStatusEntry",
    "listEntry",
    "longValue",
    "modifiedTimestamp",
    "modifiedUser",
    "reasonForChange",
    "repeatIndex",
    "selectionValues",
    "textValue",
    "timeValue",
    "timestampValue",
    "unit",
    "version",
    "visit",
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

sub clear {

    my ($listentry_id, $ecrf_id, $visit_id, $section, $restapi,$headers,$repeat_index) = @_;
    my $api = _get_api($restapi,$default_restapi);
    return builditems_fromrows($api->delete(&$get_clear_path_query($listentry_id, $ecrf_id, $visit_id, $section, $repeat_index),$headers));

}

sub get_file {

    my ($id,$load_recursive,$restapi,$headers) = @_;
    my $api = _get_api($restapi,$default_restapi);
    return CTSMS::BulkProcessor::RestRequests::ctsms::shared::FileService::File::builditems_fromrows($api->get(&$get_file_path_query($id),$headers),$load_recursive,$restapi);

}

sub download_file {

    my ($id,$restapi,$headers) = @_;
    my $api = _get_api($restapi,$default_restapi);
    return $api->get_file(&$download_file_path_query($id),$headers);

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

sub transformitem {
    my ($item,$load_recursive,$restapi) = @_;
    $item->{listEntry} = CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::ProbandListEntry::builditems_fromrows($item->{listEntry},$load_recursive,$restapi);
    $item->{ecrfField} = CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::EcrfField::builditems_fromrows($item->{ecrfField},$load_recursive,$restapi);
    #$item->{visit} = ...
    $item->{inkValues} = utf8bytes_to_string($item->{inkValues});
    $item->{fileValue} = CTSMS::BulkProcessor::RestRequests::ctsms::shared::FileService::File::builditems_fromrows($item->{fileValue},$load_recursive,$restapi);
    $item->{selectionValues} = CTSMS::BulkProcessor::RestRequests::ctsms::shared::InputFieldService::InputFieldSelectionSetValue::builditems_fromrows($item->{selectionValues},$load_recursive,$restapi);
    if ($load_recursive) {
        $load_recursive = {} unless ref $load_recursive;
        my $field = "_selectionValueMap";
        if ($load_recursive->{$field}) {
            ($item->{$field}, my $ids, my $items) = array_to_map($item->{selectionValues},sub { my $item = shift; return $item->{id}; },undef,'last');
        }
        $field = "_value";
        if ($load_recursive->{$field}) {
            $item->{$field} = _get_item_value($item);
        }
    }

}

sub created {
    my $item = shift;
    return ($item->{id} ? 1 : 0);
}

sub _get_item_value {
    my $item = shift;
    my $fieldtype = $item->{ecrfField}->{field}->{fieldType}->{nameL10nKey};
    return undef unless $item->created;
    if ($CHECKBOX eq $fieldtype) {
        return booltostring($item->{booleanValue});
    } elsif ($DATE eq $fieldtype) {
        return ($item->{dateValue} // '');
    } elsif ($TIME eq $fieldtype) {
        return ($item->{timeValue} // '');
    } elsif ($TIMESTAMP eq $fieldtype) {
        return ($item->{timestampValue} // '');
    } elsif ($FLOAT eq $fieldtype) {
        return ($item->{floatValue} // '');
    } elsif ($INTEGER eq $fieldtype) {
        return ($item->{longValue} // '');
    } elsif ($FILE eq $fieldtype) {
        # "<file name> (<md5>)" of the stored file
        return (defined $item->{fileValue} ? ($item->{fileValue}->{fileName} // '') . ' (' . ($item->{fileValue}->{md5} // '') . ')' : '');
    } elsif ($item->{ecrfField}->{field}->is_text()) {
        return ($item->{textValue} // '');
    } elsif ($item->{ecrfField}->{field}->is_select()) {
        return join(',', map { local $_ = $_; $_->{value}; } @{$item->{selectionValues}}) if defined $item->{selectionValues};
    }
    return undef;
}

sub get_item_path {

    my ($id) = @_;
    return &$get_item_path_query($id);

}


1;
