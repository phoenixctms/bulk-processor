package CTSMS::BulkProcessor::Projects::ETL::InquiryExport;
use strict;

## no critic

use utf8;

use Tie::IxHash;

use CTSMS::BulkProcessor::Globals qw(
    $system_name
    $system_version
    $system_instance_label
    $local_fqdn

    $ctsmsrestapi_username
    $ctsmsrestapi_password
);

use CTSMS::BulkProcessor::Projects::ETL::InquirySettings qw(
    $output_path

    $active
    $active_signup

    $inquiry_trial_id

    $inquiry_data_api_probands_page_size
    $inquiry_data_api_inquiries_page_size
    $inquiry_data_api_values_page_size

    %colname_abbreviation
    inquiry_data_include_inquiry
    $col_per_selection_set_value
    $selection_set_value_separator

    $skip_errors
    $timezone
    
    $show_page_progress

    get_proband_columns
    update_job

    $inquiry_proband_date_of_birth_column_name
);

use CTSMS::BulkProcessor::Projects::ETL::InquiryExporter::Settings qw(

    $inquiry_data_truncate_table
    $inquiry_data_ignore_duplicates

    $inquiry_data_export_upload_folder
    $inquiry_data_export_sqlite_filename
    $inquiry_data_export_horizontal_csv_filename
    $inquiry_data_export_sav_filename
    $inquiry_data_export_sas_filename
    $inquiry_data_export_xls_filename
    $inquiry_data_export_xlsx

    $inquiry_data_export_pdfs_filename

    $inquiry_data_export_files_filename
    $inquiry_data_export_files_zip

    $inquiry_data_row_block
    
    $publish_public_file
);

use CTSMS::BulkProcessor::Projects::ETL::Job qw(
    update_job
);

use CTSMS::BulkProcessor::Projects::ETL::Inquiry qw(
    get_horizontal_cols
    get_category_map
    get_inquiry_views
);

use CTSMS::BulkProcessor::Projects::ETL::ProbandCriteria qw(
    proband_criteria_active
    search_proband_page
);

use CTSMS::BulkProcessor::Logging qw (
    getlogger
    processing_info
    processing_debug
);
use CTSMS::BulkProcessor::LogError qw(
    rowprocessingwarn
    rowprocessingerror
);

use CTSMS::BulkProcessor::SqlConnectors::SQLiteDB qw();
use CTSMS::BulkProcessor::SqlConnectors::CSVDB qw();

use CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::Trial qw();
use CTSMS::BulkProcessor::RestRequests::ctsms::proband::ProbandService::Proband qw();
use CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::Inquiry qw();
use CTSMS::BulkProcessor::RestRequests::ctsms::proband::ProbandService::InquiryValues qw();
use CTSMS::BulkProcessor::RestRequests::ctsms::proband::ProbandService::InquiryValue qw();

use CTSMS::BulkProcessor::RestRequests::ctsms::shared::FileService::File qw();

use CTSMS::BulkProcessor::RestRequests::ctsms::shared::JobService::Job qw(
    $PROCESSING_JOB_STATUS
    $FAILED_JOB_STATUS
    $OK_JOB_STATUS
);

use CTSMS::BulkProcessor::Projects::ETL::InquiryConnectorPool qw(
    get_sqlite_db
    get_csv_db
    destroy_all_dbs
);

use CTSMS::BulkProcessor::Projects::ETL::Dao::InquiryDataVertical qw();
use CTSMS::BulkProcessor::Projects::ETL::Dao::InquiryDataHorizontal qw();

use CTSMS::BulkProcessor::Projects::ETL::ExcelExport qw();
use CTSMS::BulkProcessor::Projects::ETL::StatExport qw(
    get_field_column
    get_fixed_column
    write_dictionary
    read_dictionary
    write_sav
    write_sas
);
use CTSMS::BulkProcessor::Projects::ETL::ExportFiles qw(
    get_export_file_value
    publish_export_files
);

use CTSMS::BulkProcessor::Projects::ETL::Unit qw(
    get_unit_value
);

use CTSMS::BulkProcessor::Array qw(array_to_map);

use CTSMS::BulkProcessor::Utils qw(booltostring timestampdigits zerofill);

