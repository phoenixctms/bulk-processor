package CTSMS::BulkProcessor::LoadConfig;
use strict;

## no critic

use Cwd qw();
use File::Spec qw();
use Scalar::Util qw(refaddr);

use CTSMS::BulkProcessor::Globals qw(
    $system_name
    $system_version
    $system_instance_label
    $local_fqdn
    $application_path
    $working_path
    $executable_path
    $cpucount
    $enablemultithreading
    $is_perl_debug
    $is_windows
    update_masterconfig
);

use CTSMS::BulkProcessor::Logging qw(
    getlogger
    configurationinfo
);

use CTSMS::BulkProcessor::LogError qw(
    fileerror
    configurationwarn
    configurationerror
);

use YAML qw();
$YAML::UseCode = 1;
use Config::Any qw();
use CTSMS::BulkProcessor::Utils qw(format_number trim);

require Exporter;
our @ISA = qw(Exporter);
our @EXPORT_OK = qw(
    load_config
    parse_yaml_text
    parse_regexp
    split_tuple
    get_secret
    $SIMPLE_CONFIG_TYPE
    $YAML_CONFIG_TYPE
    $ANY_CONFIG_TYPE
);

my $tuplesplitpattern = join('|',(quotemeta(','),quotemeta(';'),));

our $SIMPLE_CONFIG_TYPE = 1;
our $YAML_CONFIG_TYPE = 2;
our $ANY_CONFIG_TYPE = 3;

my $windows_config_ext_prefix = 'windows';
my $debug_config_ext_prefix = 'debug';

sub load_config {

    my ($configfile,$process_code,$configtype,$configparser_args,@process_code_args) = @_;

    my $is_master = 'CODE' ne ref $process_code;
    my $data;
    my $variant = $configfile;
    if (defined $configfile) {
        my @variants = ();
        if ($is_perl_debug) {
            push(@variants,_prefix_ext($configfile,$debug_config_ext_prefix));
        }
        if ($is_windows) {
            push(@variants,_prefix_ext($configfile,$windows_config_ext_prefix));
        }
        push(@variants,$configfile);
        my %dupes = ();
        while (not defined $data and ($variant = shift @variants)) {
            next if exists $dupes{$variant};
            $dupes{$variant} = 1;

            if (-e $variant) {
                $data = _parse_config($variant,$configtype,$configparser_args);
            } else {
                my @paths = ();
                my %path_dupes = ();
                my @search_paths = ($executable_path,$application_path);
                ($variant,$data) = _search_path($variant,$configtype,$configparser_args,\@search_paths,\@paths,\%path_dupes);
                @search_paths = ();
                if (not defined $data) {
                    if (index($executable_path,$application_path) > -1) {
                        my $module_path  = 'CTSMS/BulkProcessor/' . substr($executable_path,length($application_path));
                        push(@search_paths,map { eval{ Cwd::abs_path($_  . '/') . '/' . $module_path; }; } @INC);
                    }
                    push(@search_paths,map { eval{ Cwd::abs_path($_  . '/') . '/'; }; } @INC);
                    ($variant,$data) = _search_path($variant,$configtype,$configparser_args,\@search_paths,\@paths,\%path_dupes);
                }
            }
        }
        if (not defined $data) {
            configurationerror($configfile,'no ' . ($is_master ? 'master config' : 'config') . ' variant found',getlogger(__PACKAGE__));
        }
    } else {
        fileerror('no ' . ($is_master ? 'master config' : 'config') . ' file specified',getlogger(__PACKAGE__));
        return 0;
    }

    if ($is_master) {
        my %context = (
            data => $data,
            configfile => $variant,
            split_tuplecode => \&split_tuple,
            format_numbercode => \&format_number,
            parse_regexpcode => \&parse_regexp,
            configurationinfocode => \&configurationinfo,
            configurationwarncode => \&configurationwarn,
            configurationerrorcode => \&configurationerror,
            fileerrorcode => \&fileerror,
            simpleconfigtype => $SIMPLE_CONFIG_TYPE,
            yamlconfigtype => $YAML_CONFIG_TYPE,
            anyconfigtype => $ANY_CONFIG_TYPE,
            configlogger => getlogger(__PACKAGE__),
        );
        my ($result,$loadconfig_args,$postprocesscode) = update_masterconfig(%context);
        _splashinfo($variant);
        if (defined $loadconfig_args and 'ARRAY' eq ref $loadconfig_args) {
            foreach my $loadconfig_arg (@$loadconfig_args) {
                $result &= load_config(@$loadconfig_arg);
            }
        }
        if (defined $postprocesscode and 'CODE' eq ref $postprocesscode) {
            $result &= &$postprocesscode(%context);
        }
        return $result;
    } else {
        my $result = &$process_code($data,$variant,@process_code_args);
        configurationinfo('config file ' . $variant . ' loaded',getlogger(__PACKAGE__));
        return $result;
    }

}

