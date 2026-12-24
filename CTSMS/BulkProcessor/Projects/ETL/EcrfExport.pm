package CTSMS::BulkProcessor::Projects::ETL::EcrfExport;
use strict;

## no critic
use utf8;

use CTSMS::BulkProcessor::Globals qw(
    $system_name
    $system_version
    $system_instance_label
    $local_fqdn

    $ctsmsrestapi_username
    $ctsmsrestapi_password

    $enablemultithreading
    $cpucount
);

use CTSMS::BulkProcessor::Projects::ETL::EcrfSettings qw(
    $output_path

    $ecrf_data_trial_id

    $ecrf_data_api_listentries_page_size
    $ecrf_data_api_ecrfs_page_size
    $ecrf_data_api_values_page_size

    $ecrf_data_api_ecrffields_page_size
    $ecrf_data_api_probandlistentrytagvalues_page_size
    $ecrf_data_include_undef_ecrf_status

    %colname_abbreviation
    ecrf_data_include_ecrffield
    $col_per_selection_set_value
    $selection_set_value_separator

    $skip_errors
    $timezone

    $dbtool

    $show_page_progress
    $listentrytag_map_mode

    get_proband_columns
    get_probandlistentry_columns

    $ecrf_proband_date_of_birth_column_name
);
#$ecrf_data_listentrytags
#$ecrf_data_row_block

use CTSMS::BulkProcessor::Projects::ETL::EcrfExporter::Settings qw(
    $ecrf_data_truncate_table
    $ecrf_data_ignore_duplicates

    $ecrf_data_export_upload_folder
    $ecrf_data_export_sqlite_filename
    $ecrf_data_export_horizontal_csv_filename
    $ecrf_data_export_sav_filename
    $ecrf_data_export_sas_filename
    $ecrf_data_export_xls_filename
    $ecrf_data_export_xlsx

    $audit_trail_export_xls_filename
    $ecrf_journal_export_xls_filename
    $ecrfs_export_xls_filename

    $ecrf_data_export_pdf_filename
    $ecrf_data_export_pdfs_filename
    $probandlistentrytag_export_pdfs_filename

    $ecrf_data_export_files_filename
    $ecrf_data_export_files_zip

    $proband_list_filename
    $ecrf_data_row_block

    $export_ecrf_fieldvalues_multithreading
    $export_ecrf_fieldvalues_numofthreads

    $publish_public_file
);

use CTSMS::BulkProcessor::Projects::ETL::Job qw(
    update_job
);

use CTSMS::BulkProcessor::Logging qw (
    getlogger
    processing_info
    processing_debug
    scriptinfo
    flush_logfiles
    $attachmentlogfile
);
use CTSMS::BulkProcessor::LogError qw(
    rowprocessingwarn
    rowprocessingerror
    runerror
);

use File::Basename qw();

use threads qw();

use CTSMS::BulkProcessor::SqlConnectors::SQLiteDB qw();
use CTSMS::BulkProcessor::SqlConnectors::CSVDB qw();

use CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::Ecrf qw();
use CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::EcrfField qw();
use CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::ProbandListEntry qw();
use CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::ProbandListEntryTagValues qw();
use CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::EcrfFieldValues qw();
use CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::EcrfFieldValue qw();
use CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::ProbandListEntryTagValue qw();
use CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::EcrfStatusEntry qw();

use CTSMS::BulkProcessor::RestRequests::ctsms::shared::FileService::File qw();

use CTSMS::BulkProcessor::RestRequests::ctsms::shared::JobService::Job qw(
    $PROCESSING_JOB_STATUS
    $FAILED_JOB_STATUS
    $OK_JOB_STATUS
);

use CTSMS::BulkProcessor::Projects::ETL::Ecrf qw(
    get_ecrf_map
    get_horizontal_cols
    get_probandlistentrytag_map
    get_probandlistentrytag_col_map
    get_probandlistentrytag_colname
);

use CTSMS::BulkProcessor::Projects::ETL::ProbandCriteria qw(
    proband_criteria_active
    search_proband_page
);

use CTSMS::BulkProcessor::Projects::ETL::EcrfConnectorPool qw(
    get_sqlite_db
    get_csv_db
    destroy_all_dbs
);

use CTSMS::BulkProcessor::Projects::ETL::Dao::EcrfDataVertical qw();
use CTSMS::BulkProcessor::Projects::ETL::Dao::EcrfDataHorizontal qw();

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

use CTSMS::BulkProcessor::Utils qw(booltostring timestampdigits run shell_args zerofill threadid);

require Exporter;
our @ISA = qw(Exporter);
our @EXPORT_OK = qw(
    export_ecrf_data_vertical
    export_ecrf_data_horizontal

    publish_ecrf_data_sqlite
    publish_ecrf_data_horizontal_csv
    publish_ecrf_data_sav
    publish_ecrf_data_sas
    publish_ecrf_data_xls
    publish_ecrf_data_pdf
    publish_ecrf_data_pdfs
    publish_probandlistentrytag_pdfs
    publish_ecrf_data_files

    publish_audit_trail_xls
    publish_ecrf_journal_xls
    publish_ecrfs_xls

    publish_proband_list
    publish_attachment_logfile
);

my $pdfextension = '.pdf';
my $pdfmimetype = 'application/pdf';

my $group_visit_token_separator = ';';

sub publish_ecrf_data_pdf {

    my ($upload_files) = @_;
    my $filename = sprintf($ecrf_data_export_pdf_filename,timestampdigits(), $pdfextension);
    my $outputfile = $output_path . $filename;


    my @dbtoolargs = ($dbtool,
                           '-eep',
                           $outputfile,
                           '-u',
                           $ctsmsrestapi_username,
                           '-p',
                           $ctsmsrestapi_password,
                           '-id',
                           $ecrf_data_trial_id);
    my ($result,$msg) = _run_dbtool(@dbtoolargs);

    return (($upload_files ? CTSMS::BulkProcessor::RestRequests::ctsms::shared::FileService::File::upload(_get_file_in($filename,'PDF/'),
        $outputfile,$filename,$pdfmimetype) : undef),
        $outputfile,$filename,$pdfmimetype) if $result;
    return undef;

}

sub publish_ecrf_data_pdfs {

    my ($upload_files,$signed) = @_;
    my $context = { upload_files => $upload_files, signed => $signed, };
    my $result = _init_ecrf_data_pdfs_context($context);

    $result = _export_items($context) if $result;

    return ($result,$context->{warning_count},$context->{uploads});

}

sub publish_probandlistentrytag_pdfs {

    my ($upload_files) = @_;
    my $context = { upload_files => $upload_files, };
    my $result = _init_probandlistentrytag_pdfs_context($context);

    $result = _export_items($context) if $result;

    return ($result,$context->{warning_count},$context->{uploads});

}

sub publish_ecrf_data_files {

    my ($upload_files,$signed) = @_;
    return publish_export_files(
        output_path => $output_path,
        upload_files => $upload_files,
        zip => $ecrf_data_export_files_zip,
        zip_filename => $ecrf_data_export_files_filename,
        timestamp_suffix => ($signed ? '_signed' : ''),
        subfolder => 'Files/',
        get_file_in_code => \&_get_file_in,
    );

}

