package CTSMS::BulkProcessor::Projects::ETL::StatExport;
use strict;

## no critic
no strict 'refs';
use utf8;

# SPSS system file (.sav) and SAS program (.sas) output of the horizontal eCRF/inquiry data.
#
# The export task writes a dictionary (one entry per column of the horizontal table: type,
# variable label, selection codes) next to the table, the publish tasks read the table twice:
# once for string widths/number formats, once to write the file.
#
# .sav: uncompressed system file, UTF-8, layout as written by GNU PSPP (verified with
# pspp 2.0 and pyreadstat): very long strings (> 255 bytes) are split into segments of
# width 255 (252 for the segment count), one display entry per segment.
# .sas: one DATA step with the data in DATALINES4 (DSD, '|' delimited, every string quoted,
# lines wrapped between values, newlines escaped as \n and restored by the step).

use Encode qw();
use POSIX qw();
use JSON -support_by_pp, -no_export;

use CTSMS::BulkProcessor::Logging qw(
    getlogger
    processing_info
);
use CTSMS::BulkProcessor::LogError qw(
    fileerror
    rowprocessingwarn
    runerror
);

use CTSMS::BulkProcessor::RestRequests::ctsms::shared::SelectionSetService::InputFieldType qw(
    $CHECKBOX
    $DATE
    $TIME
    $TIMESTAMP
    $INTEGER
    $FLOAT
);

use CTSMS::BulkProcessor::Utils qw(timestampdigits);

require Exporter;
our @ISA = qw(Exporter);
our @EXPORT_OK = qw(
    get_field_column
    get_fixed_column
    get_selection_codes
    write_dictionary
    read_dictionary
    write_sav
    write_sas

    $savextension
    $savmimetype
    $sasextension
    $sasmimetype

    $sas_name_max_length
    $spss_name_max_length
);

our $savextension = '.sav';
our $savmimetype = 'application/octet-stream'; # registered for trial files, unlike application/x-spss-sav
our $sasextension = '.sas';
our $sasmimetype = 'text/plain';

our $spss_name_max_length = 64;
our $sas_name_max_length = 32;

my $spss_var_label_max_bytes = 255;
my $spss_value_label_max_bytes = 120;
my $spss_file_label_max_bytes = 64;
my $spss_string_max_bytes = 32767;
my $spss_segment_width = 255; # width of a very long string segment ...
my $spss_segment_count_width = 252; # ... a string of width w has ceil(w / 252) segments
my $sas_label_max_bytes = 256;
my $sas_string_max_bytes = 32767;
my $sas_lrecl = 32767; # a data line holds at least one complete value: escaped text + 2 quotes
my $sas_line_wrap = 200; # data lines are wrapped between values after this many bytes

my %spss_reserved = map { $_ => 1; } qw(all and by eq ge gt le lt ne not or to with);

# days from 1582-10-14 (SPSS) and 1960-01-01 (SAS) to 1970-01-01:
my $spss_epoch_days = 141428;
my $sas_epoch_days = 3653;

# column types:
my $STRING = 'string';
my $INTEGER_TYPE = 'integer';
my $NUMBER = 'number';
my $BOOLEAN = 'boolean';
my $CODED = 'coded';
my $DATE_TYPE = 'date';
my $TIME_TYPE = 'time';
my $DATETIME = 'datetime';

my @boolean_labels = ( [ 0, 'false' ], [ 1, 'true' ] );

sub get_fixed_column {
    my ($colname,$type,$label) = @_;
    return {
        colname => $colname,
        type => $type // $STRING,
        label => $label // $colname,
    };
}

