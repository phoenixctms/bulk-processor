package CTSMS::BulkProcessor::Projects::ETL::Ecrf;
use strict;

## no critic

use Tie::IxHash;

use CTSMS::BulkProcessor::Projects::ETL::EcrfSettings qw(

    $skip_errors

    $ecrf_data_api_ecrffields_page_size
    $ecrf_data_api_probandlistentrytags_page_size


    %colname_abbreviation
    ecrf_data_include_ecrffield
    $col_per_selection_set_value

    $show_page_progress
    $listentrytag_map_mode

    get_proband_columns
    get_probandlistentry_columns
);
#$ecrf_data_listentrytags

use CTSMS::BulkProcessor::Logging qw (
    getlogger
    processing_info
    processing_debug
);
use CTSMS::BulkProcessor::LogError qw(
    rowprocessingwarn
    rowprocessingerror
    runerror
);

use CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::Ecrf qw();
use CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::EcrfField qw();
use CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::ProbandListEntryTag qw();

use CTSMS::BulkProcessor::Projects::ETL::StatExport qw(
    $sas_name_max_length
);

use CTSMS::BulkProcessor::Projects::ETL::Unit qw(
    get_unit_colname
    append_unit_columns
);

use CTSMS::BulkProcessor::Array qw(array_to_map itemcount);

require Exporter;
our @ISA = qw(Exporter);
our @EXPORT_OK = qw(
    get_ecrf_map
    get_horizontal_cols
    get_probandlistentrytag_map
    get_probandlistentrytag_col_map
    get_probandlistentrytag_colname
    get_section_blank
    get_fixed_colnames
);

my $max_colname_length_warn = 64;

sub get_fixed_colnames {
    # the columns of the proband and the proband list entry
    return ('proband_id',get_proband_columns(),get_probandlistentry_columns());
}