sub publish_audit_trail_xls {

    my ($upload_files) = @_;
    my $filename = sprintf($audit_trail_export_xls_filename,timestampdigits(), $CTSMS::BulkProcessor::Projects::ETL::ExcelExport::xlsxextension);
    my $outputfile = $output_path . $filename;


    my @dbtoolargs = ($dbtool,
                           '-eat',
                           $outputfile,
                           '-u',
                           $ctsmsrestapi_username,
                           '-p',
                           $ctsmsrestapi_password,
                           '-id',
                           $ecrf_data_trial_id);
    my ($result,$msg) = _run_dbtool(@dbtoolargs);

    return (($upload_files ? CTSMS::BulkProcessor::RestRequests::ctsms::shared::FileService::File::upload(_get_file_in($filename,'Excel/'),
        $outputfile,$filename,$CTSMS::BulkProcessor::Projects::ETL::ExcelExport::xlsxmimetype) : undef),
        $outputfile,$filename,$CTSMS::BulkProcessor::Projects::ETL::ExcelExport::xlsxmimetype) if $result;
    return undef;

}

sub publish_ecrf_journal_xls {

    my ($upload_files) = @_;
    my $filename = sprintf($ecrf_journal_export_xls_filename,timestampdigits(), $CTSMS::BulkProcessor::Projects::ETL::ExcelExport::xlsxextension);
    my $outputfile = $output_path . $filename;


    my @dbtoolargs = ($dbtool,
                           '-eej',
                           $outputfile,
                           '-u',
                           $ctsmsrestapi_username,
                           '-p',
                           $ctsmsrestapi_password,
                           '-id',
                           $ecrf_data_trial_id);
    my ($result,$msg) = _run_dbtool(@dbtoolargs);

    return (($upload_files ? CTSMS::BulkProcessor::RestRequests::ctsms::shared::FileService::File::upload(_get_file_in($filename,'Excel/'),
        $outputfile,$filename,$CTSMS::BulkProcessor::Projects::ETL::ExcelExport::xlsxmimetype) : undef),
        $outputfile,$filename,$CTSMS::BulkProcessor::Projects::ETL::ExcelExport::xlsxmimetype) if $result;
    return undef;

}

sub publish_ecrfs_xls {

    my ($upload_files) = @_;
    my $filename = sprintf($ecrfs_export_xls_filename,timestampdigits(), $CTSMS::BulkProcessor::Projects::ETL::ExcelExport::xlsxextension);
    my $outputfile = $output_path . $filename;
    my $mimetype = $CTSMS::BulkProcessor::Projects::ETL::ExcelExport::xlsxmimetype;


    my @dbtoolargs = ($dbtool,
                           '-ee',
                           $outputfile,
                           '-u',
                           $ctsmsrestapi_username,
                           '-p',
                           $ctsmsrestapi_password,
                           '-id',
                           $ecrf_data_trial_id);
    my ($result,$msg) = _run_dbtool(@dbtoolargs);

    #dbtool bundles the spreadsheet with the images of the input fields, if any:
    unless (-e $outputfile) {
        my $zipfilename = $filename =~ s/\.[^.]+$/.zip/r;
        if (-e $output_path . $zipfilename) {
            $filename = $zipfilename;
            $outputfile = $output_path . $filename;
            $mimetype = 'application/zip';
        }
    }

    return (($upload_files ? CTSMS::BulkProcessor::RestRequests::ctsms::shared::FileService::File::upload(_get_file_in($filename,'Excel/'),
        $outputfile,$filename,$mimetype) : undef),
        $outputfile,$filename,$mimetype) if $result;
    return undef;

}

sub publish_proband_list {

    my ($log_level,$upload_files) = @_;
    $log_level //= '';
    my $filename = sprintf($proband_list_filename,(length($log_level) ? lc($log_level) : 'full_subject_list'),timestampdigits(), $CTSMS::BulkProcessor::Projects::ETL::ExcelExport::xlsxextension);
    my $outputfile = $output_path . $filename;


    my @dbtoolargs = ($dbtool,
                           '-epl',
                           $outputfile,
                           '-u',
                           $ctsmsrestapi_username,
                           '-p',
                           $ctsmsrestapi_password,
                           '-id',
                           $ecrf_data_trial_id);
    if (length($log_level)) {
        push(@dbtoolargs,'-ll',uc($log_level));
    }
    my ($result,$msg) = _run_dbtool(@dbtoolargs);

    return (($upload_files ? CTSMS::BulkProcessor::RestRequests::ctsms::shared::FileService::File::upload(_get_file_in($filename,''),
        $outputfile,$filename,$CTSMS::BulkProcessor::Projects::ETL::ExcelExport::xlsxmimetype) : undef),
        $outputfile,$filename,$CTSMS::BulkProcessor::Projects::ETL::ExcelExport::xlsxmimetype) if $result;
    return undef;

}

sub publish_ecrf_data_sqlite {

    my ($upload_files,$signed) = @_;
    my $db = &get_sqlite_db();
    my $dbfilename = $db->{dbfilename};
    destroy_all_dbs();

    my $filename = sprintf($ecrf_data_export_sqlite_filename,timestampdigits() . ($signed ? '_signed' : ''), $CTSMS::BulkProcessor::SqlConnectors::SQLiteDB::dbextension);

    return (($upload_files ? CTSMS::BulkProcessor::RestRequests::ctsms::shared::FileService::File::upload(_get_file_in($filename,'SQLite/'),
        $dbfilename,$filename,$CTSMS::BulkProcessor::SqlConnectors::SQLiteDB::mimetype) : undef),
        $dbfilename,$filename,$CTSMS::BulkProcessor::SqlConnectors::SQLiteDB::mimetype);

}

sub publish_ecrf_data_horizontal_csv {

    my ($upload_files,$signed) = @_;
    my $db = &get_csv_db();
    my $tablefilename = $db->_gettablefilename(CTSMS::BulkProcessor::Projects::ETL::Dao::EcrfDataHorizontal::gettablename());
    destroy_all_dbs();

    my $filename = sprintf($ecrf_data_export_horizontal_csv_filename,timestampdigits() . ($signed ? '_signed' : ''), $CTSMS::BulkProcessor::SqlConnectors::CSVDB::csvextension);

    return (($upload_files ? CTSMS::BulkProcessor::RestRequests::ctsms::shared::FileService::File::upload(_get_file_in($filename,'CSV/'),
        $tablefilename,$filename,$CTSMS::BulkProcessor::SqlConnectors::CSVDB::mimetype) : undef),
        $tablefilename,$filename,$CTSMS::BulkProcessor::SqlConnectors::CSVDB::mimetype);

}

sub publish_ecrf_data_sav {

    my ($upload_files,$signed) = @_;
    my $filename = sprintf($ecrf_data_export_sav_filename,timestampdigits() . ($signed ? '_signed' : ''), $CTSMS::BulkProcessor::Projects::ETL::StatExport::savextension);
    my $outputfile = $output_path . $filename;
    my ($columns,$title) = read_dictionary(_get_stat_dictionary_filename());
    my $result = write_sav($outputfile,'CTSMS::BulkProcessor::Projects::ETL::Dao::EcrfDataHorizontal',$columns,$title);
    destroy_all_dbs();

    return (($upload_files ? CTSMS::BulkProcessor::RestRequests::ctsms::shared::FileService::File::upload(_get_file_in($filename,'SPSS/'),
        $outputfile,$filename,$CTSMS::BulkProcessor::Projects::ETL::StatExport::savmimetype) : undef),
        $outputfile,$filename,$CTSMS::BulkProcessor::Projects::ETL::StatExport::savmimetype) if $result;
    return undef;

}