sub _prefix_ext {
    my ($configfile,$ext_suffix) = @_;
    return $configfile unless $ext_suffix;
    if ($configfile =~ /\.([^\.]+)$/) {
        $configfile =~ s/\.([^\.]+)$/.$ext_suffix.$1/;
    } else {
        $configfile .= '.' . $ext_suffix;
    }
    return $configfile;
}

sub _search_path {

    my ($configfile,$configtype,$configparser_args,$search_paths,$paths,$dupes) = @_;
    my $data = undef;
    $dupes //= {};
    while (not defined $data and (my $path = shift @$search_paths)) {
        next if exists $dupes->{$path};
        push(@$paths,$path);
        $dupes->{$path} = 1;
        my $relative_configfile = $path . $configfile;
        if (-e $relative_configfile) {
            $configfile = $relative_configfile;
            $data = _parse_config($configfile,$configtype,$configparser_args);
        }
    }
    return ($configfile,$data);

}

sub _splashinfo {

    my ($configfile) = @_;
    configurationinfo($system_name . ' ' . $system_version . ' (' . $system_instance_label . ') [' . $local_fqdn . ']',getlogger(__PACKAGE__));
    configurationinfo('application path: ' . $application_path,getlogger(__PACKAGE__));
    configurationinfo('working path: ' . $working_path,getlogger(__PACKAGE__));
    configurationinfo($cpucount . ' cpu(s), multithreading ' . ($enablemultithreading ? 'enabled' : 'disabled'),getlogger(__PACKAGE__));
    configurationinfo('master config file ' . $configfile . ' loaded',getlogger(__PACKAGE__));
    configurationinfo('WARNING: running perl debug',getlogger(__PACKAGE__)) if $is_perl_debug;

}

sub _parse_config {
    my ($file,$configtype,$configparser_args) = @_;
    my $data;
    if (defined $configtype) {
        if ($configtype == $SIMPLE_CONFIG_TYPE) {
            $data = _parse_simple_config($file,$configparser_args);
        } elsif ($configtype == $YAML_CONFIG_TYPE) {
            $data = _parse_yaml_config($file,$configparser_args);
        } elsif ($configtype == $ANY_CONFIG_TYPE) {
            $data = _parse_any_config($file,$configparser_args);
        } else {
            $data = _parse_simple_config($file,$configparser_args);
        }
    } else {
        $data = _parse_simple_config($file,$configparser_args);
    }
    # YAML values are characters, simple config values bytes:
    return _resolve_secrets($data,$file,(defined $configtype and ($configtype == $YAML_CONFIG_TYPE or $configtype == $ANY_CONFIG_TYPE)));
}

# Secrets (passwords, API keys) kept out of the config files, as in ctsms (SecretStore): a value "secret:<name>"
# is replaced by the content of the file <name> below the directory given by the CTSMS_SECRETS environment
# variable (the same files ctsms reads), with one trailing line break dropped. A secret file must be a regular
# file that others cannot read or write, in a directory others cannot write (not checked on Windows).
# A missing or refused secret is a configuration error.

our $SECRET_REFERENCE_PREFIX = 'secret:';
my $secrets_path_variable = 'CTSMS_SECRETS';
my $secret_name_segment_pattern = qr/^[A-Za-z0-9_][A-Za-z0-9_.-]*$/;
my %secret_cache = (); # the value of a secret file, while it is unchanged