sub get_horizontal_cols {
    my ($context,$series_section_maxindex,$repeat_maxindex) = @_;
    my @columns = ();
    my $import = 0;
    $import = 1 if defined $series_section_maxindex;
    my $ecrf_map = $context->{ecrf_map};
    my @ecrfids = ();
    if (defined $context->{ecrf}) {
        push(@ecrfids,$context->{ecrf}->{id});
    } else {
        @ecrfids = keys %$ecrf_map;
    }
    foreach my $ecrfid (@ecrfids) {
        my @visits = ();
        if (defined $context->{visit}) {
            push(@visits,$context->{visit});
        } else {
            @visits = @{$ecrf_map->{$ecrfid}->{ecrf}->{visits} // []};
            push(@visits,{ id => undef, }) unless scalar @visits;
        }
        foreach my $visit (@visits) {
            # entries of a repeatable eCRF: the row's entry (import), all possible entries (import) or the existing ones:
            my @repeat_indexes = (undef);
            if ($ecrf_map->{$ecrfid}->{ecrf}->{repeatable}) {
                if (defined $context->{repeat_index}) {
                    @repeat_indexes = ($context->{repeat_index});
                } elsif ($import) {
                    @repeat_indexes = (0..($repeat_maxindex // 0));
                } else {
                    my $maxrepeatindex = CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::Ecrf::get_maxrepeatindex($ecrfid, $visit->{id});
                    $maxrepeatindex = 0 unless length($maxrepeatindex);
                    @repeat_indexes = (0..$maxrepeatindex);
                }
            }
            my %section_maxindex = (); # of all entries, loaded once per section
            foreach my $repeat_index (@repeat_indexes) {
                foreach my $section (keys %{$ecrf_map->{$ecrfid}->{sections}}) {
                    my $section_info = $ecrf_map->{$ecrfid}->{sections}->{$section};
                    my $maxindex = 0;
                    if ($section_info->{series}) {
                        if ($import) {
                            $maxindex = $series_section_maxindex;
                        } else {
                            unless (exists $section_maxindex{$section}) {
                                $section_maxindex{$section} = CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::Ecrf::get_getecrffieldvaluessectionmaxindex($ecrfid, $visit->{id}, $section);
                                $section_maxindex{$section} = 0 unless length($section_maxindex{$section});
                            }
                            $maxindex = $section_maxindex{$section};
                        }
                    }
                    foreach my $index (0..$maxindex) {
                        foreach my $ecrffield (@{$section_info->{fields}}) {
                            my @colnames = CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::EcrfField::get_colnames(
                                    ecrffield => $ecrffield,
                                    ecrf => (defined $context->{ecrf} ? undef : $ecrffield->{ecrf}),
                                    visit => ((defined $context->{visit} or not defined $visit->{id}) ? undef : $visit),
                                    repeat_index => (defined $context->{repeat_index} ? undef : $repeat_index),
                                    index => $index, col_per_selection_set_value => $col_per_selection_set_value, %colname_abbreviation,
                                );
                            my @selectionSetValues = @{$ecrffield->{field}->{selectionSetValues} // []};
                            #push(@selectionSetValues,undef) unless scalar @selectionSetValues;
                            for (my $i = 0; $i <= $#colnames; $i++) {
                                my $column = {
                                    ecrffield => $ecrffield,
                                    visit => (defined $visit->{id} ? $visit : undef),
                                    repeat_index => $repeat_index,
                                    colname => $colnames[$i],
                                    index => ($ecrffield->{series} ? $index : undef),
                                };
                                if ($col_per_selection_set_value and $ecrffield->{field}->is_select_many()) {
                                    $column->{colnames} = \@colnames;
                                    $column->{selection_set_value} = $selectionSetValues[$i];
                                }
                                push(@columns,$column);
                            }

                            #for (my $i = 0; $i < $#colnames; $i++) {
                            #    push(@columns,{
                            #        ecrffield => $ecrffield,
                            #        visit => (defined $visit->{id} ? $visit : undef),
                            #        index => $index,
                            #        colname => $colnames[$i],
                            #        selection_set_value => $selectionSetValues[$i],
                            #        colnames => \@colnames,
                            #    });
                            #}
                        }
                    }
                }
            }
        }
    }
    @columns = append_unit_columns(\@columns,sub { return shift->{ecrffield}->{field}; },$import,sub { _warn($context,shift); },
        [ get_fixed_colnames(),map { get_probandlistentrytag_colname($_); } @{_get_probandlistentrytags($context)} ]);

    my $max_colname_length = 0;
    my %dupe_map = ();
    foreach my $column (@columns) {
        my $colname = $column->{colname};
        my $length = length($colname);
        $max_colname_length = length($colname) if $length > $max_colname_length;
        my $dupe_colname_label;
        $dupe_colname_label = "duplicate column name: $colname ($dupe_map{$colname}->{ecrffield}->{uniqueName}, $column->{ecrffield}->{uniqueName})" if exists $dupe_map{$colname};
        if ($import) {
            _error($context,$dupe_colname_label) if exists $dupe_map{$colname};
        } else {
            if ($length > $max_colname_length_warn) {
                _warn($context,"$colname length: $length");
            } elsif ($length > $sas_name_max_length) {
                _warn($context,"$colname length: $length (SAS export: max. $sas_name_max_length, shortened there)");
            }
            _warn($context,$dupe_colname_label) if exists $dupe_map{$colname};
        }
        $dupe_map{$colname} = $column;
    }
    if ($import) {
        _info($context,'dictionary created for ' . (scalar @columns) . ' columns',1);
    } else {
        _info($context,(scalar @columns) . " columns, max column name length: $max_colname_length",0);
    }
    return \@columns;
}

sub get_ecrf_map {
    my ($context,$all) = @_;
    my %ecrf_map = ();
    tie(%ecrf_map, 'Tie::IxHash',
    );
    array_to_map(_get_ecrffields($context,$all),sub {
        my $item = shift;
        return $item->{ecrf}->{id};
    },undef,'group',\%ecrf_map);
    foreach my $ecrfid (keys %ecrf_map) {
        my %section_map = ();
        tie(%section_map, 'Tie::IxHash',
        );
        array_to_map($ecrf_map{$ecrfid},sub {
            my $item = shift;
            return $item->{section};
        },undef,'group',\%section_map);
        my $ecrf = undef;
        foreach my $section (keys %section_map) {
            my $series = $section_map{$section}->[0]->{series};
            $ecrf = $section_map{$section}->[0]->{ecrf} unless defined $ecrf;
            $section_map{$section} = {
                series => $series,
                fields => $section_map{$section},
            };
        }
        $ecrf_map{$ecrfid} = { ecrf => $ecrf, sections => \%section_map };
    }
    return \%ecrf_map;
}

sub _get_ecrffields {
    my ($context, $all) = @_;
    my $api_ecrffields_page = [];
    my $api_ecrffields_page_num = 0;
    my $api_ecrffields_page_total_count;
    my @ecrffields;
    while (1) {
        if ((scalar @$api_ecrffields_page) == 0) {
            my $p = { page_size => $ecrf_data_api_ecrffields_page_size , page_num => $api_ecrffields_page_num + 1, total_count => undef, total_count_expected => not defined $api_ecrffields_page_total_count };
            my $sf = {};

            my $first = $api_ecrffields_page_num * $ecrf_data_api_ecrffields_page_size;
            _info($context,"fetch eCRF fields page: " . $first . '-' . ($first + $ecrf_data_api_ecrffields_page_size) . ' of ' . (defined $api_ecrffields_page_total_count ? $api_ecrffields_page_total_count : '?'),not $show_page_progress);
            $api_ecrffields_page = CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::EcrfField::get_trial_list($context->{ecrf_data_trial}->{id}, undef,1, $p, $sf, { _selectionSetValueMap => 1 });
            $api_ecrffields_page_total_count = $p->{total_count} if defined $p->{total_count};
            $api_ecrffields_page_num += 1;
        }
        my $ecrffield = shift @$api_ecrffields_page;
        last unless $ecrffield;
        push(@ecrffields,$ecrffield) if ($all or ecrf_data_include_ecrffield($ecrffield));
    }
    return \@ecrffields;
}

sub _get_probandlistentrytags {
    my ($context,$all) = @_;
    my $api_listentrytags_page = [];
    my $api_listentrytags_page_num = 0;
    my $api_listentrytags_page_total_count;
    my @listentrytags;
    while (1) {
        if ((scalar @$api_listentrytags_page) == 0) {
            my $p = { page_size => $ecrf_data_api_probandlistentrytags_page_size , page_num => $api_listentrytags_page_num + 1, total_count => undef, total_count_expected => not defined $api_listentrytags_page_total_count };
            my $sf = { sort_by => 'position', sort_dir => 'asc', };

            my $first = $api_listentrytags_page_num * $ecrf_data_api_probandlistentrytags_page_size;
            _info($context,"fetch proband list attribute page: " . $first . '-' . ($first + $ecrf_data_api_probandlistentrytags_page_size) . ' of ' . (defined $api_listentrytags_page_total_count ? $api_listentrytags_page_total_count : '?'),not $show_page_progress);
            $api_listentrytags_page = CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::ProbandListEntryTag::get_trial_list($context->{ecrf_data_trial}->{id}, undef, $p, $sf, { _selectionSetValueMap => 1 });
            $api_listentrytags_page_total_count = $p->{total_count} if defined $p->{total_count};
            $api_listentrytags_page_num += 1;
        }
        my $listentrytag = shift @$api_listentrytags_page;
        last unless $listentrytag;
        push(@listentrytags,$listentrytag) if ($all or $listentrytag->{ecrfValue});
    }
    return \@listentrytags;
}

sub get_probandlistentrytag_colname {
    my $item = shift;
    my ($colname) = CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::ProbandListEntryTag::get_colnames(
        listentrytag => $item, col_per_selection_set_value => 0, %colname_abbreviation,
    );
    return $colname;
}

sub get_probandlistentrytag_col_map {
    # the columns of the proband list attributes: that of the value, followed by that of its unit, if there are units.
    # a column of the proband, proband list entry, another attribute or an eCRF field with the name of the unit column is left alone.
    my ($context) = @_;
    return $context->{listentrytag_col_map} if defined $context->{listentrytag_col_map};
    my $listentrytag_map = $context->{listentrytag_map};
    my %colnames = map { $_ => 1; } (get_fixed_colnames(),map { $_->{colname}; } @{$context->{columns} // []});
    my %col_map = ();
    tie(%col_map, 'Tie::IxHash',
    );
    foreach my $tag_col (keys %$listentrytag_map) {
        my $tag = $listentrytag_map->{$tag_col};
        $tag = $tag->[-1] if 'ARRAY' eq ref $tag;
        $col_map{$tag_col} = { tag => $tag, tag_col => $tag_col, };
        if ($tag->{field}->has_units()) {
            my $unit_colname = get_unit_colname($tag_col);
            next if exists $listentrytag_map->{$unit_colname};
            if (exists $colnames{$unit_colname}) {
                _warn($context,"no column for the unit of $tag_col, there is already a column $unit_colname");
                next;
            }
            $col_map{$unit_colname} = { tag => $tag, tag_col => $tag_col, unit => 1, };
        }
    }
    $context->{listentrytag_col_map} = \%col_map;
    return $context->{listentrytag_col_map};
}

sub get_probandlistentrytag_map {
    my ($context) = @_;

    my %listentrytag_map = ();
    tie(%listentrytag_map, 'Tie::IxHash',
    );

    my @tag_cols = ();
    array_to_map(_get_probandlistentrytags($context), sub { my $item = shift;
            my $colname = get_probandlistentrytag_colname($item);
            push(@tag_cols,$colname);
            return $colname;
        },undef,$listentrytag_map_mode,\%listentrytag_map);
    foreach my $tag_col (keys %listentrytag_map) {
        _warn($context,"multiple proband list attributes '$tag_col', using $listentrytag_map_mode",getlogger(__PACKAGE__)) if itemcount($tag_col,\@tag_cols) > 1;
        my $tag = $listentrytag_map{$tag_col};
        $tag = $tag->[-1] if 'ARRAY' eq ref $tag;
        _warn($context,"no column for the unit of $tag_col, there is a proband list attribute column " . get_unit_colname($tag_col))
            if ($tag->{field}->has_units() and exists $listentrytag_map{get_unit_colname($tag_col)});
    }

    return \%listentrytag_map;
}

sub get_section_blank {
    
    my ($context,$column) = @_;
    
    my $result = 1;
    
    my @colnames = map {
        CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::EcrfField::get_colnames(
            ecrffield => $_,
            ecrf => $_->{ecrf},
            visit => ((defined $context->{visit} or not defined $column->{visit}) ? undef : $column->{visit}),
            repeat_index => (defined $context->{repeat_index} ? undef : $column->{repeat_index}),
            index => $column->{index}, col_per_selection_set_value => $col_per_selection_set_value, %colname_abbreviation,
        );
    } @{$context->{ecrf_map}->{$column->{ecrffield}->{ecrf}->{id}}->{sections}->{$column->{ecrffield}->{section}}->{fields}};
    
    foreach my $colname (@colnames) {
        if (length($context->{record}->{$colname})) {
            $result = 0;
            last;
        }
    }
    
    return $result;
    
}

sub _warn_or_error {
    my ($context,$message) = @_;
    if ($skip_errors) {
        _warn($context,$message);
    } else {
        _error($context,$message);
    }
}

sub _error {

    my ($context,$message) = @_;
    $context->{error_count} = $context->{error_count} + 1;
    rowprocessingerror($context->{tid},$message,getlogger(__PACKAGE__));

}

sub _warn {

    my ($context,$message) = @_;
    $context->{warning_count} = $context->{warning_count} + 1;
    rowprocessingwarn($context->{tid},$message,getlogger(__PACKAGE__));

}

sub _info {

    my ($context,$message,$debug) = @_;
    if ($debug) {
        processing_debug($context->{tid},$message,getlogger(__PACKAGE__));
    } else {
        processing_info($context->{tid},$message,getlogger(__PACKAGE__));
    }
}

1;