sub publish_ecrf_data_sas {

    my ($upload_files,$signed) = @_;
    my $filename = sprintf($ecrf_data_export_sas_filename,timestampdigits() . ($signed ? '_signed' : ''), $CTSMS::BulkProcessor::Projects::ETL::StatExport::sasextension);
    my $outputfile = $output_path . $filename;
    my ($columns,$title) = read_dictionary(_get_stat_dictionary_filename());
    my $result = write_sas($outputfile,'CTSMS::BulkProcessor::Projects::ETL::Dao::EcrfDataHorizontal',$columns,'ecrf_data',$title);
    destroy_all_dbs();

    return (($upload_files ? CTSMS::BulkProcessor::RestRequests::ctsms::shared::FileService::File::upload(_get_file_in($filename,'SAS/'),
        $outputfile,$filename,$CTSMS::BulkProcessor::Projects::ETL::StatExport::sasmimetype) : undef),
        $outputfile,$filename,$CTSMS::BulkProcessor::Projects::ETL::StatExport::sasmimetype) if $result;
    return undef;

}

sub _get_stat_dictionary_filename {
    return $output_path . 'ecrf_data_horizontal_dictionary.json';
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
    my $date_of_birth_colname = lc($ecrf_proband_date_of_birth_column_name // '');
    foreach my $colname (get_proband_columns()) {
        push(@columns,get_fixed_column($colname,((length($date_of_birth_colname) and $colname eq $date_of_birth_colname) ? 'date' : 'string')));
    }
    my $listentrytag_col_map = get_probandlistentrytag_col_map($context);
    foreach my $colname (keys %$listentrytag_col_map) {
        my $tag = $listentrytag_col_map->{$colname}->{tag};
        push(@columns,get_field_column(colname => $colname, field => $tag->{field}, title => _get_stat_title($tag), unit => $listentrytag_col_map->{$colname}->{unit}));
    }
    foreach my $colname (get_probandlistentry_columns()) {
        push(@columns,get_fixed_column($colname,'string'));
    }
    foreach my $column (@{$context->{columns}}) {
        my $ecrffield = $column->{ecrffield};
        my @label_context = ();
        push(@label_context,join(' ',grep { defined $_ and length($_); } ($ecrffield->{ecrf}->{name}, $ecrffield->{ecrf}->{revision})));
        push(@label_context,'visit ' . $column->{visit}->{token}) if defined $column->{visit};
        push(@label_context,'entry ' . ($column->{repeat_index} + 1)) if defined $column->{repeat_index};
        push(@label_context,'row ' . ($column->{index} + 1)) if defined $column->{index};
        push(@columns,get_field_column(
            colname => $column->{colname},
            field => $ecrffield->{field},
            title => _get_stat_title($ecrffield),
            context => \@label_context,
            selection_set_value => $column->{selection_set_value},
            unit => $column->{unit},
        ));
    }
    return write_dictionary(_get_stat_dictionary_filename(),\@columns,
        join(' ',grep { defined $_ and length($_); } ($context->{ecrf_data_trial}->{name}, 'eCRF data')));
}

sub publish_ecrf_data_xls {

    my ($upload_files,$signed) = @_;
    my @modules = ();
    push(@modules,'CTSMS::BulkProcessor::Projects::ETL::Dao::EcrfDataHorizontal');
    push(@modules,'CTSMS::BulkProcessor::Projects::ETL::Dao::EcrfDataVertical');
    my $filename = sprintf($ecrf_data_export_xls_filename,timestampdigits() . ($signed ? '_signed' : ''), ($ecrf_data_export_xlsx ? $CTSMS::BulkProcessor::Projects::ETL::ExcelExport::xlsxextension : $CTSMS::BulkProcessor::Projects::ETL::ExcelExport::xlsextension));
    my $outputfile = $output_path . $filename;

    my $result = CTSMS::BulkProcessor::Projects::ETL::ExcelExport::write_workbook($outputfile,$ecrf_data_export_xlsx,@modules);
    destroy_all_dbs();

    return (($upload_files ? CTSMS::BulkProcessor::RestRequests::ctsms::shared::FileService::File::upload(_get_file_in($filename,'Excel/'),
        $outputfile,$filename,($ecrf_data_export_xlsx ? $CTSMS::BulkProcessor::Projects::ETL::ExcelExport::xlsxmimetype : $CTSMS::BulkProcessor::Projects::ETL::ExcelExport::xlsmimetype)) : undef),
        $outputfile,$filename,($ecrf_data_export_xlsx ? $CTSMS::BulkProcessor::Projects::ETL::ExcelExport::xlsxmimetype : $CTSMS::BulkProcessor::Projects::ETL::ExcelExport::xlsmimetype)) if $result;
    return undef;

}

sub _get_file_in {
    my ($title,$subfolder) = @_;
    $subfolder //= '';
    return {
        "active" => \0,
        "publicFile" => ($publish_public_file ? \1 : \0),
        "comment" => $system_name . ' ' . $system_version . ' (' . $system_instance_label . ') [' . $local_fqdn . ']',
        "trialId" => $ecrf_data_trial_id,
        "module" => $CTSMS::BulkProcessor::RestRequests::ctsms::shared::FileService::File::TRIAL_FILE_MODULE,
        "logicalPath" => $ecrf_data_export_upload_folder  . $subfolder,
        "title" => $title,
    };
}

sub publish_attachment_logfile {
    runerror('no attachment logfile to publish',getlogger(__PACKAGE__))
        unless length($attachmentlogfile);
    runerror("attachment logfile not found: $attachmentlogfile",getlogger(__PACKAGE__))
        unless -f $attachmentlogfile;

    flush_logfiles();
    my $filename = File::Basename::basename($attachmentlogfile);
    my $out = CTSMS::BulkProcessor::RestRequests::ctsms::shared::FileService::File::upload(
        _get_file_in($filename,'Log/'),
        $attachmentlogfile,
        $filename,
        'text/plain',
    );
    runerror("failed to upload attachment logfile '$filename'",getlogger(__PACKAGE__))
        unless $out;
    scriptinfo("uploaded attachment logfile '$filename' (file ID $out->{id}) to trial id $ecrf_data_trial_id path '" . $ecrf_data_export_upload_folder . "Log/'",getlogger(__PACKAGE__));
    return $out;
}

sub export_ecrf_data_vertical {

    my ($signed) = @_;
    my $context = { signed => $signed, };
    my $result = _init_ecrf_data_vertical_context($context);

    # create tables:
    $result = CTSMS::BulkProcessor::Projects::ETL::Dao::EcrfDataVertical::create_table($ecrf_data_truncate_table,$context->{ecrffieldmaxselectionsetvaluecount},get_probandlistentrytag_col_map($context)) if $result;

    $result = _export_items($context) if $result;
    undef $context->{db};
    destroy_all_dbs();
    return ($result,$context->{warning_count});

}

sub _export_items {
    my ($context) = @_;
    my $result = 1;

    my @rows = ();
    #my $count=0;
    while (my $item = &{$context->{api_get_items_code}}($context)) {

        my $row = &{$context->{item_to_row_code}}($context,$item);
        push(@rows,$row) if defined $row;
        if ((scalar @rows) >= $context->{items_row_block}) {
            update_job($PROCESSING_JOB_STATUS,$context->{api_listentries_page_num} * $ecrf_data_api_listentries_page_size,$context->{api_listentries_page_total_count});
            $result &= &{$context->{export_code}}($context,\@rows);
            @rows = ();
        }
        
        #$count++;
        #last if $count >= 10;

    }

    $result &= &{$context->{export_code}}($context,\@rows);

    return $result;
}

sub _init_ecrf_data_vertical_context {
    my ($context) = @_;

    my $result = 1;
    $context->{ecrf_data_trial} = CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::Trial::get_item($ecrf_data_trial_id);
    $context->{listentrytag_map} = get_probandlistentrytag_map($context);

    $context->{ecrffieldmaxselectionsetvaluecount} = CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::Trial::get_ecrffieldmaxselectionsetvaluecount($context->{ecrf_data_trial}->{id});
    _info($context,"max number of selection set values: $context->{ecrffieldmaxselectionsetvaluecount}",0);

    $context->{error_count} = 0;
    $context->{warning_count} = 0;
    $context->{db} = &get_sqlite_db();

    $context->{api_listentries_page} = [];
    $context->{api_listentries_page_num} = 0;
    $context->{api_listentries_page_total_count} = undef;

    $context->{api_ecrfs_page} = [];
    $context->{api_ecrfs_page_num} = 0;
    $context->{api_ecrfs_page_total_count} = undef;

    $context->{api_values_page} = [];
    $context->{api_values_page_num} = 0;
    $context->{api_values_page_total_count} = undef;

    $context->{ecrf} = undef;
    $context->{visit} = undef;
    $context->{visits} = [];
    $context->{listentry} = undef;
    $context->{ecrf_status} = undef;

    $context->{items_row_block} = $ecrf_data_row_block;
    $context->{item_to_row_code} = \&_ecrf_data_vertical_items_to_row;
    $context->{export_code} = \&_insert_ecrf_data_vertical_rows;
    $context->{api_get_items_code} = sub {
        my ($context) = @_;

NEXT_LISTENTRY:
        if (not defined $context->{listentry}) {
            $context->{listentry} = _next_listentry($context);
            if (defined $context->{listentry}) {
                $context->{api_ecrfs_page_total_count} = undef;
                $context->{api_ecrfs_page_num} = 0; #roll over
                #tag values
                ($context->{tagvalues}, my $tag_cols, my $tag_vals) = array_to_map(_get_probandlistentrytagvalues($context),sub { my $item = shift; return get_probandlistentrytag_colname($item->{tag}); },undef,$listentrytag_map_mode);
             } else {
                return undef;
            }
        }

NEXT_ECRF:
        if (not defined $context->{api_ecrfs_page_total_count} or ($context->{api_ecrfs_page_num} * $ecrf_data_api_ecrfs_page_size < $context->{api_ecrfs_page_total_count} and (scalar @{$context->{api_ecrfs_page}}) == 0)) {
            my $p = { page_size => $ecrf_data_api_ecrfs_page_size , page_num => $context->{api_ecrfs_page_num} + 1, total_count => undef, total_count_expected => not defined $context->{api_ecrfs_page_total_count} };
            my $sf = {};

            my $first = $context->{api_ecrfs_page_num} * $ecrf_data_api_ecrfs_page_size;
            _info($context,"fetch eCRFs page: " . $first . '-' . ($first + $ecrf_data_api_ecrfs_page_size) . ' of ' . (defined $context->{api_ecrfs_page_total_count} ? $context->{api_ecrfs_page_total_count} : '?'),not $show_page_progress);
            $context->{api_ecrfs_page} = CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::Ecrf::get_trial_list($context->{ecrf_data_trial}->{id}, 1, $p, $sf);
            $context->{api_ecrfs_page_total_count} = $p->{total_count} if defined $p->{total_count};
            $context->{api_ecrfs_page_num} += 1;
        }
        if (not defined $context->{ecrf}) {
            $context->{ecrf} = shift @{$context->{api_ecrfs_page}};
            if (defined $context->{ecrf}) {
                $context->{visits} = [ _get_ecrf_entries($context->{listentry}->{id},$context->{ecrf}) ];
                $context->{visit} = undef;
            } else {
                $context->{listentry} = undef;
                $context->{ecrf_status} = undef;
                $context->{visits} = [];
                $context->{visit} = undef;
                goto NEXT_LISTENTRY;
            }
        }

NEXT_VISIT:
        if (not defined $context->{visit}) {
            $context->{visit} = shift @{$context->{visits}};
            if (defined $context->{visit}) {
                $context->{api_values_page_total_count} = undef;
                $context->{api_values_page_num} = 0; #roll over
                $context->{ecrf_status} = eval { CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::EcrfStatusEntry::get_item($context->{listentry}->{id},$context->{ecrf}->{id},$context->{visit}->{id},undef,undef,undef,$context->{visit}->{repeat_index}) };
                if ($context->{signed} ? ($context->{ecrf_status} and $context->{ecrf_status}->{status}->{done})
                        : ($ecrf_data_include_undef_ecrf_status or $context->{ecrf_status})) {
                    _info($context,'proband ' . $context->{listentry}->{proband}->alias() . ": eCRF '$context->{ecrf}->{name}" .
                          _get_entry_label($context->{visit}) . "': " . ($context->{ecrf_status} ? $context->{ecrf_status}->{status}->{name} : '<new>'));                    
                } else {
                    _info($context,($context->{signed} ? 'skipping unsigned' : 'skipping <new>') . ' - proband ' . $context->{listentry}->{proband}->alias() . ": eCRF '$context->{ecrf}->{name}" .
                          _get_entry_label($context->{visit}) . "': " . ($context->{ecrf_status} ? $context->{ecrf_status}->{status}->{name} : '<new>'),1);                    
                    $context->{visit} = undef;
                    $context->{ecrf_status} = undef;
                    goto NEXT_VISIT;
                }
            } else {
                $context->{ecrf} = undef;
                $context->{ecrf_status} = undef;
                goto NEXT_ECRF;
            }
        }

NEXT_VALUE:
        if (not defined $context->{api_values_page_total_count} or ($context->{api_values_page_num} * $ecrf_data_api_values_page_size < $context->{api_values_page_total_count} and (scalar @{$context->{api_values_page}}) == 0)) {
            my $p = { page_size => $ecrf_data_api_values_page_size , page_num => $context->{api_values_page_num} + 1, total_count => undef, total_count_expected => not defined $context->{api_values_page_total_count} };
            my $sf = {}; #sorted by default

            my $first = $context->{api_values_page_num} * $ecrf_data_api_values_page_size;
            _info($context,"fetch eCRF values page: " . $first . '-' . ($first + $ecrf_data_api_values_page_size) . ' of ' . (defined $context->{api_values_page_total_count} ? $context->{api_values_page_total_count} : '?'),not $show_page_progress);
            eval {
                $context->{api_values_page} = CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::EcrfFieldValues::get_ecrffieldvalues($context->{listentry}->{id},$context->{ecrf}->{id},$context->{visit}->{id},0, $timezone, $p, $sf, { _value => 1, _selectionValueMap => 1 }, undef, undef, $context->{visit}->{repeat_index})->{rows};
            };
            if ($@) {
                $context->{api_values_page} = [];
            }
            $context->{api_values_page_total_count} = $p->{total_count} if defined $p->{total_count};
            $context->{api_values_page_num} += 1;
        }
        my $value = shift @{$context->{api_values_page}};
        if (defined $value) {
            if (not defined $value->{index} or defined $value->{id}) {
                return $value;
            } else {
                goto NEXT_VALUE;
            }
        } else {
            $context->{visit} = undef;
            goto NEXT_VISIT;
        }        
    };
    return $result;
}

sub _ecrf_data_vertical_items_to_row {
    my ($context,$item) = @_;
    return undef unless ecrf_data_include_ecrffield($item->{ecrfField});
    my @row = ();
    push(@row,$context->{listentry}->{proband}->{id});
    push(@row,get_proband_columns($context->{listentry}->{proband}));

    push(@row, _get_probandlistentrytagvalue_values($context));

    push(@row,get_probandlistentry_columns($context->{listentry}));

    push(@row,$context->{ecrf_status} ? $context->{ecrf_status}->{status}->{nameL10nKey} : undef);
    push(@row,$item->{ecrfField}->{ecrf}->{name});
    push(@row,$item->{ecrfField}->{ecrf}->{revision});
    push(@row,$item->{ecrfField}->{ecrf}->{externalId});
    push(@row,$item->{ecrfField}->{ecrf}->{id});
    if (defined $item->{ecrfField}->{ecrf}->{visits} and scalar @{$item->{ecrfField}->{ecrf}->{visits}} > 0) {
        push(@row, join($group_visit_token_separator, map { $_->{token}; } @{$item->{ecrfField}->{ecrf}->{visits}}));
    } else {
        push(@row, undef);
    }
    if (defined $item->{ecrfField}->{ecrf}->{groups} and scalar @{$item->{ecrfField}->{ecrf}->{groups}} > 0) {
        push(@row, join($group_visit_token_separator, map { $_->{token}; } @{$item->{ecrfField}->{ecrf}->{groups}}));
    } else {
        push(@row, undef);
    }
    push(@row,$item->{visit} ? $item->{visit}->{token} : undef);
    push(@row, defined $item->{repeatIndex} ? zerofill($item->{repeatIndex},$colname_abbreviation{repeat_index_digits}) : undef);
    push(@row,$item->{ecrfField}->{section});
    push(@row,$item->{ecrfField}->{id});
    push(@row, defined $item->{ecrfField}->{position} ? zerofill($item->{ecrfField}->{position},$colname_abbreviation{ecrffield_position_digits}) : undef);
    push(@row,$item->{ecrfField}->{titleL10nKey});
    push(@row,$item->{ecrfField}->{ref});
    push(@row,$item->{ecrfField}->{externalId});
    push(@row,$item->{ecrfField}->{field}->{nameL10nKey});
    push(@row,$item->{ecrfField}->{field}->{titleL10nKey});
    push(@row,$item->{ecrfField}->{field}->{externalId});
    push(@row,$item->{ecrfField}->{field}->{id});
    push(@row,$item->{ecrfField}->{field}->{fieldType}->{nameL10nKey});
    push(@row,join($selection_set_value_separator,map { local $_ = $_; $_->{name}; } @{$item->{ecrfField}->{field}->{selectionSetValues}}));
    push(@row,join($selection_set_value_separator,map { local $_ = $_; $_->{value}; } @{$item->{ecrfField}->{field}->{selectionSetValues}}));
    push(@row,booltostring($item->{ecrfField}->{optional}));
    push(@row,booltostring($item->{ecrfField}->{series}));
    push(@row, defined $item->{index} ? zerofill($item->{index},$colname_abbreviation{index_digits}) : undef);
    push(@row,join(',',CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::EcrfField::get_colnames(
        ecrffield => $item->{ecrfField}, ecrf => $item->{ecrfField}->{ecrf}, visit => $item->{visit}, repeat_index => $item->{repeatIndex}, index => $item->{index},
        col_per_selection_set_value => $col_per_selection_set_value, %colname_abbreviation,
    )));

    push(@row,$item->{version});
    push(@row,$item->{modifiedUser}->{userName});
    push(@row,$item->{modifiedTimestamp});
    if ($item->created and $item->{ecrfField}->{field}->is_select()) {
        push(@row,join($selection_set_value_separator,map { local $_ = $_; $_->{value}; } @{$item->{selectionValues}}));
    } elsif ($item->{ecrfField}->{field}->is_file()) {
        push(@row,_get_ecrffieldvalue_file_value($context,$item));
    } else {
        push(@row,$item->{_value});
    }
    push(@row,booltostring($item->{booleanValue}));
    push(@row,$item->{textValue});
    push(@row,$item->{longValue});
    push(@row,$item->{floatValue});
    push(@row,$item->{dateValue} // $item->{timeValue} // $item->{timestampValue});
    push(@row,get_unit_value($item));

    my @selectionSetValues = @{$item->{ecrfField}->{field}->{selectionSetValues} // []};
    foreach my $selectionSetValue (@selectionSetValues) {
        if ($item->created and exists $item->{_selectionValueMap}->{$selectionSetValue->{id}}) {
            push(@row,$item->{_selectionValueMap}->{$selectionSetValue->{id}}->{value});
        } else {
            push(@row,undef);
        }
    }
    for (my $i = scalar @selectionSetValues; $i < $context->{ecrffieldmaxselectionsetvaluecount}; $i++) {
        push(@row,undef);
    }

    return \@row;
}

sub _insert_ecrf_data_vertical_rows {
    my ($context,$ecrf_data_rows) = @_;
    my $result = 1;
    if ((scalar @$ecrf_data_rows) > 0) {
        eval {
            $context->{db}->db_do_begin(CTSMS::BulkProcessor::Projects::ETL::Dao::EcrfDataVertical::getinsertstatement($ecrf_data_ignore_duplicates));
            $context->{db}->db_do_rowblock($ecrf_data_rows);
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
            _info($context,(scalar @$ecrf_data_rows) . " row(s) exported");
        }
    }
    return $result;
}

sub export_ecrf_data_horizontal {

    my ($signed) = @_;
    my $context = { signed => $signed, };
    my $result = _init_ecrf_data_horizontal_context($context);

    # create tables:
    $result = CTSMS::BulkProcessor::Projects::ETL::Dao::EcrfDataHorizontal::create_table(proband_criteria_active() ? 1 : $ecrf_data_truncate_table,
        [ map { $_->{colname}; } @{$context->{columns}} ],get_probandlistentrytag_col_map($context)) if $result;
    $result = _write_stat_dictionary($context) if $result;

    $result = _export_items($context) if $result;
    undef $context->{db};
    destroy_all_dbs();
    return ($result,$context->{warning_count});

}

sub _init_ecrf_data_pdfs_context {
    my ($context) = @_;

    my $result = 1;
    $context->{ecrf_data_trial} = CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::Trial::get_item($ecrf_data_trial_id);
    $context->{listentrytag_map} = get_probandlistentrytag_map($context);

    $context->{error_count} = 0;
    $context->{warning_count} = 0;

    $context->{api_listentries_page} = [];
    $context->{api_listentries_page_num} = 0;
    $context->{api_listentries_page_total_count} = undef;


    $context->{timestamp_digits} = timestampdigits();
    $context->{uploads} = [];
    $context->{items_row_block} = 1;
    $context->{item_to_row_code} = sub {
        my ($context,$ecrfpdfvo) = @_;
        
        my $lwp_response;
        if (@{$ecrfpdfvo->{statusEntries}} > 0) {
            $lwp_response = CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::EcrfStatusEntry::render_ecrf($context->{listentry}->{id}, undef, undef, $context->{signed} ? 1 : undef);
            _info($context,'proband ' . $context->{listentry}->{proband}->alias() . ' eCRF casebook pdf rendered: ' . @{$ecrfpdfvo->{statusEntries}} . ' eCRF(s)');
        }
        
        return $lwp_response;
    };
    $context->{export_code} = sub {
        my ($context,$lwp_response) = @_;
        $lwp_response = $lwp_response->[0] if $lwp_response;

        if ($lwp_response and defined $lwp_response->content_ref) {
            my $filename = sprintf($ecrf_data_export_pdfs_filename,$context->{listentry}->{proband}->{id},$context->{timestamp_digits} . ($context->{signed} ? '_signed' : ''), $pdfextension);

            my $out;
            $out = CTSMS::BulkProcessor::RestRequests::ctsms::shared::FileService::File::upload(_get_file_in($filename,'PDF/' . $context->{timestamp_digits} . '/'),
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

        $context->{listentry} = _next_listentry($context);
        if (defined $context->{listentry}) {
            #tag values
            ($context->{tagvalues}, my $tag_cols, my $tag_vals) = array_to_map(_get_probandlistentrytagvalues($context),sub { my $item = shift; return get_probandlistentrytag_colname($item->{tag}); },undef,$listentrytag_map_mode);
            
            return CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::EcrfStatusEntry::get_ecrfpdfvo($context->{listentry}->{id}, undef, undef, $context->{signed} ? 1 : undef);
        }
        return undef;

    };
    return $result;
}

sub _init_probandlistentrytag_pdfs_context {
    my ($context) = @_;

    my $result = 1;
    $context->{ecrf_data_trial} = CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::Trial::get_item($ecrf_data_trial_id);

    $context->{error_count} = 0;
    $context->{warning_count} = 0;

    $context->{api_listentries_page} = [];
    $context->{api_listentries_page_num} = 0;
    $context->{api_listentries_page_total_count} = undef;

    $context->{timestamp_digits} = timestampdigits();
    $context->{uploads} = [];
    $context->{items_row_block} = 1;
    $context->{item_to_row_code} = sub {
        my ($context,$listentry) = @_;

        # the tag values hold all proband list attributes of the trial, the ones without a saved value as presets (no id):
        my $saved_value_count = scalar grep { defined $_->{id}; } @{_get_probandlistentrytagvalues($context,1)};
        my $lwp_response;
        if ($saved_value_count > 0) {
            $lwp_response = CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::ProbandListEntryTagValues::render_probandlistentrytags($listentry->{id}, 0);
            _info($context,'proband ' . $listentry->{proband}->alias() . ' proband list form pdf rendered: ' . $saved_value_count . ' value(s)');
        } else {
            _info($context,'proband ' . $listentry->{proband}->alias() . ' has no proband list attribute values, skipped');
        }

        return $lwp_response;
    };
    $context->{export_code} = sub {
        my ($context,$lwp_response) = @_;
        $lwp_response = $lwp_response->[0] if $lwp_response;

        if ($lwp_response and defined $lwp_response->content_ref) {
            my $filename = sprintf($probandlistentrytag_export_pdfs_filename,$context->{listentry}->{proband}->{id},$context->{timestamp_digits}, $pdfextension);

            my $out;
            $out = CTSMS::BulkProcessor::RestRequests::ctsms::shared::FileService::File::upload(_get_file_in($filename,'PDF/' . $context->{timestamp_digits} . '/'),
                $lwp_response->content_ref,$filename,$pdfmimetype) if $context->{upload_files};
            if ($out) {
                push(@{$context->{uploads}}, [ $out,undef,$filename,$pdfmimetype ] );
                return 1;
            } else {
                return not $context->{upload_files};
            }
        }
        return 1; # list entry skipped, or the empty last block
    };
    $context->{api_get_items_code} = sub {
        my ($context) = @_;

        $context->{listentry} = _next_listentry($context);
        return $context->{listentry};

    };
    return $result;
}

sub _init_ecrf_data_horizontal_context {
    my ($context) = @_;

    my $result = 1;
    $context->{ecrf_data_trial} = CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::Trial::get_item($ecrf_data_trial_id);
    $context->{listentrytag_map} = get_probandlistentrytag_map($context);

    $context->{ecrf_map} = get_ecrf_map($context,0);
    $context->{columns} = get_horizontal_cols($context, undef);

    $context->{error_count} = 0;
    $context->{warning_count} = 0;
    $context->{db} = &get_csv_db();

    $context->{api_listentries_page} = [];
    $context->{api_listentries_page_num} = 0;
    $context->{api_listentries_page_total_count} = undef;

    $context->{items_row_block} = 1;
    $context->{item_to_row_code} = \&_ecrf_data_horizontal_items_to_row;
    $context->{export_code} = \&_insert_ecrf_data_horizontal_rows;
    $context->{api_get_items_code} = sub {
        my ($context) = @_;

        $context->{listentry} = _next_listentry($context);
        if (defined $context->{listentry}) {
            #return [] unless $context->{listentry}->{proband}->{id} == 688315; #7849798
            #tag values
            ($context->{tagvalues}, my $tag_cols, my $tag_vals) = array_to_map(_get_probandlistentrytagvalues($context),sub { my $item = shift; return get_probandlistentrytag_colname($item->{tag}); },undef,$listentrytag_map_mode);
            return _get_ecrffieldvalues($context);
        }
        return undef;

    };
    return $result;
}

sub _ecrf_data_horizontal_items_to_row {
    my ($context,$items) = @_;
    
    return undef unless $context->{ecrf_count};

    my @row = ();
    push(@row,$context->{listentry}->{proband}->{id});
    push(@row,get_proband_columns($context->{listentry}->{proband}));
    push(@row, _get_probandlistentrytagvalue_values($context));

    push(@row,get_probandlistentry_columns($context->{listentry}));

    my %value_map = ();
    my %unit_map = ();
    foreach my $item (@$items) {
        if ($item->{ecrfField}->{field}->is_select()) {
            if ($col_per_selection_set_value && $item->{ecrfField}->{field}->is_select_many()) {
                if ($item->created) {
                    foreach my $colname (CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::EcrfField::get_colnames(
                            ecrffield => $item->{ecrfField}, ecrf => $item->{ecrfField}->{ecrf}, visit => $item->{visit}, repeat_index => $item->{repeatIndex}, index => $item->{index},
                            selectionValues => $item->{selectionValues},
                            col_per_selection_set_value => 1,
                            %colname_abbreviation,)) {
                        $value_map{$colname} = booltostring(1);
                    }
                    foreach my $colname (CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::EcrfField::get_colnames(
                            ecrffield => $item->{ecrfField}, ecrf => $item->{ecrfField}->{ecrf}, visit => $item->{visit}, repeat_index => $item->{repeatIndex}, index => $item->{index},
                            col_per_selection_set_value => 1,
                            %colname_abbreviation,)) {
                        $value_map{$colname} = booltostring(0) if not exists $value_map{$colname};
                    }
                } else {
                    foreach my $colname (CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::EcrfField::get_colnames(
                            ecrffield => $item->{ecrfField}, ecrf => $item->{ecrfField}->{ecrf}, visit => $item->{visit}, repeat_index => $item->{repeatIndex}, index => $item->{index},
                            col_per_selection_set_value => 1,
                            %colname_abbreviation,)) {
                        $value_map{$colname} = undef;
                    }
                }
            } else {
                my ($colname) = CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::EcrfField::get_colnames(
                    ecrffield => $item->{ecrfField}, ecrf => $item->{ecrfField}->{ecrf}, visit => $item->{visit}, repeat_index => $item->{repeatIndex}, index => $item->{index},
                    selectionValues => $item->{selectionValues},
                    col_per_selection_set_value => 0,
                    %colname_abbreviation,);
                if ($item->created) {
                    $value_map{$colname} = join($selection_set_value_separator,map { local $_ = $_; $_->{value}; } @{$item->{selectionValues}});
                } else {
                    $value_map{$colname} = $item->{_value};
                }
            }
        } else {
            my ($colname) = CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::EcrfField::get_colnames(
                ecrffield => $item->{ecrfField}, ecrf => $item->{ecrfField}->{ecrf}, visit => $item->{visit}, repeat_index => $item->{repeatIndex}, index => $item->{index},
                %colname_abbreviation,);
            $value_map{$colname} = ($item->{ecrfField}->{field}->is_file() ? _get_ecrffieldvalue_file_value($context,$item,$colname) : $item->{_value});
            $unit_map{$colname} = get_unit_value($item);
        }
    }

    foreach my $column (@{$context->{columns}}) {
        push(@row,($column->{unit} ? $unit_map{$column->{value_colname}} : $value_map{$column->{colname}}));
    }

    return \@row;
}


sub _insert_ecrf_data_horizontal_rows {
    my ($context,$ecrf_data_rows) = @_;
    my $result = 1;
    if ((scalar @$ecrf_data_rows) > 0) {
        eval {
            $context->{db}->db_do_begin(CTSMS::BulkProcessor::Projects::ETL::Dao::EcrfDataHorizontal::getinsertstatement($ecrf_data_ignore_duplicates));
            $context->{db}->db_do_rowblock($ecrf_data_rows);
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
            _info($context,(scalar @$ecrf_data_rows) . " row(s) exported");
        }
    }
    return $result;
}

sub _get_ecrffieldvalue_file_value {
    my ($context,$item,$colname) = @_;
    ($colname) = CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::EcrfField::get_colnames(
        ecrffield => $item->{ecrfField}, ecrf => $item->{ecrfField}->{ecrf}, visit => $item->{visit}, repeat_index => $item->{repeatIndex}, index => $item->{index},
        %colname_abbreviation,) unless defined $colname;
    return get_export_file_value($item,'ecrffieldvalue',$context->{listentry}->{proband}->{id},$colname,
        \&CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::EcrfFieldValue::download_file);
}

sub _get_probandlistentrytagvalue_values {
    my ($context) = @_;
    get_probandlistentrytag_col_map($context);
    return map {
        my $col = $context->{listentrytag_col_map}->{$_};
        ($col->{unit} ? get_unit_value($context->{tagvalues}->{$col->{tag_col}}) : scalar _get_probandlistentrytagvalue_value($context,$col->{tag_col}));
    } keys %{$context->{listentrytag_col_map}};
}

sub _get_probandlistentrytagvalue_value {
    my ($context,$tag_col) = @_;
    my $tagvalue = $context->{tagvalues}->{$tag_col};
    return undef unless defined $tagvalue;
    return get_export_file_value($tagvalue,'probandlistentrytagvalue',$context->{listentry}->{proband}->{id},$tag_col,
        \&CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::ProbandListEntryTagValue::download_file) if $tagvalue->{tag}->{field}->is_file();
    return $tagvalue->{_value};
}

sub _get_probandlistentrytagvalues {
    my ($context,$all) = @_;
    my $api_listentrytagvalues_page = [];
    my $api_listentrytagvalues_page_num = 0;
    my $api_listentrytagvalues_page_total_count;
    my @listentrytagvalues;
    while (1) {
        if ((scalar @$api_listentrytagvalues_page) == 0) {
            my $p = { page_size => $ecrf_data_api_probandlistentrytagvalues_page_size , page_num => $api_listentrytagvalues_page_num + 1, total_count => undef, total_count_expected => not defined $api_listentrytagvalues_page_total_count };
            my $sf = {}; #sorted by default

            my $first = $api_listentrytagvalues_page_num * $ecrf_data_api_probandlistentrytagvalues_page_size;
            _info($context,"fetch proband list attribute values page: " . $first . '-' . ($first + $ecrf_data_api_probandlistentrytagvalues_page_size) . ' of ' . (defined $api_listentrytagvalues_page_total_count ? $api_listentrytagvalues_page_total_count : '?'),not $show_page_progress);
            #eval {
                $api_listentrytagvalues_page = CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::ProbandListEntryTagValues::get_probandlistentrytagvalues($context->{listentry}->{id}, 0, 0, $timezone, $p, $sf, { _value => 1 })->{rows};
            #};
            #if ($@) {
            #    $api_listentrytagvalues_page = [];
            #}
            $api_listentrytagvalues_page_total_count = $p->{total_count} if defined $p->{total_count};
            $api_listentrytagvalues_page_num += 1;
        }
        my $listentrytagvalue = shift @$api_listentrytagvalues_page;
        last unless $listentrytagvalue;
        push(@listentrytagvalues,$listentrytagvalue) if ($all or $listentrytagvalue->{tag}->{ecrfValue});
    }
    return \@listentrytagvalues;
}

sub _get_ecrffieldvalues {
    my ($context) = @_;
    my @jobs;
    foreach my $ecrfid (keys %{$context->{ecrf_map}}) {
        my $ecrf = $context->{ecrf_map}->{$ecrfid}->{ecrf};
        foreach my $visit (_get_ecrf_entries($context->{listentry}->{id},$ecrf)) {
            push(@jobs,{
                listentry_id => $context->{listentry}->{id},
                alias => $context->{listentry}->{proband}->alias(),
                ecrfid => $ecrfid,
                ecrf_name => $ecrf->{name},
                visit_id => $visit->{id},
                visit_token => $visit->{token},
                repeat_index => $visit->{repeat_index},
                signed => $context->{signed},
            });
        }
    }

    my $use_threads = ($enablemultithreading
        && $export_ecrf_fieldvalues_multithreading
        && $cpucount > 1
        && $export_ecrf_fieldvalues_numofthreads > 1
        && (scalar @jobs) > 1);

    my $results = $use_threads
        ? _get_ecrffieldvalues_parallel(\@jobs)
        : [ map { _fetch_ecrf_visit_fieldvalues($_); } @jobs ];

    my @values;
    $context->{ecrf_count} = 0;
    foreach my $result (@$results) {
        $context->{ecrf_count} += $result->{included} ? 1 : 0;
        foreach my $log (@{$result->{logs} // []}) {
            _info($context,$log->{text},$log->{debug},$use_threads ? $log->{tid} : undef);
        }
        push(@values,@{$result->{values} // []});
    }
    return \@values;
}

# the visits of an eCRF (one without id if it has none); for a repeatable eCRF one item per existing entry,
# with its zero-based repeat index
sub _get_ecrf_entries {
    my ($listentry_id,$ecrf) = @_;
    my @visits = @{$ecrf->{visits} // []};
    push(@visits,{ id => undef, }) unless scalar @visits;
    return @visits unless $ecrf->{repeatable};
    my @entries = ();
    foreach my $visit (@visits) {
        my $maxrepeatindex = CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::EcrfStatusEntry::get_maxrepeatindex($listentry_id,$ecrf->{id},$visit->{id});
        next unless length($maxrepeatindex);
        foreach my $repeat_index (0..$maxrepeatindex) {
            push(@entries,{ %$visit, repeat_index => $repeat_index, });
        }
    }
    return @entries;
}

sub _get_entry_label {
    my ($entry) = @_;
    return (defined $entry->{id} ? '@' . $entry->{token} : '') . (defined $entry->{repeat_index} ? ' #' . ($entry->{repeat_index} + 1) : '');
}

sub _get_ecrffieldvalues_parallel {
    my ($jobs) = @_;
    my $numofthreads = $export_ecrf_fieldvalues_numofthreads;
    $numofthreads = scalar @$jobs if $numofthreads > scalar @$jobs;
    $numofthreads = 1 if $numofthreads < 1;

    my @buckets;
    my $i = 0;
    foreach my $job (@$jobs) {
        push(@{$buckets[$i % $numofthreads]},$job);
        $i++;
    }

    my @threads;
    foreach my $bucket (@buckets) {
        push(@threads,threads->create(\&_get_ecrffieldvalues_worker,$bucket));
    }

    my @results;
    my $error;
    foreach my $thread (@threads) {
        my $part = $thread->join();
        if (not defined $part) {
            $error ||= $thread->error() || 'eCRF field-value worker returned no result';
            next;
        }
        if ('HASH' eq ref $part and $part->{error}) {
            $error ||= $part->{error};
            next;
        }
        push(@results,@{$part->{results} // []});
    }
    die $error if $error;
    return \@results;
}

sub _get_ecrffieldvalues_worker {
    my ($jobs) = @_;
    my @out;
    eval {
        foreach my $job (@$jobs) {
            push(@out,_fetch_ecrf_visit_fieldvalues($job));
        }
    };
    if ($@) {
        return { error => $@ };
    }
    return { results => \@out };
}

sub _fetch_ecrf_visit_fieldvalues {
    my ($job) = @_;
    my $listentry_id = $job->{listentry_id};
    my $ecrfid = $job->{ecrfid};
    my $visit_id = $job->{visit_id};
    my $repeat_index = $job->{repeat_index};
    my $visit_label = _get_entry_label({ id => $visit_id, token => ($job->{visit_token} // ''), repeat_index => $repeat_index, });
    my $alias = $job->{alias};
    my $ecrf_name = $job->{ecrf_name};
    my $signed = $job->{signed};

    my @logs;
    my @values;
    my $included = 0;
    my $tid = threadid();

    my $ecrf_status = eval { CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::EcrfStatusEntry::get_item($listentry_id,$ecrfid,$visit_id,undef,undef,undef,$repeat_index) };
    my $status_name = $ecrf_status ? $ecrf_status->{status}->{name} : '<new>';

    if ($signed ? ($ecrf_status and $ecrf_status->{status}->{done})
            : ($ecrf_data_include_undef_ecrf_status or $ecrf_status)) {
        $included = 1;
        push(@logs,{ text => "proband $alias: eCRF '$ecrf_name$visit_label': $status_name", debug => 0, tid => $tid });
        my $api_values_page = [];
        my $api_values_page_num = 0;
        my $api_values_page_total_count;
        while (1) {
            if ((scalar @$api_values_page) == 0) {
                my $p = { page_size => $ecrf_data_api_values_page_size , page_num => $api_values_page_num + 1, total_count => undef, total_count_expected => not defined $api_values_page_total_count };
                my $sf = {}; #sorted by default

                my $first = $api_values_page_num * $ecrf_data_api_values_page_size;
                push(@logs,{ text => "fetch eCRF values page: " . $first . '-' . ($first + $ecrf_data_api_values_page_size) . ' of ' . (defined $api_values_page_total_count ? $api_values_page_total_count : '?'), debug => !$show_page_progress, tid => $tid });
                eval {
                    $api_values_page = CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::EcrfFieldValues::get_ecrffieldvalues($listentry_id,$ecrfid,$visit_id,0, $timezone, $p, $sf, { _value => 1, _selectionValueMap => 1 }, undef, undef, $repeat_index)->{rows};
                };
                if ($@) {
                    $api_values_page = [];
                }
                $api_values_page_total_count = $p->{total_count} if defined $p->{total_count};
                $api_values_page_num += 1;
            }
            my $value = shift @$api_values_page;
            last unless $value;
            if (not defined $value->{index} or defined $value->{id}) {
                push(@values,$value);
            }
        }
    } else {
        push(@logs,{ text => ($signed ? 'skipping unsigned' : 'skipping <new>') . " - proband $alias: eCRF '$ecrf_name$visit_label': $status_name", debug => 1, tid => $tid });
    }
    return { values => \@values, included => $included, logs => \@logs };
}

sub _fetch_subject_page {
    my ($context) = @_;
    my $p = { page_size => $ecrf_data_api_listentries_page_size , page_num => $context->{api_listentries_page_num} + 1, total_count => undef, total_count_expected => not defined $context->{api_listentries_page_total_count} };
    my $first = $context->{api_listentries_page_num} * $ecrf_data_api_listentries_page_size;
    my $last = $first + $ecrf_data_api_listentries_page_size;
    my $of = defined $context->{api_listentries_page_total_count} ? $context->{api_listentries_page_total_count} : '?';
    if (proband_criteria_active()) {
        my $sf = { sort_by => 'id', sort_dir => 'asc', };
        _info($context,"fetch probands page: $first-$last of $of",not $show_page_progress);
        my $page = search_proband_page($p, $sf);
        $context->{api_listentries_page} = ('ARRAY' eq ref $page) ? $page : [];
    } else {
        my $sf = { sort_by => 'position', sort_dir => 'asc',
                   'proband.deferredDelete' => booltostring(0), };
        _info($context,"fetch proband list entries page: $first-$last of $of",not $show_page_progress);
        $context->{api_listentries_page} = CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::ProbandListEntry::get_trial_list($context->{ecrf_data_trial}->{id}, undef, undef, 1, $p, $sf);
    }
    $context->{api_listentries_page_total_count} = $p->{total_count} if defined $p->{total_count};
    $context->{api_listentries_page_num} += 1;
}

sub _next_listentry {
    my ($context) = @_;
    while (1) {
        if ((scalar @{$context->{api_listentries_page}}) == 0) {
            if (defined $context->{api_listentries_page_total_count}
                    and $context->{api_listentries_page_num} * $ecrf_data_api_listentries_page_size >= $context->{api_listentries_page_total_count}) {
                return undef;
            }
            _fetch_subject_page($context);
            return undef unless @{$context->{api_listentries_page}};
        }
        my $item = shift @{$context->{api_listentries_page}};
        return undef unless defined $item;
        if (proband_criteria_active()) {
            my $p = { page_size => 1, page_num => 1, total_count => undef, total_count_expected => 0 };
            my $entries = CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::ProbandListEntry::get_trial_list($context->{ecrf_data_trial}->{id}, undef, $item->{id}, 1, $p, {});
            return $entries->[0] if $entries and @$entries;
            _info($context,'proband ' . $item->alias() . " has no list entry in trial $context->{ecrf_data_trial}->{id}, skipped");
            next;
        }
        return $item;
    }
}

sub _run_dbtool {
    runerror('dbtool not defined',getlogger(__PACKAGE__)) unless $dbtool;
    runerror('dbtool not found/executable',getlogger(__PACKAGE__)) unless -X $dbtool;
    my ($result,$msg) = run(shell_args(@_)); #suppress output, to hide password
    runerror("$dbtool failed",getlogger(__PACKAGE__)) unless $result;
    _info(undef,"$dbtool executed");
    return ($result,$msg);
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

    my ($context,$message,$debug,$tid) = @_;
    if ($debug) {
        processing_debug($tid,$message,getlogger(__PACKAGE__));
    } else {
        processing_info($tid,$message,getlogger(__PACKAGE__));
    }
}

1;