sub _resolve_secrets {
    my ($data,$file,$decode,$visited) = @_;
    # YAML aliases can share a mapping or point back to an enclosing one: each hash or array is resolved once
    $visited //= {};
    my $ref = ref $data;
    if ('HASH' eq $ref or 'ARRAY' eq $ref) {
        return $data if $visited->{refaddr($data)}++;
    }
    if ('HASH' eq $ref) {
        foreach my $key (keys %$data) {
            $data->{$key} = _resolve_secrets($data->{$key},$file,$decode,$visited);
        }
    } elsif ('ARRAY' eq $ref) {
        for (my $i = 0; $i < scalar @$data; $i++) {
            $data->[$i] = _resolve_secrets($data->[$i],$file,$decode,$visited);
        }
    } elsif (not $ref and defined $data and index($data,$SECRET_REFERENCE_PREFIX) == 0) {
        return _get_secret(substr($data,length($SECRET_REFERENCE_PREFIX)),$file,$decode);
    }
    return $data;
}

# a secret by a name only known at runtime (e.g. departments/<site name key>), with the same checks as a
# 'secret:<name>' value in a config file; dies (configurationerror) if it is missing or unsafe. Each call sees the
# current content (e.g. after ctsms updated the secret), the file is read again only if it changed:
sub get_secret {
    my ($name) = @_;
    return _get_secret($name,"secret '$name'",1);
}