require Exporter;
our @ISA = qw(Exporter);
our @EXPORT_OK = qw(
    export_inquiry_data_vertical
    export_inquiry_data_horizontal

    publish_inquiry_data_sqlite
    publish_inquiry_data_horizontal_csv
    publish_inquiry_data_sav
    publish_inquiry_data_sas
    publish_inquiry_data_xls
    publish_inquiry_data_pdfs
    publish_inquiry_data_files
);

my $pdfextension = '.pdf';
my $pdfmimetype = 'application/pdf';

sub publish_inquiry_data_pdfs {

    my ($upload_files) = @_;
    my $context = { upload_files => $upload_files, };
    my $result = _init_inquiry_data_pdfs_context($context);

    $result = _export_items($context) if $result;

    return ($result,$context->{warning_count},$context->{uploads});

}

sub publish_inquiry_data_files {

    my ($upload_files) = @_;
    return publish_export_files(
        output_path => $output_path,
        upload_files => $upload_files,
        zip => $inquiry_data_export_files_zip,
        zip_filename => $inquiry_data_export_files_filename,
        subfolder => 'Files/',
        get_file_in_code => \&_get_file_in,
    );

}

sub publish_inquiry_data_sqlite {

    my ($upload_files) = @_;
    my $db = &get_sqlite_db();
    my $dbfilename = $db->{dbfilename};
    destroy_all_dbs();

    my $filename = sprintf($inquiry_data_export_sqlite_filename,timestampdigits(), $CTSMS::BulkProcessor::SqlConnectors::SQLiteDB::dbextension);

    return (($upload_files ? CTSMS::BulkProcessor::RestRequests::ctsms::shared::FileService::File::upload(_get_file_in($filename,'SQLite/'),
        $dbfilename,$filename,$CTSMS::BulkProcessor::SqlConnectors::SQLiteDB::mimetype) : undef),
        $dbfilename,$filename,$CTSMS::BulkProcessor::SqlConnectors::SQLiteDB::mimetype);

}

sub publish_inquiry_data_horizontal_csv {

    my ($upload_files) = @_;
    my $db = &get_csv_db();
    my $tablefilename = $db->_gettablefilename(CTSMS::BulkProcessor::Projects::ETL::Dao::InquiryDataHorizontal::gettablename());
    destroy_all_dbs();

    my $filename = sprintf($inquiry_data_export_horizontal_csv_filename,timestampdigits(), $CTSMS::BulkProcessor::SqlConnectors::CSVDB::csvextension);

    return (($upload_files ? CTSMS::BulkProcessor::RestRequests::ctsms::shared::FileService::File::upload(_get_file_in($filename,'CSV/'),
        $tablefilename,$filename,$CTSMS::BulkProcessor::SqlConnectors::CSVDB::mimetype) : undef),
        $tablefilename,$filename,$CTSMS::BulkProcessor::SqlConnectors::CSVDB::mimetype);

}

sub publish_inquiry_data_sav {

    my ($upload_files) = @_;
    my $filename = sprintf($inquiry_data_export_sav_filename,timestampdigits(), $CTSMS::BulkProcessor::Projects::ETL::StatExport::savextension);
    my $outputfile = $output_path . $filename;
    my ($columns,$title) = read_dictionary(_get_stat_dictionary_filename());
    my $result = write_sav($outputfile,'CTSMS::BulkProcessor::Projects::ETL::Dao::InquiryDataHorizontal',$columns,$title);
    destroy_all_dbs();

    return (($upload_files ? CTSMS::BulkProcessor::RestRequests::ctsms::shared::FileService::File::upload(_get_file_in($filename,'SPSS/'),
        $outputfile,$filename,$CTSMS::BulkProcessor::Projects::ETL::StatExport::savmimetype) : undef),
        $outputfile,$filename,$CTSMS::BulkProcessor::Projects::ETL::StatExport::savmimetype) if $result;
    return undef;

}

