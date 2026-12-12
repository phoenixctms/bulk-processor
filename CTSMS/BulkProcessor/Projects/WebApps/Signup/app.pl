#!C:\Perl\bin\perl.exe

use strict;

## no critic

use File::Basename;
use Cwd;
use lib Cwd::abs_path(File::Basename::dirname(__FILE__) . '/../../../../../');

use CTSMS::BulkProcessor::Globals qw(
    $logfile_path
    $system_abbreviation
);

use CTSMS::BulkProcessor::Projects::WebApps::Signup::Settings qw(
    update_settings

    $dancer_sessions_path
    $dancer_environment
    $default_language_code
    $dancer_maketext_options

    $defaultsettings
    $defaultconfig
);
use CTSMS::BulkProcessor::Logging qw(
    init_log
);
use CTSMS::BulkProcessor::LogError qw();

use CTSMS::BulkProcessor::LoadConfig qw(
    load_config
    $SIMPLE_CONFIG_TYPE
    $YAML_CONFIG_TYPE
    $ANY_CONFIG_TYPE
);

use Dancer qw();

use Dancer::SharedData qw();
*Dancer::SharedData::reset_sessions = sub {
    eval {
        Dancer::SharedData->sessions(undef); # n/a in Dancer 1.3202
    };
    #undef $Dancer::SharedData::_sessions;  
};

use JSON;
use Scalar::Util qw(blessed);

BEGIN {
    my $orig_session = \&Dancer::session;
    no warnings 'redefine';

    # Create a customized JSON object
    my $json = JSON->new->allow_nonref(1)->allow_blessed(1)->convert_blessed(1);

    *Dancer::session = sub {
        return $orig_session->() if @_ == 0;

        my ($key, $value) = @_;

        # Reading from the session
        if (@_ == 1) {
            my $raw = $orig_session->($key);
            if (defined $raw && !ref($raw) && $raw =~ /^[\[\{]/) {
                return eval { $json->decode($raw) } || $raw;
            }
            return $raw;
        }

        # Writing to the session
        if (@_ == 2) {
            if (ref $value) {
                my $to_serialize = $value;
                
                # If it's a blessed Perl object, extract the underlying raw hash
                if (blessed($value)) {
                    # Copy the blessed hash into a standard, unblessed hash
                    $to_serialize = { %$value } if "$value" =~ /=HASH/;
                }
                
                return $orig_session->($key, $json->encode($to_serialize));
            } else {
                return $orig_session->($key, $value);
            }
        }

        return $orig_session->(@_);
    };
}

use CTSMS::BulkProcessor::Projects::WebApps::Signup::Utils qw(
    get_template
    get_error
);

use CTSMS::BulkProcessor::Projects::WebApps::Signup::Controller::End;
use CTSMS::BulkProcessor::Projects::WebApps::Signup::Controller::Inquiry;
use CTSMS::BulkProcessor::Projects::WebApps::Signup::Controller::Trial;
use CTSMS::BulkProcessor::Projects::WebApps::Signup::Controller::Contact;
use CTSMS::BulkProcessor::Projects::WebApps::Signup::Controller::Proband;
use CTSMS::BulkProcessor::Projects::WebApps::Signup::Controller::Start;
use CTSMS::BulkProcessor::Projects::WebApps::Signup::Controller::AutoComplete;
use CTSMS::BulkProcessor::Projects::WebApps::Signup::Controller::File;

#All you need to do is set up the following route as the last route:
Dancer::any(qr{.*},sub {

    return get_template('404',
        script_names => '404',
        style_names => '404',
        js_model => {
            apiError => get_error(1),

        },
    );
});

if (init()) {
    Dancer::start();

} else {

    exit(1);
}

sub init {

    $CTSMS::BulkProcessor::LogError::cli = 0;

    #$CTSMS::BulkProcessor::Globals::is_perl_debug = 1;

    my $configfile = Cwd::abs_path(File::Basename::dirname(__FILE__) . '/' . $defaultconfig);
    my $settingsfile = Cwd::abs_path(File::Basename::dirname(__FILE__) . '/' . $defaultsettings);
    my $result = load_config($configfile);
    init_log();
    $result &= load_config($settingsfile,\&update_settings,$YAML_CONFIG_TYPE);
    # the signup settings saved in ctsms, on top of settings.yml, then checked again with the requests:
    CTSMS::BulkProcessor::Projects::WebApps::Signup::Settings::refresh_ctsms_settings(1) if $result;
    Dancer::hook(before => sub {
        CTSMS::BulkProcessor::Projects::WebApps::Signup::Settings::refresh_ctsms_settings();
    });
    # security headers of every response: routes, error pages, and files of public/ if this app serves them itself
    foreach my $hook ('after','after_error_render','after_file_render') {
        Dancer::hook($hook => sub {
            CTSMS::BulkProcessor::Projects::WebApps::Signup::Utils::apply_security_headers(@_);
        });
    }
    Dancer::set('environment',$dancer_environment);

    Dancer::set('confdir', Cwd::abs_path(File::Basename::dirname(__FILE__)));
    Dancer::set('envdir', Cwd::abs_path(File::Basename::dirname(__FILE__)));
    Dancer::set('appdir', Cwd::abs_path(File::Basename::dirname(__FILE__)));
    Dancer::set('views', Cwd::abs_path(File::Basename::dirname(__FILE__) . '/views/'));

    Dancer::set('public', Cwd::abs_path(File::Basename::dirname(__FILE__) . '/public/'));
    Dancer::set('session_dir', $dancer_sessions_path);
    Dancer::set('session_name', $system_abbreviation . '.session');

    Dancer::set('log_path', $logfile_path);
    Dancer::set('logger', 'console'); #we dont see i18n init errors yet otherwise..

    Dancer::config->{plugins}->{I18N}->{directory} = 'i18n';
    Dancer::config->{plugins}->{I18N}->{lang_default} = $default_language_code;
    Dancer::config->{plugins}->{I18N}->{name_param} = 'lang';
    Dancer::config->{plugins}->{I18N}->{name_session} = 'lang';
    Dancer::config->{plugins}->{I18N}->{maketext_options} = $dancer_maketext_options;

    $result &= eval {
        require Dancer::Plugin::I18N;
        # after the plugin's hook, which sets the requested language: only a language of the selected site
        # (its credentials) can be used
        Dancer::hook(before => sub {
            CTSMS::BulkProcessor::Projects::WebApps::Signup::Utils::apply_site_lang();
        });

        return 1;
    };

    return $result;

}