sub _get_secret {
    my ($name,$file,$decode) = @_;
    my @segments = split(/\//,$name,-1);
    if (length($name) == 0 or grep { $_ !~ $secret_name_segment_pattern; } @segments) {
        configurationerror($file,"invalid secret name '$name': letters, digits, _ . - separated by /, no leading dot",getlogger(__PACKAGE__));
    }
    my $directory = $ENV{$secrets_path_variable};
    $directory = trim($directory) if defined $directory;
    if (not defined $directory or length($directory) == 0) {
        configurationerror($file,"secret '$name' referenced, but $secrets_path_variable is not set",getlogger(__PACKAGE__));
    }
    if (not File::Spec->file_name_is_absolute($directory)) {
        configurationerror($file,"$secrets_path_variable must be an absolute path: $directory",getlogger(__PACKAGE__));
    }
    if (not -d $directory) {
        configurationerror($file,"secrets directory $directory does not exist",getlogger(__PACKAGE__));
    }
    my $secret_file = File::Spec->catfile($directory,@segments);
    if (not $is_windows) {
        my $directory_mode = (stat($directory))[2];
        if ($directory_mode & 002) {
            configurationerror($file,"secrets directory $directory is writable by others",getlogger(__PACKAGE__));
        }
    }
    # the directories below the secrets directory (e.g. cron/): no symlinks (they could lead out of it), not writable by others
    for (my $i = 0; $i < $#segments; $i++) {
        my $sub_directory = File::Spec->catdir($directory,@segments[0..$i]);
        if (-l $sub_directory) {
            configurationerror($file,"secrets directory $sub_directory is a symlink",getlogger(__PACKAGE__));
        }
        if (not -d $sub_directory) {
            configurationerror($file,"secret '$name' not found in $directory",getlogger(__PACKAGE__));
        }
        if (not $is_windows and ((stat($sub_directory))[2] & 002)) {
            configurationerror($file,"secrets directory $sub_directory is writable by others",getlogger(__PACKAGE__));
        }
    }
    if (not -e $secret_file and not -l $secret_file) {
        configurationerror($file,"secret '$name' not found in $directory",getlogger(__PACKAGE__));
    }
    if (-l $secret_file or not -f _) {
        configurationerror($file,"secret $secret_file is not a regular file",getlogger(__PACKAGE__));
    }
    my @attributes = lstat($secret_file);
    if (not $is_windows) {
        my $mode = $attributes[2];
        if ($mode & 006) {
            configurationerror($file,"secret $secret_file is readable or writable by others (chmod o-rw)",getlogger(__PACKAGE__));
        }
    }
    # read again only if the file changed (device, inode, size, modification time), as ctsms does: ctsms replaces a
    # secret it updates (e.g. after a password change) by a new file, so a new inode
    my $cache_key = $secret_file . "\0" . ($decode ? 1 : 0);
    my $identity = join(':',map { $_ // ''; } @attributes[0,1,7,9]);
    my $cached = $secret_cache{$cache_key};
    return $cached->{value} if (defined $cached and $cached->{identity} eq $identity);
    local *SF;
    if (not open(SF, '<:raw', $secret_file)) {
        configurationerror($file,"cannot read secret $secret_file: $!",getlogger(__PACKAGE__));
    }
    local $/ = undef;
    # slurping an empty file gives '', undef is a read error:
    my $value = <SF>;
    my $error = $!;
    close(SF);
    if (not defined $value) {
        configurationerror($file,"cannot read secret $secret_file: $error",getlogger(__PACKAGE__));
    }
    $value =~ s/\015?\012\z//;
    if ($decode) {
        require Encode;
        $value = Encode::decode('UTF-8',$value);
    }
    $secret_cache{$cache_key} = { identity => $identity, value => $value, };
    return $value;
}

sub split_tuple {

    my $token = shift;
    return map { local $_ = $_; trim($_); } split(/$tuplesplitpattern/,$token);

}

sub parse_regexp {

    my ($token,$file) = @_;
    my $regexp = undef;
    my $result = 1;
    if (defined $token and length($token) > 0) {
        eval {
            $regexp = qr/$token/;
        };
        if ($@ or !defined $regexp) {
            configurationerror($file,'invalid pattern: ' . $@,getlogger(__PACKAGE__));
            $result = 0;
        }
    }
    return ($result,$regexp);

}

sub _parse_simple_config {

    my ($file,$configparser_args) = @_;

    my $config = {};
    local *CF;

    if (not open (CF, '<' . $file)) {
        fileerror('parsing simple format - cannot open file ' . $file . ': ' . $!,getlogger(__PACKAGE__));
        return $config;
    }

    read(CF, my $data, -s $file);
    close(CF);

    my @lines  = split(/\015\012|\012|\015/,$data);
    my $count  = 0;

    foreach my $line(@lines) {
        $count++;

        next if($line =~ /^\s*#/);
        next if($line !~ /^\s*\S+\s*=.*$/);

        my ($key,$value) = split(/=/,$line,2);

        # Remove whitespaces at the beginning and at the end

        $key   =~ s/^\s+//g;
        $key   =~ s/\s+$//g;
        $value =~ s/^\s+//g;
        $value =~ s/\s+$//g;

        if (exists $config->{$key}) {
            configurationwarn($file,'parsing simple format - parameter ' . $key . ' defined twice in line ' . $count,getlogger(__PACKAGE__));
        }

        $config->{$key} = $value;

    }

    return $config;

}

# A YAML text from elsewhere than a config file (e.g. the signup settings saved in ctsms), with its secret:<name>
# values resolved. Plain data only: no code (YAML::UseCode, set above for the config files) and no blessed objects,
# as the text is not under the control of the host the app runs on. Dies if it is invalid.
sub parse_yaml_text {

    my ($text,$source) = @_;
    my $data;
    {
        local $YAML::UseCode = 0;
        local $YAML::LoadCode = 0;
        local $YAML::LoadBlessed = 0;
        $data = YAML::Load($text);
    }
    return _resolve_secrets($data,$source,1);

}

sub _parse_yaml_config {

    my ($file,$configparser_args) = @_;

    my $config = undef;
    eval {
        $config = YAML::LoadFile($file);
    };
    if ($@) {
        configurationerror($file,'parsing yaml format - error: ' . $@,getlogger(__PACKAGE__));
    }

    return $config;

}

sub _parse_any_config {

    my ($file,$configparser_args) = @_;

    my $config = undef;
    eval {
        $config = Config::Any->load_files( { files => [ $file ], (defined $configparser_args ? %$configparser_args : ()) } );
    };
    if ($@) {
        configurationerror($file,'parsing any format - error: ' . $@,getlogger(__PACKAGE__));
    }

    return $config;

}

1;