sub publish_inquiry_data_sas {

    my ($upload_files) = @_;
    my $filename = sprintf($inquiry_data_export_sas_filename,timestampdigits(), $CTSMS::BulkProcessor::Projects::ETL::StatExport::sasextension);
    my $outputfile = $output_path . $filename;
    my ($columns,$title) = read_dictionary(_get_stat_dictionary_filename());
    my $result = write_sas($outputfile,'CTSMS::BulkProcessor::Projects::ETL::Dao::InquiryDataHorizontal',$columns,'inquiry_data',$title);
    destroy_all_dbs();

    return (($upload_files ? CTSMS::BulkProcessor::RestRequests::ctsms::shared::FileService::File::upload(_get_file_in($filename,'SAS/'),
        $outputfile,$filename,$CTSMS::BulkProcessor::Projects::ETL::StatExport::sasmimetype) : undef),
        $outputfile,$filename,$CTSMS::BulkProcessor::Projects::ETL::StatExport::sasmimetype) if $result;
    return undef;

}

sub _get_stat_dictionary_filename {
    return $output_path . 'inquiry_data_horizontal_dictionary.json';
}

sub _get_stat_title {
    my $item = shift;
    foreach my $title ($item->{title}, $item->{field}->{title}, $item->{field}->{name}) {
        return $title if (defined $title and length($title));
    }
    return undef;
}