sub get_field_column {
    # field: the InputField of the eCRF field/inquiry/proband list attribute
    # title: its title, context: further label parts (eCRF, visit, ...)
    # selection_set_value: the value of a column per selection set value
    my %params = @_;
    # unit: the column of the unit of the values
    my ($colname,$field,$title,$context,$selection_set_value,$unit) = @params{qw/colname field title context selection_set_value unit/};
    my $label = $title // '';
    $label .= ': unit' if $unit;
    $label .= ': ' . ($selection_set_value->{name} // $selection_set_value->{value}) if defined $selection_set_value;
    my @context = grep { defined $_ and length($_); } @{$context // []};
    $label .= ' (' . join(', ',@context) . ')' if scalar @context;
    my $column = {
        colname => $colname,
        label => $label,
    };
    my $fieldtype = $field->{fieldType}->{nameL10nKey};
    if ($unit) {
        $column->{type} = $CODED;
        $column->{codes} = get_selection_codes($field->{units});
    } elsif (defined $selection_set_value) {
        $column->{type} = $BOOLEAN;
    } elsif ($CHECKBOX eq $fieldtype) {
        $column->{type} = $BOOLEAN;
    } elsif ($INTEGER eq $fieldtype) {
        $column->{type} = $INTEGER_TYPE;
    } elsif ($FLOAT eq $fieldtype) {
        $column->{type} = $NUMBER;
    } elsif ($DATE eq $fieldtype) {
        $column->{type} = $DATE_TYPE;
    } elsif ($TIME eq $fieldtype) {
        $column->{type} = $TIME_TYPE;
    } elsif ($TIMESTAMP eq $fieldtype) {
        $column->{type} = $DATETIME;
    } elsif ($field->is_select_one()) {
        $column->{type} = $CODED;
        $column->{codes} = get_selection_codes($field->{selectionSetValues});
    } else {
        # text, autocomplete, file, select many values joined in one column
        $column->{type} = $STRING;
    }
    return $column;
}

sub get_selection_codes {
    # the code of a selection set value: 1. its value, if it is a number,
    # 2. the leading digits of its value, 3. its position. a field whose codes are
    # not unique uses the positions for all of its values.
    my ($selection_set_values) = @_;
    my @codes = ();
    my $position = 0;
    foreach my $value (@{$selection_set_values // []}) {
        $position++;
        my $code;
        if (_is_number($value->{value})) {
            $code = 0 + $value->{value};
        } elsif (($value->{value} // '') =~ /^\s*(\d+)/) {
            $code = 0 + $1;
        } else {
            $code = $position;
        }
        push(@codes,{ value => $value->{value}, code => $code, label => $value->{name} // $value->{value}, position => $position, });
    }
    my %seen = ();
    if (grep { $seen{_format_number($_->{code})}++; } @codes) {
        foreach my $code (@codes) {
            $code->{code} = $code->{position};
        }
    }
    foreach my $code (@codes) {
        delete $code->{position};
        $code->{code} = 0 + $code->{code}; # a number in the dictionary
    }
    return \@codes;
}

sub write_dictionary {
    my ($filename,$columns,$title) = @_;
    local *DICT;
    open(DICT,'>:raw',$filename) or fileerror("cannot write dictionary '$filename': $!",getlogger(__PACKAGE__));
    _print_file(*DICT,$filename,JSON->new->utf8->canonical->encode({ title => $title, columns => $columns, }));
    _close_file(*DICT,$filename);
    return 1;
}

sub _print_file {
    my ($fh,$filename,$data) = @_;
    print $fh $data or fileerror("cannot write '$filename': $!",getlogger(__PACKAGE__));
}

sub _close_file {
    my ($fh,$filename) = @_;
    close($fh) or fileerror("cannot write '$filename': $!",getlogger(__PACKAGE__));
}

sub read_dictionary {
    my ($filename) = @_;
    runerror("no dictionary '$filename', run the horizontal export first",getlogger(__PACKAGE__)) unless -f $filename;
    local *DICT;
    local $/;
    open(DICT,'<:raw',$filename) or fileerror("cannot read dictionary '$filename': $!",getlogger(__PACKAGE__));
    my $json = <DICT>;
    close(DICT);
    my $dictionary = JSON->new->utf8->decode($json);
    return ($dictionary->{columns},$dictionary->{title});
}

sub write_sav {
    # writes the rows of the table module (process_records, gettablefieldnames) as .sav
    my ($filename,$module,$columns,$file_label) = @_;
    my $context = _prepare($module,$columns,$spss_name_max_length);
    my $vars = _get_sav_vars($context);

    local *SAV;
    open(SAV,'>:raw',$filename) or fileerror("cannot write '$filename': $!",getlogger(__PACKAGE__));
    _print_file(*SAV,$filename,_sav_header($context,$vars,$file_label));
    _print_file(*SAV,$filename,_sav_variable_records($vars));
    _print_file(*SAV,$filename,_sav_value_label_records($vars));
    _print_file(*SAV,$filename,_sav_machine_integer_info());
    _print_file(*SAV,$filename,_sav_machine_float_info());
    _print_file(*SAV,$filename,_sav_display_record($vars));
    _print_file(*SAV,$filename,_sav_long_names_record($vars));
    _print_file(*SAV,$filename,_sav_very_long_strings_record($vars));
    _print_file(*SAV,$filename,_sav_encoding_record());
    _print_file(*SAV,$filename,pack('l<l<',999,0));

    my $rows = 0;
    _process_rows($module,$context,sub {
        my ($values) = @_;
        my $case = '';
        for (my $i = 0; $i < scalar @$vars; $i++) {
            $case .= _sav_value($vars->[$i],$values->[$i]);
        }
        _print_file(*SAV,$filename,$case);
        $rows++;
    });
    _close_file(*SAV,$filename);
    _log_conversion_warnings($context);
    processing_info(undef,"$rows rows written to '$filename'",getlogger(__PACKAGE__));
    return 1;
}

sub write_sas {
    my ($filename,$module,$columns,$dataset_name,$title) = @_;
    my $context = _prepare($module,$columns,$sas_name_max_length,1);

    local *SAS;
    open(SAS,'>:raw',$filename) or fileerror("cannot write '$filename': $!",getlogger(__PACKAGE__));
    _print_file(*SAS,$filename,_utf8(_sas_program_head($context,$dataset_name,$title)));
    my $rows = 0;
    _process_rows($module,$context,sub {
        my ($values) = @_;
        my $line = '';
        my $text = '';
        for (my $i = 0; $i < scalar @{$context->{columns}}; $i++) {
            my $token = _sas_token($context->{columns}->[$i],$values->[$i]);
            if (length($line) and length($line) + 1 + length($token) > $sas_line_wrap) {
                $text .= $line . "\n";
                $line = $token;
            } else {
                $line .= (length($line) ? '|' : '') . $token;
            }
        }
        $text .= $line . "\n";
        _print_file(*SAS,$filename,$text);
        $rows++;
    });
    _print_file(*SAS,$filename,";;;;\nRUN;\n");
    _close_file(*SAS,$filename);
    _log_conversion_warnings($context);
    processing_info(undef,"$rows rows written to '$filename'",getlogger(__PACKAGE__));
    return 1;
}

# --- shared ---

sub _prepare {
    # check the names, set the target names and labels, scan the data for widths/formats
    my ($module,$columns,$name_max_length,$check_sas) = @_;
    my $fieldnames = &{$module . '::gettablefieldnames'}();
    runerror('no table to export, run the horizontal export first',getlogger(__PACKAGE__)) unless defined $fieldnames;
    my %fieldindex = ();
    for (my $i = 0; $i < scalar @$fieldnames; $i++) {
        $fieldindex{$fieldnames->[$i]} = $i;
    }
    my @columns = ();
    my %names = ();
    foreach my $column (@$columns) {
        runerror("column '$column->{colname}' missing in the exported table",getlogger(__PACKAGE__)) unless exists $fieldindex{$column->{colname}};
        runerror("column name '$column->{colname}' is not a valid SPSS/SAS variable name (it has to start with a letter)",getlogger(__PACKAGE__))
            unless $column->{colname} =~ /^[a-z][a-z0-9_]*$/i;
        runerror("column name '$column->{colname}' is reserved in SPSS",getlogger(__PACKAGE__))
            if $spss_reserved{lc($column->{colname})};
        my $col = { %$column };
        $col->{label} //= $col->{colname};
        $col->{max_bytes} = 0;
        $col->{sas_bytes} = 0;
        $col->{sas_truncated} = 0;
        $col->{decimals} = 0;
        $col->{int_digits} = 1;
        $col->{invalid} = 0;
        push(@columns,$col);
        $names{lc($col->{colname})} = 1 if length($col->{colname}) <= $name_max_length;
    }
    foreach my $col (@columns) {
        if (length($col->{colname}) <= $name_max_length) {
            $col->{name} = $col->{colname};
        } else {
            # too long: a unique shortened name, the full column name goes into the label
            my $name = substr($col->{colname},0,$name_max_length);
            my $n = 1;
            while (exists $names{lc($name)}) {
                $n++;
                my $suffix = '_' . $n;
                $name = substr($col->{colname},0,$name_max_length - length($suffix)) . $suffix;
            }
            $names{lc($name)} = 1;
            $col->{name} = $name;
            $col->{label} = $col->{colname} . ': ' . $col->{label};
        }
        if ($CODED eq $col->{type}) {
            $col->{code_map} = { map { $_->{value} => $_->{code}; } @{$col->{codes}} };
            foreach my $code (@{$col->{codes}}) {
                _update_number_format($col,$code->{code});
            }
        } elsif ($BOOLEAN eq $col->{type}) {
            $col->{codes} = [ map { { code => $_->[0], label => $_->[1], }; } @boolean_labels ];
        }
    }
    my $context = {
        columns => \@columns,
        fieldindex => [ map { $fieldindex{$_->{colname}}; } @columns ],
        rows => 0,
    };
    # 1st pass: widths, formats
    _process_rows($module,$context,sub {
        my ($values) = @_;
        for (my $i = 0; $i < scalar @columns; $i++) {
            my $col = $columns[$i];
            my $value = $values->[$i];
            if ($STRING eq $col->{type}) {
                my $bytes = length(_utf8($value));
                $col->{max_bytes} = $bytes if $bytes > $col->{max_bytes};
                if ($check_sas and defined $value) {
                    my ($escaped,$truncated) = _sas_escape($value);
                    $col->{sas_bytes} = length($escaped) if length($escaped) > $col->{sas_bytes};
                    $col->{sas_truncated}++ if $truncated;
                }
            } elsif ($INTEGER_TYPE eq $col->{type} or $NUMBER eq $col->{type}) {
                _update_number_format($col,$value) if defined $value;
            }
        }
        $context->{rows}++;
    },1);
    return $context;
}

sub _process_rows {
    # calls code with the converted values of each row
    my ($module,$context,$code,$scan) = @_;
    my $columns = $context->{columns};
    my $fieldindex = $context->{fieldindex};
    my $fieldnames = &{$module . '::gettablefieldnames'}();
    my $result = &{$module . '::process_records'}(
        process_code => sub {
            my ($process_context,$records,$row_offset) = @_;
            foreach my $record (@$records) {
                my @values = ();
                for (my $i = 0; $i < scalar @$columns; $i++) {
                    my $raw = $record->{$fieldnames->[$fieldindex->[$i]]};
                    $raw = Encode::decode('UTF-8',$raw) if (defined $raw and not $process_context->{is_utf8});
                    push(@values,_convert($columns->[$i],$raw,$scan));
                }
                &$code(\@values);
            }
            return 1;
        },
        init_process_context_code => sub {},
        uninit_process_context_code => sub {},
        load_recursive => 0,
        multithreading => 0,
        numofthreads => 0,
    );
    runerror('reading the exported table failed',getlogger(__PACKAGE__)) unless $result;
}

sub _convert {
    # the value to write: numbers (dates as days, date-times and times as seconds since 1970-01-01), strings, undef = missing
    my ($col,$value,$scan) = @_;
    my $type = $col->{type};
    if ($STRING eq $type) {
        return $value // '';
    }
    return undef unless (defined $value and length($value));
    my $converted;
    if ($INTEGER_TYPE eq $type or $NUMBER eq $type) {
        $converted = 0 + $value if _is_number($value);
    } elsif ($BOOLEAN eq $type) {
        my $v = lc($value);
        $converted = (('true' eq $v or '1' eq $v) ? 1 : (('false' eq $v or '0' eq $v) ? 0 : undef));
    } elsif ($CODED eq $type) {
        $converted = $col->{code_map}->{$value} if exists $col->{code_map}->{$value};
    } else {
        my ($days,$seconds) = _parse_datetime($value);
        if ($DATE_TYPE eq $type) {
            $converted = $days;
        } elsif ($TIME_TYPE eq $type) {
            $converted = $seconds;
        } elsif (defined $days) {
            $converted = $days * 86400 + ($seconds // 0);
        }
    }
    if (not defined $converted and $scan) {
        $col->{invalid}++;
        $col->{invalid_example} //= $value;
    }
    return $converted;
}

sub _log_conversion_warnings {
    my ($context) = @_;
    foreach my $col (@{$context->{columns}}) {
        rowprocessingwarn(undef,"column '$col->{colname}': $col->{sas_truncated} value(s) longer than " . ($sas_string_max_bytes - 2) . " bytes in the .sas file (where \\\\, line breaks and \" take 2 bytes) are truncated there",getlogger(__PACKAGE__))
            if $col->{sas_truncated};
        rowprocessingwarn(undef,"column '$col->{colname}': $col->{invalid} value(s) not convertible to $col->{type} written as missing (e.g. '$col->{invalid_example}')",getlogger(__PACKAGE__))
            if $col->{invalid};
    }
}

sub _parse_datetime {
    # 'yyyy-MM-dd HH:mm:ss' (REST), also date only or time only
    my ($value) = @_;
    if ($value =~ /^\s*(\d{4})-(\d{1,2})-(\d{1,2})(?:[ T](\d{1,2}):(\d{2})(?::(\d{2})(?:\.\d+)?)?)?/) {
        return (_days_from_civil($1,$2,$3), (defined $4 ? $4 * 3600 + $5 * 60 + ($6 // 0) : undef));
    } elsif ($value =~ /^\s*(\d{1,2}):(\d{2})(?::(\d{2}))?\s*$/) {
        return (undef, $1 * 3600 + $2 * 60 + ($3 // 0));
    }
    return (undef,undef);
}

sub _days_from_civil {
    # days since 1970-01-01 (proleptic gregorian)
    my ($y,$m,$d) = @_;
    $y -= 1 if $m <= 2;
    my $era = POSIX::floor($y / 400);
    my $yoe = $y - $era * 400;
    my $doy = int((153 * ($m > 2 ? $m - 3 : $m + 9) + 2) / 5) + $d - 1;
    my $doe = $yoe * 365 + int($yoe / 4) - int($yoe / 100) + $doy;
    return $era * 146097 + $doe - 719468;
}

sub _is_number {
    my ($value) = @_;
    return (defined $value and $value =~ /^\s*[-+]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][-+]?\d+)?\s*$/) ? 1 : 0;
}

sub _update_number_format {
    my ($col,$value) = @_;
    return unless _is_number($value);
    my $number = 0 + $value;
    my $text = _format_number($number);
    if ($text =~ /^-?(\d+)(?:\.(\d+))?$/) {
        my $int_digits = length($1) + ($number < 0 ? 1 : 0);
        my $decimals = length($2 // '');
        $col->{int_digits} = $int_digits if $int_digits > $col->{int_digits};
        $col->{decimals} = $decimals if $decimals > $col->{decimals};
    } else {
        $col->{decimals} = 16; # exponent
        $col->{int_digits} = 16;
    }
}

sub _format_number {
    # shortest of 15 or 17 significant digits that reads back as the same double
    my $number = shift;
    my $text = sprintf('%.15g',$number);
    $text = sprintf('%.17g',$number) if (0 + $text) != $number;
    return $text;
}

sub _utf8 {
    my ($value) = @_;
    return '' unless defined $value;
    return Encode::encode('UTF-8',$value);
}

sub _truncate_bytes {
    # utf-8 bytes cut to max bytes without splitting a character
    my ($bytes,$max) = @_;
    return $bytes if length($bytes) <= $max;
    $bytes = substr($bytes,0,$max);
    if ($bytes =~ /([\xC0-\xFF][\x80-\xBF]*)$/) {
        # drop an incomplete trailing character
        my $sequence = $1;
        my $lead = ord($sequence);
        my $needed = ($lead >= 0xF0 ? 4 : ($lead >= 0xE0 ? 3 : 2));
        $bytes = substr($bytes,0,length($bytes) - length($sequence)) if length($sequence) < $needed;
    }
    return $bytes;
}

# --- .sav ---

sub _get_sav_vars {
    my ($context) = @_;
    my @vars = ();
    my $short = 0;
    my $index = 1; # dictionary index: counts every variable record
    foreach my $col (@{$context->{columns}}) {
        my $var = { col => $col, };
        if ($STRING eq $col->{type}) {
            my $width = $col->{max_bytes};
            $width = 1 if $width < 1;
            if ($width > $spss_string_max_bytes) {
                rowprocessingwarn(undef,"column '$col->{colname}': values longer than $spss_string_max_bytes bytes are truncated",getlogger(__PACKAGE__));
                $width = $spss_string_max_bytes;
            }
            $var->{width} = $width;
            my @segments = ();
            if ($width <= $spss_segment_width) {
                push(@segments,$width);
            } else {
                my $count = int(($width + $spss_segment_count_width - 1) / $spss_segment_count_width);
                push(@segments,$spss_segment_width) for (1..$count - 1);
                push(@segments,$width - ($count - 1) * $spss_segment_count_width);
            }
            $var->{segments} = [ map { { width => $_, short_name => sprintf('V%07d',++$short), index => undef, }; } @segments ];
            foreach my $segment (@{$var->{segments}}) {
                $segment->{index} = $index;
                $index += int(($segment->{width} + 7) / 8);
            }
            $var->{format} = _sav_format(1,($width > 255 ? 255 : $width),0);
            $var->{measure} = 1; # nominal
            $var->{alignment} = 0; # left
        } else {
            $var->{segments} = [ { width => 0, short_name => sprintf('V%07d',++$short), index => $index, } ];
            $index++;
            my $type = $col->{type};
            if ($DATE_TYPE eq $type) {
                $var->{format} = _sav_format(39,10,0); # SDATE10: yyyy/mm/dd
                $var->{measure} = 3;
            } elsif ($TIME_TYPE eq $type) {
                $var->{format} = _sav_format(21,8,0); # TIME8
                $var->{measure} = 3;
            } elsif ($DATETIME eq $type) {
                $var->{format} = _sav_format(22,20,0); # DATETIME20
                $var->{measure} = 3;
            } else {
                my $decimals = $col->{decimals};
                $decimals = 16 if $decimals > 16;
                my $width = $col->{int_digits} + ($decimals ? $decimals + 1 : 0);
                $width = 8 if $width < 8;
                $width = 40 if $width > 40;
                $var->{format} = _sav_format(5,$width,$decimals); # F
                $var->{measure} = (($CODED eq $type or $BOOLEAN eq $type) ? 1 : 3);
            }
            $var->{alignment} = 1; # right
        }
        push(@vars,$var);
    }
    $context->{case_size} = $index - 1;
    return \@vars;
}

sub _sav_format {
    my ($type,$width,$decimals) = @_;
    return ($type << 16) | ($width << 8) | $decimals;
}

sub _pad {
    my ($bytes,$length,$char) = @_;
    $char //= ' ';
    return $bytes . ($char x ($length - length($bytes))) if length($bytes) < $length;
    return substr($bytes,0,$length);
}

sub _sav_header {
    my ($context,$vars,$file_label) = @_;
    my @t = localtime();
    my @months = qw(Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec);
    return '$FL2'
        . _pad('@(#) SPSS DATA FILE phoenix CTMS bulk-processor',60)
        . pack('l<l<l<l<l<',2,$context->{case_size},0,0,$context->{rows})
        . pack('d<',100.0)
        . sprintf('%02d %s %02d',$t[3],$months[$t[4]],$t[5] % 100)
        . sprintf('%02d:%02d:%02d',$t[2],$t[1],$t[0])
        . _pad(_truncate_bytes(_utf8($file_label),$spss_file_label_max_bytes),64)
        . "\0\0\0";
}

sub _sav_variable_records {
    my ($vars) = @_;
    my $records = '';
    foreach my $var (@$vars) {
        my $first = 1;
        foreach my $segment (@{$var->{segments}}) {
            my $label = ($first ? _truncate_bytes(_utf8($var->{col}->{label}),$spss_var_label_max_bytes) : '');
            my $format = ($segment->{width} ? _sav_format(1,$segment->{width},0) : $var->{format});
            $format = $var->{format} if $first;
            $records .= pack('l<l<l<l<l<l<',2,$segment->{width},(length($label) ? 1 : 0),0,$format,$format)
                . _pad($segment->{short_name},8);
            if (length($label)) {
                $records .= pack('l<',length($label)) . _pad($label,int((length($label) + 3) / 4) * 4);
            }
            for (my $i = 1; $i < int(($segment->{width} + 7) / 8); $i++) {
                # continuation records of a string longer than 8 bytes
                $records .= pack('l<l<l<l<l<l<',2,-1,0,0,0,0) . ("\0" x 8);
            }
            $first = 0;
        }
    }
    return $records;
}

sub _sav_value_label_records {
    # one type 3/4 record pair per distinct set of value labels
    my ($vars) = @_;
    my %sets = ();
    my @order = ();
    foreach my $var (@$vars) {
        my $codes = $var->{col}->{codes};
        next unless ($codes and scalar @$codes);
        my $key = join("\x1F",map { _format_number($_->{code}) . "\x1E" . ($_->{label} // ''); } @$codes);
        push(@order,$key) unless exists $sets{$key};
        $sets{$key} //= { codes => $codes, indexes => [], };
        push(@{$sets{$key}->{indexes}},$var->{segments}->[0]->{index});
    }
    my $records = '';
    foreach my $key (@order) {
        my $set = $sets{$key};
        my %seen = ();
        my @codes = grep { not $seen{_format_number($_->{code})}++; } @{$set->{codes}};
        $records .= pack('l<l<',3,scalar @codes);
        foreach my $code (@codes) {
            my $label = _truncate_bytes(_utf8($code->{label} // ''),$spss_value_label_max_bytes);
            my $length = 1 + length($label);
            $records .= pack('d<',$code->{code}) . pack('C',length($label)) . _pad($label,int(($length + 7) / 8) * 8 - 1);
        }
        $records .= pack('l<l<',4,scalar @{$set->{indexes}}) . pack('l<*',@{$set->{indexes}});
    }
    return $records;
}

sub _sav_machine_integer_info {
    # version 1.0.0, machine -1, IEEE 754, compression code 1, little-endian, UTF-8
    return pack('l<l<l<l<',7,3,4,8) . pack('l<*',1,0,0,-1,1,1,2,65001);
}

sub _sav_sysmis {
    return pack('V2',0xFFFFFFFF,0xFFEFFFFF); # -DBL_MAX
}

sub _sav_machine_float_info {
    # sysmis, highest, lowest (SPSS 21+: lowest = sysmis)
    return pack('l<l<l<l<',7,4,8,3) . _sav_sysmis() . pack('V2',0xFFFFFFFF,0x7FEFFFFF) . _sav_sysmis();
}

sub _sav_display_record {
    # measure, width, alignment for every variable (very long strings: every segment)
    my ($vars) = @_;
    my @values = ();
    foreach my $var (@$vars) {
        foreach my $segment (@{$var->{segments}}) {
            my $width = ($segment->{width} ? ($segment->{width} > 32 ? 32 : $segment->{width}) : 8);
            push(@values,$var->{measure},$width,$var->{alignment});
        }
    }
    return pack('l<l<l<l<',7,11,4,scalar @values) . pack('l<*',@values);
}

sub _sav_long_names_record {
    my ($vars) = @_;
    my $text = join("\t",map { $_->{segments}->[0]->{short_name} . '=' . $_->{col}->{name}; } @$vars);
    return pack('l<l<l<l<',7,13,1,length($text)) . $text;
}

sub _sav_very_long_strings_record {
    my ($vars) = @_;
    my $text = join('',map { sprintf("%s=%05d\0\t",$_->{segments}->[0]->{short_name},$_->{width}); } grep { scalar @{$_->{segments}} > 1; } @$vars);
    return '' unless length($text);
    return pack('l<l<l<l<',7,14,1,length($text)) . $text;
}

sub _sav_encoding_record {
    my $encoding = 'UTF-8';
    return pack('l<l<l<l<',7,20,1,length($encoding)) . $encoding;
}

sub _sav_value {
    my ($var,$value) = @_;
    my $col = $var->{col};
    if ($STRING eq $col->{type}) {
        my $bytes = _pad(_truncate_bytes(_utf8($value),$var->{width}),$var->{width});
        my $segments = $var->{segments};
        return _pad($bytes,int(($var->{width} + 7) / 8) * 8) if scalar @$segments == 1;
        my $data = '';
        my $offset = 0;
        for (my $i = 0; $i < scalar @$segments; $i++) {
            # every segment but the last holds 255 bytes
            my $length = ($i < $#$segments ? $spss_segment_width : length($bytes) - $offset);
            $length = 0 if $length < 0;
            $data .= _pad(substr($bytes,$offset,$length),int(($segments->[$i]->{width} + 7) / 8) * 8);
            $offset += $length;
        }
        return $data;
    }
    return _sav_sysmis() unless defined $value;
    my $type = $col->{type};
    if ($DATE_TYPE eq $type) {
        return pack('d<',($value + $spss_epoch_days) * 86400);
    } elsif ($DATETIME eq $type) {
        return pack('d<',$value + $spss_epoch_days * 86400);
    }
    return pack('d<',$value);
}

# --- .sas ---

sub _sas_quote {
    my ($text) = @_;
    $text =~ s/'/''/g;
    return "'" . $text . "'";
}

sub _sas_label {
    my ($text) = @_;
    $text //= '';
    $text =~ s/[\r\n\t]+/ /g;
    # cut to the byte limit without splitting a character
    $text = Encode::decode('UTF-8',_truncate_bytes(_utf8($text),$sas_label_max_bytes - 16));
    return _sas_quote($text);
}

sub _sas_program_head {
    my ($context,$dataset_name,$title) = @_;
    my $columns = $context->{columns};
    my @lines = ();
    push(@lines,'/* ' . ($title // $dataset_name) . ' */');
    push(@lines,'/* created ' . timestampdigits() . ' by phoenix CTMS, ' . $context->{rows} . ' rows, ' . (scalar @$columns) . ' columns. */');
    push(@lines,'/* the file is UTF-8 encoded: run it in a SAS session with ENCODING=UTF8 (SAS Studio and SAS Viya use UTF-8). */');
    push(@lines,'OPTIONS VALIDVARNAME=V7;');
    # value label formats, one per distinct set of labels:
    my %formats = ();
    my @format_lines = ();
    my $format_count = 0;
    foreach my $col (@$columns) {
        next unless ($col->{codes} and scalar @{$col->{codes}});
        my %seen = ();
        my @codes = grep { not $seen{_format_number($_->{code})}++; } @{$col->{codes}};
        my $key = join("\x1F",map { _format_number($_->{code}) . "\x1E" . ($_->{label} // ''); } @codes);
        unless (exists $formats{$key}) {
            $format_count++;
            $formats{$key} = 'vl' . $format_count . 'f';
            push(@format_lines,'  VALUE ' . $formats{$key});
            foreach my $code (@codes) {
                push(@format_lines,'    ' . _format_number($code->{code}) . ' = ' . _sas_label($code->{label}));
            }
            push(@format_lines,'  ;');
        }
        $col->{sas_format} = $formats{$key} . '.';
    }
    if (scalar @format_lines) {
        push(@lines,'PROC FORMAT;',@format_lines,'RUN;');
    }
    push(@lines,'DATA ' . $dataset_name . ';');
    push(@lines,'  INFILE DATALINES4 DSD DLM=\'|\' LRECL=' . $sas_lrecl . ';');
    my @length = ();
    my @format = ();
    my @label = ();
    my @input = ();
    my $strings = 0;
    foreach my $col (@$columns) {
        my $type = $col->{type};
        if ($STRING eq $type) {
            # the escaped text is read, restored in place (never longer than the escaped text):
            my $length = $col->{sas_bytes};
            $length = 1 if $length < 1;
            push(@length,"    $col->{name} \$ $length");
            push(@input,"    $col->{name} \$");
            $strings++;
        } else {
            push(@length,"    $col->{name} 8");
            push(@input,"    $col->{name}");
            if ($DATE_TYPE eq $type) {
                push(@format,"    $col->{name} YYMMDD10.");
            } elsif ($TIME_TYPE eq $type) {
                push(@format,"    $col->{name} TIME8.");
            } elsif ($DATETIME eq $type) {
                push(@format,"    $col->{name} E8601DT19.");
            } elsif ($col->{sas_format}) {
                push(@format,"    $col->{name} $col->{sas_format}");
            }
        }
        push(@label,"    $col->{name} = " . _sas_label($col->{label}));
    }
    push(@lines,'  LENGTH',@length,'  ;');
    push(@lines,'  FORMAT',@format,'  ;') if scalar @format;
    push(@lines,'  LABEL',@label,'  ;');
    push(@lines,'  INPUT',@input,'  ;');
    if ($strings) {
        # texts are written with \\ for a backslash, \n for a line break and \q for a double quote.
        # 'FF'x never occurs in UTF-8 text, so it can hold the backslashes while restoring:
        push(@lines,
            '  ARRAY _phx_chr _CHARACTER_;',
            '  DO _phx_i = 1 TO DIM(_phx_chr);',
            '    IF INDEX(_phx_chr{_phx_i}, \'\\\') > 0 THEN _phx_chr{_phx_i} = TRANWRD(TRANWRD(TRANWRD(TRANWRD(_phx_chr{_phx_i}, \'\\\\\', \'FF\'x), \'\\n\', \'0A\'x), \'\\q\', \'"\'), \'FF\'x, \'\\\');',
            '  END;',
            '  DROP _phx_i;',
        );
    }
    push(@lines,'DATALINES4;');
    return join("\n",@lines) . "\n";
}

sub _sas_escape_bytes {
    my ($bytes) = @_;
    $bytes =~ s/\\/\\\\/g;
    $bytes =~ s/\n/\\n/g;
    $bytes =~ s/"/\\q/g;
    return $bytes;
}

sub _sas_escape {
    # utf-8 bytes with \\, \n, \q escapes, no double quotes left, at most $sas_string_max_bytes - 2 long
    # (so a value with its quotes fits the record length). returns the escaped bytes, and whether it was cut.
    my ($value) = @_;
    my $bytes = _utf8($value);
    $bytes =~ s/\r\n?/\n/g;
    my $max = $sas_string_max_bytes - 2;
    my $escaped = _sas_escape_bytes($bytes);
    return ($escaped,0) if length($escaped) <= $max;
    my $length = 0;
    my $raw = 0;
    while ($raw < length($bytes)) {
        my $width = (substr($bytes,$raw,1) =~ /[\\\n"]/ ? 2 : 1);
        last if $length + $width > $max;
        $length += $width;
        $raw++;
    }
    return (_sas_escape_bytes(_truncate_bytes($bytes,$raw)),1);
}

sub _sas_token {
    my ($col,$value) = @_;
    my $type = $col->{type};
    if ($STRING eq $type) {
        return '""' unless defined $value;
        my ($escaped) = _sas_escape($value);
        return '"' . $escaped . '"';
    }
    return '.' unless defined $value;
    if ($DATE_TYPE eq $type) {
        return $value + $sas_epoch_days;
    } elsif ($DATETIME eq $type) {
        return $value + $sas_epoch_days * 86400;
    }
    return _format_number($value);
}

1;
