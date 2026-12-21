package CTSMS::BulkProcessor::Projects::ETL::Unit;
use strict;

## no critic

require Exporter;
our @ISA = qw(Exporter);
our @EXPORT_OK = qw(
    get_unit_colname
    get_unit_value
    append_unit_columns
    get_value_unit_fieldname
);

# the unit of the values of an input field with units: the column "<column name of the value>_unit" with the
# value (code) of the unit. there is no such column if the field has no units, or ctsms does not support units.

my $unit_colname_suffix = '_unit';

sub get_unit_colname {
    my ($colname) = @_;
    return $colname . $unit_colname_suffix;
}

sub get_unit_value {
    # the code of the unit stored with a value, undef if there is none
    my ($value) = @_;
    return undef unless (defined $value and defined $value->{id} and defined $value->{unit});
    return $value->{unit}->{value};
}

sub get_value_unit_fieldname {
    # the column of the unit in the vertical tables. the other columns can have that name already, e.g. a proband list
    # attribute by its external id, or a proband column by the settings.
    my ($prefix,@fieldnames) = @_;
    my %fieldnames = map { lc($_) => 1; } @fieldnames;
    my $fieldname = get_unit_colname('value');
    $fieldname = $prefix . $fieldname while exists $fieldnames{$fieldname};
    return $fieldname;
}

sub append_unit_columns {
    # exports get a column of its own for the unit, next to that of the value. imports read it with the column
    # of the value. a field that has the column name of the unit already is left alone, also one of the $reserved_colnames.
    my ($columns,$get_field_code,$import,$warn_code,$reserved_colnames) = @_;
    my %colnames = map { $_ => 1; } ((map { $_->{colname}; } @$columns),@{$reserved_colnames // []});
    my @result = ();
    foreach my $column (@$columns) {
        push(@result,$column);
        next if ($column->{unit} or not &$get_field_code($column)->has_units());
        my $unit_colname = get_unit_colname($column->{colname});
        if (exists $colnames{$unit_colname}) {
            &$warn_code("no column for the unit of $column->{colname}, there is already a column $unit_colname") if $warn_code;
            next;
        }
        $colnames{$unit_colname} = 1;
        if ($import) {
            $column->{unit_colname} = $unit_colname;
        } else {
            push(@result,{ %$column, colname => $unit_colname, value_colname => $column->{colname}, unit => 1, });
        }
    }
    return @result;
}

1;