sub _write_stat_dictionary {
    # types, labels and selection codes of the horizontal columns, for the SPSS/SAS output
    my ($context) = @_;
    my @columns = ();
    push(@columns,get_fixed_column('proband_id','integer','proband ID'));
    my $date_of_birth_colname = lc($inquiry_proband_date_of_birth_column_name // '');
    foreach my $colname (get_proband_columns()) {
        push(@columns,get_fixed_column($colname,((length($date_of_birth_colname) and $colname eq $date_of_birth_colname) ? 'date' : 'string')));
    }
    foreach my $column (@{$context->{columns}}) {
        my $inquiry = $column->{inquiry};
        my @label_context = ();
        push(@label_context,$inquiry->{category});
        push(@label_context,'visit ' . $column->{visit}->{token}) if defined $column->{visit};
        push(@columns,get_field_column(
            colname => $column->{colname},
            field => $inquiry->{field},
            title => _get_stat_title($inquiry),
            context => \@label_context,
            selection_set_value => $column->{selection_set_value},
            unit => $column->{unit},
        ));
    }
    return write_dictionary(_get_stat_dictionary_filename(),\@columns,
        join(' ',grep { defined $_ and length($_); } ($context->{inquiry_trial}->{name}, 'inquiry data')));
}

sub publish_inquiry_data_xls {

    my ($upload_files) = @_;
    my @modules = ();
    push(@modules,'CTSMS::BulkProcessor::Projects::ETL::Dao::InquiryDataHorizontal');
    push(@modules,'CTSMS::BulkProcessor::Projects::ETL::Dao::InquiryDataVertical');
    my $filename = sprintf($inquiry_data_export_xls_filename,timestampdigits(), ($inquiry_data_export_xlsx ? $CTSMS::BulkProcessor::Projects::ETL::ExcelExport::xlsxextension : $CTSMS::BulkProcessor::Projects::ETL::ExcelExport::xlsextension));
    my $outputfile = $output_path . $filename;

    my $result = CTSMS::BulkProcessor::Projects::ETL::ExcelExport::write_workbook($outputfile,$inquiry_data_export_xlsx,@modules);
    destroy_all_dbs();

    return (($upload_files ? CTSMS::BulkProcessor::RestRequests::ctsms::shared::FileService::File::upload(_get_file_in($filename,'Excel/'),
        $outputfile,$filename,($inquiry_data_export_xlsx ? $CTSMS::BulkProcessor::Projects::ETL::ExcelExport::xlsxmimetype : $CTSMS::BulkProcessor::Projects::ETL::ExcelExport::xlsmimetype)) : undef),
        $outputfile,$filename,($inquiry_data_export_xlsx ? $CTSMS::BulkProcessor::Projects::ETL::ExcelExport::xlsxmimetype : $CTSMS::BulkProcessor::Projects::ETL::ExcelExport::xlsmimetype)) if $result;
    return undef;

}

sub _get_file_in {
    my ($title,$subfolder) = @_;
    $subfolder //= '';
    return {
        "active" => \0,
        "publicFile" => ($publish_public_file ? \1 : \0),
        "comment" => $system_name . ' ' . $system_version . ' (' . $system_instance_label . ') [' . $local_fqdn . ']',
        "trialId" => $inquiry_trial_id,
        "module" => $CTSMS::BulkProcessor::RestRequests::ctsms::shared::FileService::File::TRIAL_FILE_MODULE,
        "logicalPath" => $inquiry_data_export_upload_folder  . $subfolder,
        "title" => $title,
    };
}

sub export_inquiry_data_vertical {

    my $context = {};
    my $result = _init_inquiry_data_vertical_context($context);

    # create tables:
    $result = CTSMS::BulkProcessor::Projects::ETL::Dao::InquiryDataVertical::create_table($inquiry_data_truncate_table,$context->{inquirymaxselectionsetvaluecount}) if $result;

    $result = _export_items($context) if $result;
    undef $context->{db};
    destroy_all_dbs();
    return ($result,$context->{warning_count});

}

sub _export_items {
    my ($context) = @_;
    my $result = 1;

    my @rows = ();
    while (my $item = &{$context->{api_get_items_code}}($context)) {

        my $row = &{$context->{item_to_row_code}}($context,$item);
        push(@rows,$row) if defined $row;
        if ((scalar @rows) >= $context->{items_row_block}) {
            update_job($PROCESSING_JOB_STATUS,$context->{api_probands_page_num} * $inquiry_data_api_probands_page_size,$context->{api_probands_page_total_count});
            $result &= &{$context->{export_code}}($context,\@rows);
            @rows = ();
        }

    }

    $result &= &{$context->{export_code}}($context,\@rows);

    return $result;
}

sub _init_inquiry_data_vertical_context {
    my ($context) = @_;

    my $result = 1;
    $context->{inquiry_trial} = CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::Trial::get_item($inquiry_trial_id);

    $context->{inquirymaxselectionsetvaluecount} = CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::Trial::get_inquirymaxselectionsetvaluecount($context->{inquiry_trial}->{id});
    $context->{inquiry_views} = get_inquiry_views($context);
    _info($context,"max number of selection set values: $context->{inquirymaxselectionsetvaluecount}",0);

    $context->{error_count} = 0;
    $context->{warning_count} = 0;
    $context->{db} = &get_sqlite_db();

    $context->{api_probands_page} = [];
    $context->{api_probands_page_num} = 0;
    $context->{api_probands_page_total_count} = undef;

    $context->{api_values_page} = [];
    $context->{api_values_page_num} = 0;
    $context->{api_values_page_total_count} = undef;

    $context->{proband} = undef;

    $context->{items_row_block} = $inquiry_data_row_block;
    $context->{item_to_row_code} = \&_inquiry_data_vertical_items_to_row;
    $context->{export_code} = \&_insert_inquiry_data_vertical_rows;
    $context->{api_get_items_code} = sub {
        my ($context) = @_;

NEXT_PROBAND:
        if (not defined $context->{api_probands_page_total_count} or ($context->{api_probands_page_num} * $inquiry_data_api_probands_page_size < $context->{api_probands_page_total_count} and (scalar @{$context->{api_probands_page}}) == 0)) {
            _fetch_probands_page($context);
        }
        if (not defined $context->{proband}) {
            $context->{proband} = shift @{$context->{api_probands_page}};
            if (defined $context->{proband}) {
                # the values without visit, then those of each visit:
                $context->{views} = [ @{$context->{inquiry_views}} ];
                $context->{visit_id} = shift @{$context->{views}};
                $context->{api_values_page_total_count} = undef;
                $context->{api_values_page_num} = 0; #roll over
             } else {
                return undef;
            }
        }

NEXT_VIEW:
        if (not defined $context->{api_values_page_total_count} or ($context->{api_values_page_num} * $inquiry_data_api_values_page_size < $context->{api_values_page_total_count} and (scalar @{$context->{api_values_page}}) == 0)) {
            my $p = { page_size => $inquiry_data_api_values_page_size , page_num => $context->{api_values_page_num} + 1, total_count => undef, total_count_expected => not defined $context->{api_values_page_total_count} };
            my $sf = {}; #sorted by default

            my $first = $context->{api_values_page_num} * $inquiry_data_api_values_page_size;
            _info($context,"fetch inquiry values page: " . $first . '-' . ($first + $inquiry_data_api_values_page_size) . ' of ' . (defined $context->{api_values_page_total_count} ? $context->{api_values_page_total_count} : '?'),not $show_page_progress);
            eval {
                $context->{api_values_page} = CTSMS::BulkProcessor::RestRequests::ctsms::proband::ProbandService::InquiryValues::get_inquiryvalues($context->{proband}->{id},$context->{inquiry_trial}->{id},$active,$active_signup,1,0,$timezone,$p, $sf, { _value => 1, _selectionValueMap => 1 }, undef, undef, $context->{visit_id})->{rows};
            };
            if ($@) {
                $context->{api_values_page} = [];
            }
            $context->{api_values_page_total_count} = $p->{total_count} if defined $p->{total_count};
            $context->{api_values_page_num} += 1;
        }
        my $value = shift @{$context->{api_values_page}};
        if (defined $value) {
            return $value;
        } elsif ((scalar @{$context->{views}}) > 0) {
            $context->{visit_id} = shift @{$context->{views}};
            $context->{api_values_page_total_count} = undef;
            $context->{api_values_page_num} = 0; #roll over
            goto NEXT_VIEW;
        } else {
            $context->{proband} = undef;
            goto NEXT_PROBAND;
        }

    };
    return $result;
}

sub _inquiry_data_vertical_items_to_row {
    my ($context,$item) = @_;
    return undef unless inquiry_data_include_inquiry($item->{inquiry});
    my @row = ();
    push(@row,$item->{proband}->{id});
    push(@row,get_proband_columns($item->{proband}));

    push(@row,$item->{inquiry}->{category});
    push(@row,$item->{inquiry}->{id});
    push(@row, defined $item->{inquiry}->{position} ? zerofill($item->{inquiry}->{position},$colname_abbreviation{inquiry_position_digits}) : undef);
    push(@row,$item->{inquiry}->{ref});
    push(@row,$item->{inquiry}->{titleL10nKey});
    push(@row,$item->{inquiry}->{externalId});
    push(@row,$item->{inquiry}->{field}->{nameL10nKey});
    push(@row,$item->{inquiry}->{field}->{titleL10nKey});
    push(@row,$item->{inquiry}->{field}->{externalId});
    push(@row,$item->{inquiry}->{field}->{id});
    push(@row,$item->{inquiry}->{field}->{fieldType}->{nameL10nKey});
    push(@row,join($selection_set_value_separator,map { local $_ = $_; $_->{name}; } @{$item->{inquiry}->{field}->{selectionSetValues}}));
    push(@row,join($selection_set_value_separator,map { local $_ = $_; $_->{value}; } @{$item->{inquiry}->{field}->{selectionSetValues}}));    
    push(@row,booltostring($item->{inquiry}->{optional}));
    push(@row,$item->{visit} ? $item->{visit}->{token} : ''); # not null, as it is part of the key

    push(@row,join(',',CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::Inquiry::get_colnames(
        inquiry => $item->{inquiry},
        visit => $item->{visit},

        col_per_selection_set_value => $col_per_selection_set_value,
        %colname_abbreviation,
    )));

    push(@row,$item->{version});
    push(@row,$item->{modifiedUser}->{userName});
    push(@row,$item->{modifiedTimestamp});
    if ($item->{inquiry}->{field}->is_select()) {
        push(@row,join($selection_set_value_separator,map { local $_ = $_; $_->{value}; } @{$item->{selectionValues}}));
    } elsif ($item->{inquiry}->{field}->is_file()) {
        push(@row,_get_inquiryvalue_file_value($item,$item->{proband}->{id}));
    } else {
        push(@row,$item->{_value});
    }
    push(@row,booltostring($item->{booleanValue}));
    push(@row,$item->{textValue});
    push(@row,$item->{longValue});
    push(@row,$item->{floatValue});
    push(@row,$item->{dateValue} // $item->{timeValue} // $item->{timestampValue});
    push(@row,get_unit_value($item));

    my @selectionSetValues = @{$item->{inquiry}->{field}->{selectionSetValues} // []};
    foreach my $selectionSetValue (@selectionSetValues) {
        if (exists $item->{_selectionValueMap}->{$selectionSetValue->{id}}) {
            push(@row,$item->{_selectionValueMap}->{$selectionSetValue->{id}}->{value});
        } else {
            push(@row,undef);
        }
    }
    for (my $i = scalar @selectionSetValues; $i < $context->{inquirymaxselectionsetvaluecount}; $i++) {
        push(@row,undef);
    }

    return \@row;
}

sub _insert_inquiry_data_vertical_rows {
    my ($context,$inquiry_data_rows) = @_;
    my $result = 1;
    if ((scalar @$inquiry_data_rows) > 0) {
        eval {
            $context->{db}->db_do_begin(CTSMS::BulkProcessor::Projects::ETL::Dao::InquiryDataVertical::getinsertstatement($inquiry_data_ignore_duplicates));
            $context->{db}->db_do_rowblock($inquiry_data_rows);
            $context->{db}->db_finish();
        };
        my $err = $@;
        if ($err) {
            eval {
                $context->{db}->db_finish(1);
            };
            _warn_or_error($context,$err);
            $result = 0;
        } else {
            _info($context,(scalar @$inquiry_data_rows) . " row(s) exported");
        }
    }
    return $result;
}

sub export_inquiry_data_horizontal {

    my $context = {};
    my $result = _init_inquiry_data_horizontal_context($context);

    # create tables:
    $result = CTSMS::BulkProcessor::Projects::ETL::Dao::InquiryDataHorizontal::create_table(proband_criteria_active() ? 1 : $inquiry_data_truncate_table,
        [ map { $_->{colname}; } @{$context->{columns}} ]) if $result;
    $result = _write_stat_dictionary($context) if $result;

    $result = _export_items($context) if $result;
    undef $context->{db};
    destroy_all_dbs();
    return ($result,$context->{warning_count});

}

sub _init_inquiry_data_pdfs_context {
    my ($context) = @_;

    my $result = 1;
    $context->{inquiry_trial} = CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::Trial::get_item($inquiry_trial_id);

    $context->{error_count} = 0;
    $context->{warning_count} = 0;

    $context->{api_probands_page} = [];
    $context->{api_probands_page_num} = 0;
    $context->{api_probands_page_total_count} = undef;

    $context->{timestamp_digits} = timestampdigits();
    $context->{uploads} = [];
    $context->{items_row_block} = 1;
    $context->{item_to_row_code} = sub {
        my ($context,$lwp_response) = @_;
        _info($context,'proband ' . $context->{proband}->alias() . ' inquiry form pdf rendered');
        return $lwp_response;
    };
    $context->{export_code} = sub {
        my ($context,$lwp_response) = @_;
        $lwp_response = $lwp_response->[0] if $lwp_response;

        if ($lwp_response and defined $lwp_response->content_ref) {
            my $filename = sprintf($inquiry_data_export_pdfs_filename,$context->{proband}->{id},$context->{timestamp_digits}, $pdfextension);

            my $out;
            $out = CTSMS::BulkProcessor::RestRequests::ctsms::shared::FileService::File::upload(_get_file_in($filename,'PDF/' . $context->{timestamp_digits} . '/'), #'PDF/' . $context->{proband}->{id} . '/'
                $lwp_response->content_ref,$filename,$pdfmimetype) if $context->{upload_files};
            if ($out) {
                push(@{$context->{uploads}}, [ $out,undef,$filename,$pdfmimetype ] );
                return 1;
            } else {
                return not $context->{upload_files};
            }
        }
        return 0;
    };
    $context->{api_get_items_code} = sub {
        my ($context) = @_;

        if ((scalar @{$context->{api_probands_page}}) == 0) {
            _fetch_probands_page($context);
        }
        $context->{proband} = shift @{$context->{api_probands_page}};
        if (defined $context->{proband}) {
            return CTSMS::BulkProcessor::RestRequests::ctsms::proband::ProbandService::InquiryValues::render_inquiries(
                $context->{proband}->{id},
                $context->{inquiry_trial}->{id},
                $active,
                $active_signup,
                0,

            );
        }
        return undef;

    };
    return $result;
}

sub _init_inquiry_data_horizontal_context {
    my ($context) = @_;

    my $result = 1;
    $context->{inquiry_trial} = CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::Trial::get_item($inquiry_trial_id);

    $context->{category_map} = get_category_map($context);
    $context->{columns} = get_horizontal_cols($context);
    $context->{inquiry_views} = get_inquiry_views($context);

    $context->{error_count} = 0;
    $context->{warning_count} = 0;
    $context->{db} = &get_csv_db();

    $context->{api_probands_page} = [];
    $context->{api_probands_page_num} = 0;
    $context->{api_probands_page_total_count} = undef;

    $context->{items_row_block} = 1;
    $context->{item_to_row_code} = \&_inquiry_data_horizontal_items_to_row;
    $context->{export_code} = \&_insert_inquiry_data_horizontal_rows;
    $context->{api_get_items_code} = sub {
        my ($context) = @_;

        if ((scalar @{$context->{api_probands_page}}) == 0) {
            _fetch_probands_page($context);
        }
        $context->{proband} = shift @{$context->{api_probands_page}};
        if (defined $context->{proband}) {
            return _get_inquiryvalues($context);
        }
        return undef;

    };
    return $result;
}

sub _inquiry_data_horizontal_items_to_row {
    my ($context,$items) = @_;

    my @row = ();
    push(@row,$context->{proband}->{id});
    push(@row,get_proband_columns($context->{proband}));

    my %value_map = ();
    my %unit_map = ();
    foreach my $item (@$items) {
        if ($item->{inquiry}->{field}->is_select()) {
            if ($col_per_selection_set_value && $item->{inquiry}->{field}->is_select_many()) {
                foreach my $colname (CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::Inquiry::get_colnames(
                        inquiry => $item->{inquiry},
                        visit => $item->{visit},
                        selectionValues => $item->{selectionValues},
                        col_per_selection_set_value => 1,
                        %colname_abbreviation,)) {
                    $value_map{$colname} = booltostring(1);
                }
                foreach my $colname (CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::Inquiry::get_colnames(
                        inquiry => $item->{inquiry},
                        visit => $item->{visit},
                        col_per_selection_set_value => 1,
                        %colname_abbreviation,)) {
                    $value_map{$colname} = booltostring(0) if not exists $value_map{$colname};
                }
            } else {
                my ($colname) = CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::Inquiry::get_colnames(
                    inquiry => $item->{inquiry},
                    visit => $item->{visit},
                    selectionValues => $item->{selectionValues},
                    col_per_selection_set_value => 0,
                    %colname_abbreviation,);
                $value_map{$colname} = join($selection_set_value_separator,map { local $_ = $_; $_->{value}; } @{$item->{selectionValues}});
            }
        } else {
            my ($colname) = CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::Inquiry::get_colnames(
                inquiry => $item->{inquiry}, visit => $item->{visit}, %colname_abbreviation,);
            $value_map{$colname} = ($item->{inquiry}->{field}->is_file() ? _get_inquiryvalue_file_value($item,$context->{proband}->{id},$colname) : $item->{_value});
            $unit_map{$colname} = get_unit_value($item);
        }
    }

    foreach my $column (@{$context->{columns}}) {
        push(@row,($column->{unit} ? $unit_map{$column->{value_colname}} : $value_map{$column->{colname}}));
    }

    return \@row;
}

sub _insert_inquiry_data_horizontal_rows {
    my ($context,$inquiry_data_rows) = @_;
    my $result = 1;
    if ((scalar @$inquiry_data_rows) > 0) {
        eval {
            $context->{db}->db_do_begin(CTSMS::BulkProcessor::Projects::ETL::Dao::InquiryDataHorizontal::getinsertstatement($inquiry_data_ignore_duplicates));
            $context->{db}->db_do_rowblock($inquiry_data_rows);
            $context->{db}->db_finish();
        };
        my $err = $@;
        if ($err) {
            eval {
                $context->{db}->db_finish(1);
            };
            _warn_or_error($context,$err);
            $result = 0;
        } else {
            _info($context,(scalar @$inquiry_data_rows) . " row(s) exported");
        }
    }
    return $result;
}

sub _get_inquiryvalues {
    my ($context) = @_;
    my @values;

    # the values without visit, then those of each visit:
    foreach my $visit_id (@{$context->{inquiry_views} // [ undef ]}) {

    my $api_values_page = [];
    my $api_values_page_num = 0;
    my $api_values_page_total_count;

    while (1) {
        if ((scalar @$api_values_page) == 0) {
            my $p = { page_size => $inquiry_data_api_values_page_size , page_num => $api_values_page_num + 1, total_count => undef, total_count_expected => not defined $api_values_page_total_count };
            my $sf = {}; #sorted by default

            my $first = $api_values_page_num * $inquiry_data_api_values_page_size;
            _info($context,"fetch inquiry values page: " . $first . '-' . ($first + $inquiry_data_api_values_page_size) . ' of ' . (defined $api_values_page_total_count ? $api_values_page_total_count : '?'),not $show_page_progress);
            eval {
                $api_values_page = CTSMS::BulkProcessor::RestRequests::ctsms::proband::ProbandService::InquiryValues::get_inquiryvalues($context->{proband}->{id},$context->{inquiry_trial}->{id},$active,$active_signup, 1, 0,$timezone,$p, $sf, { _value => 1, _selectionValueMap => 1 }, undef, undef, $visit_id)->{rows};
            };
            if ($@) {
               $api_values_page = [];
            }
            $api_values_page_total_count = $p->{total_count} if defined $p->{total_count};
            $api_values_page_num += 1;
        }
        my $value = shift @$api_values_page;
        last unless $value;
        push(@values,$value);
    }

    }

    return \@values;
}

sub _get_inquiryvalue_file_value {
    my ($item,$proband_id,$colname) = @_;
    ($colname) = CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::Inquiry::get_colnames(
        inquiry => $item->{inquiry}, visit => $item->{visit}, %colname_abbreviation,) unless defined $colname;
    return get_export_file_value($item,'inquiryvalue',$proband_id,$colname,
        \&CTSMS::BulkProcessor::RestRequests::ctsms::proband::ProbandService::InquiryValue::download_file);
}

sub _fetch_probands_page {
    my ($context) = @_;
    my $p = { page_size => $inquiry_data_api_probands_page_size, page_num => $context->{api_probands_page_num} + 1, total_count => undef, total_count_expected => not defined $context->{api_probands_page_total_count} };
    my $first = $context->{api_probands_page_num} * $inquiry_data_api_probands_page_size;
        _info($context,"fetch probands page: " . $first . '-' . ($first + $inquiry_data_api_probands_page_size) . ' of ' . (defined $context->{api_probands_page_total_count} ? $context->{api_probands_page_total_count} : '?'),not $show_page_progress);
    if (proband_criteria_active()) {
        my $sf = { sort_by => 'id', sort_dir => 'asc', };
        my $page = search_proband_page($p, $sf);
        $context->{api_probands_page} = ('ARRAY' eq ref $page) ? $page : [];
    } else {
        my $sf = { sort_by => 'id', sort_dir => 'asc',
                   'deferredDelete' => booltostring(0), };
        $context->{api_probands_page} = CTSMS::BulkProcessor::RestRequests::ctsms::proband::ProbandService::Proband::get_inquiry_proband_list($context->{inquiry_trial}->{id}, $active, $active_signup, $p, $sf);
    }
    $context->{api_probands_page_total_count} = $p->{total_count} if defined $p->{total_count};
    $context->{api_probands_page_num} += 1;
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
    rowprocessingerror(undef,$message,getlogger(__PACKAGE__));

}

sub _warn {

    my ($context,$message) = @_;
    $context->{warning_count} = $context->{warning_count} + 1;
    rowprocessingwarn(undef,$message,getlogger(__PACKAGE__));

}

sub _info {

    my ($context,$message,$debug) = @_;
    if ($debug) {
        processing_debug(undef,$message,getlogger(__PACKAGE__));
    } else {
        processing_info(undef,$message,getlogger(__PACKAGE__));
    }
}

1;
