package CTSMS::BulkProcessor::Projects::WebApps::Signup::Utils;
use strict;

## no critic

use DateTime qw();
use DateTime::Format::Strptime qw();

use MIME::Base64 qw(encode_base64);
use utf8;
use Encode qw(encode_utf8);

use HTTP::Status qw();

use Storable qw(dclone);
use Scalar::Util qw(reftype);

use CTSMS::BulkProcessor::ConnectorPool qw(
    get_ctsms_restapi
);
use CTSMS::BulkProcessor::Globals qw(
    $ctsmsrestapi_path
);
use CTSMS::BulkProcessor::Projects::WebApps::Signup::Settings qw(
    get_ctsms_site_lang_restapi
    get_ctsms_site_lang
    get_ctsms_site_langs
    $ctsms_sites
    $default_site
    $decimal_point
    $system_timezone
    $default_timezone
    $convert_timezone
    $default_date_format
    $default_decimal_separator
    $google_maps_api_url
    $language_menu
    $ctsms_base_uri
    $google_site_verification
    $favicon
    $content_security_policy
    $rest_api_jwt_reissue_on_ajax
    $input_field_file_size_limit
);
use CTSMS::BulkProcessor::Calendar qw(
    split_datetime
    split_date
    split_time
    check_date
    check_time
);

use CTSMS::BulkProcessor::Utils qw(
    zerofill
);

use CTSMS::BulkProcessor::Array qw(contains);

use CTSMS::BulkProcessor::RestConnector qw(
    jwt_needs_refresh
);

require Exporter;
our @ISA = qw(Exporter);
our @EXPORT_OK = qw(
    json_response
    json_error
    to_json_safe
    to_json_base64
    save_params
    get_restapi
    get_ctsms_baseuri
    get_restapi_uri
    get_rest_api_jwt
    issue_jwt
    $restapi
    get_site
    get_site_name
    get_site_langs
    apply_site_lang
    get_site_options
    get_site_option
    get_template
    apply_security_headers
    apply_lwp_file_response
    create_jpeg_thumbnail
    get_navigation_options
    set_error
    add_error_data
    get_error
    clear_error
    date_ui_to_iso
    date_ui_to_json
    date_iso_to_ui
    time_ui_to_iso
    time_ui_to_json
    time_iso_to_ui
    datetime_ui_to_iso
    datetime_ui_to_json
    datetime_iso_to_ui
    get_input_timezone
    get_paginated_response
    get_page_index
    get_filter
    check_done
    check_prev
    $id_separator_string
    sanitize_decimal
    sanitize_integer
    get_lang
    get_input_field_file_size_limit
);

use CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::Trial qw();
use CTSMS::BulkProcessor::RestRequests::ctsms::shared::ToolsService::Login qw();
use CTSMS::BulkProcessor::RestRequests::ctsms::shared::ToolsService::InputFieldValueFileUploadSizeLimit qw();

our $restapi = \&get_restapi;

our $id_separator_string = ',';

my $dt_timeformat = '%H:%M';

sub _get_dt_dateformat {
    my $site = shift;
    $site //= get_site();
    my $format = ($site ? $site->{date_format} : $default_date_format);
    $format =~ s/yyyy/%Y/;
    $format =~ s/dd/%d/;
    $format =~ s/MM/%m/;
    return $format;
}

sub _get_dt_timeformat {
    my $site = shift;
    return '%H:%M';
}

sub _get_dt_datetimeformat {
    my $site = shift;
    return _get_dt_dateformat($site) . ' ' . _get_dt_timeformat($site);
}

sub get_input_timezone {
    my $site = shift;
    $site //= get_site();
    return ($site ? $site->{timezone} : $default_timezone);
}

sub date_ui_to_iso {
    my ($ui_date,$is_user_timezone,$error_code) = @_;
    return undef if (not defined $ui_date or length($ui_date) == 0);
    my $site = get_site();
    my $parser = DateTime::Format::Strptime->new(
        pattern => _get_dt_dateformat($site),
        (defined $error_code ? (on_error => $error_code) : ()),
        strict => 1,
        time_zone => (($convert_timezone and $is_user_timezone) ? get_input_timezone($site) : $system_timezone),
    );
    my $dt = $parser->parse_datetime($ui_date);
    if ($dt) {
        if ($convert_timezone and $is_user_timezone) {
            $dt->set_time_zone($system_timezone);
        }
        return $dt->ymd . ' 00:00:00';
    }
    return undef;
}

sub date_ui_to_json {
    my ($ui_date,$is_user_timezone,$error_code) = @_;
    return undef if (not defined $ui_date or length($ui_date) == 0);
    my $site = get_site();
    my $parser = DateTime::Format::Strptime->new(
        pattern => _get_dt_dateformat($site),
        (defined $error_code ? (on_error => $error_code) : ()),
        strict => 1,
        time_zone => (($convert_timezone and $is_user_timezone) ? get_input_timezone($site) : $system_timezone),
    );
    my $dt = $parser->parse_datetime($ui_date);
    if ($dt) {
        if ($convert_timezone and $is_user_timezone) {
            $dt->set_time_zone($system_timezone);
        }
        return $dt->ymd . ' 00:00';
    }
    return undef;
}

sub date_iso_to_ui {
    my ($iso_date,$is_user_timezone) = @_;
    return '' if (not defined $iso_date or length($iso_date) == 0);
    my ($date,$time) = split_datetime($iso_date);
    my ($y,$M,$d) = split_date($date);
    my $dt = DateTime->new(
        year       => $y,
        month      => $M,
        day        => $d,
        time_zone  => $system_timezone,
    );
    my $site = get_site();
    if ($convert_timezone and $is_user_timezone) {
        $dt->set_time_zone(get_input_timezone($site));
    }
    return $dt->strftime(_get_dt_dateformat($site));
}

sub time_ui_to_iso {
    my ($ui_time,$is_user_timezone,$error_code) = @_;
    return undef if (not defined $ui_time or length($ui_time) == 0);
    my $site = get_site();
    my $parser = DateTime::Format::Strptime->new(
        pattern => '%Y-%m-%d ' . _get_dt_timeformat($site),
        (defined $error_code ? (on_error => $error_code) : ()),
        strict => 1,
        time_zone => (($convert_timezone and $is_user_timezone) ? get_input_timezone($site) : $system_timezone),
    );
    my $dt = $parser->parse_datetime('1970-01-01 ' . $ui_time);
    if ($dt) {
        if ($convert_timezone and $is_user_timezone) {
            $dt->set_time_zone($system_timezone);
        }
        return ($dt->ymd . ' ' . $dt->hms);
    }
    return undef;
}

sub time_ui_to_json {
    my ($ui_time,$is_user_timezone,$error_code) = @_;
    return undef if (not defined $ui_time or length($ui_time) == 0);
    my $site = get_site();
    my $parser = DateTime::Format::Strptime->new(
        pattern => '%Y-%m-%d ' . _get_dt_timeformat($site),
        (defined $error_code ? (on_error => $error_code) : ()),
        strict => 1,
        time_zone => (($convert_timezone and $is_user_timezone) ? get_input_timezone($site) : $system_timezone),
    );
    my $dt = $parser->parse_datetime('1970-01-01 ' . $ui_time);
    if ($dt) {
        if ($convert_timezone and $is_user_timezone){
            $dt->set_time_zone($system_timezone);
        }
        return ($dt->ymd . ' ' . zerofill($dt->hour,2) . ':' . zerofill($dt->minute,2));
    }
    return undef;
}

sub time_iso_to_ui {
    my ($iso_time,$is_user_timezone) = @_;
    return '' if (not defined $iso_time or length($iso_time) == 0);
    my ($date,$time) = split_datetime($iso_time);
    my ($h,$m,$s) = split_time($time);
    my $dt = DateTime->new(
        year       => 1970,
        month      => 1,
        day        => 1,
        hour       => $h,
        minute     => $m,
        second     => $s,
        time_zone  => $system_timezone,
    );
    my $site = get_site();
    if ($convert_timezone and $is_user_timezone) {
        $dt->set_time_zone(get_input_timezone($site));
    }
    return (zerofill($dt->hour,2) . ':' . zerofill($dt->minute,2));
}

sub datetime_ui_to_iso {
    my ($ui_date,$ui_time,$is_user_timezone,$error_code) = @_;
    return undef if (not defined $ui_date or length($ui_date) == 0);
    return undef if (not defined $ui_time or length($ui_time) == 0);
    my $site = get_site();
    my $parser = DateTime::Format::Strptime->new(
        pattern => _get_dt_datetimeformat($site),
        (defined $error_code ? (on_error => $error_code) : ()),
        strict => 1,
        time_zone => (($convert_timezone and $is_user_timezone) ? get_input_timezone($site) : $system_timezone),
    );
    my $dt = $parser->parse_datetime($ui_date . ' ' . $ui_time);
    if ($dt) {
        if ($convert_timezone and $is_user_timezone) {
            $dt->set_time_zone($system_timezone);
        }
        return ($dt->ymd . ' ' . $dt->hms);
    }
    return undef;
}

sub datetime_ui_to_json {
    my ($ui_date,$ui_time,$is_user_timezone,$error_code) = @_;
    return undef if (not defined $ui_date or length($ui_date) == 0);
    return undef if (not defined $ui_time or length($ui_time) == 0);
    my $site = get_site();
    # for the field calculation, which takes timestamps in the system time zone.
    # the ui value of a user time zone field is a wall clock time of the site in both modes:
    # converted by datetime_iso_to_ui with $convert_timezone, by ctsms (?tz=) without.
    my $parser = DateTime::Format::Strptime->new(
        pattern => _get_dt_datetimeformat($site),
        (defined $error_code ? (on_error => $error_code) : ()),
        strict => 1,
        time_zone => ($is_user_timezone ? get_input_timezone($site) : $system_timezone),
    );
    my $dt = $parser->parse_datetime($ui_date . ' ' . $ui_time);
    if ($dt) {
        if ($is_user_timezone) {
            $dt->set_time_zone($system_timezone);
        }
        return ($dt->ymd . ' ' . zerofill($dt->hour,2) . ':' . zerofill($dt->minute,2));
    }
    return undef;
}

sub datetime_iso_to_ui {
    my ($iso_datetime,$is_user_timezone) = @_;
    return ('','') if (not defined $iso_datetime or length($iso_datetime) == 0);
    my ($date,$time) = split_datetime($iso_datetime);
    my ($y,$M,$d) = split_date($date);
    my ($h,$m,$s) = split_time($time);
    my $dt = DateTime->new(
        year       => $y,
        month      => $M,
        day        => $d,
        hour       => $h,
        minute     => $m,
        second     => $s,
        time_zone  => $system_timezone,
    );
    my $site = get_site();
    if ($convert_timezone and $is_user_timezone) {
        $dt->set_time_zone(get_input_timezone($site));
    }
    return ($dt->strftime(_get_dt_dateformat($site)), zerofill($dt->hour,2) . ':' . zerofill($dt->minute,2));
}

sub json_response {
    my $data = shift;
    Dancer::content_type('application/json');
    Dancer::headers('Cache-Control', 'no-cache,no-store');
    # Push RestApi JWT with session-extending AJAX. Opt-in always-reissue (rest_api_jwt_reissue_on_ajax);
    # default: renew only if it could expire before the session, or if the page reports that it was refused. Page render + FieldCalculation handleInit always issue_jwt separately.
    my $rest_api_jwt = ($rest_api_jwt_reissue_on_ajax or Dancer::request->header('X-Rest-Api-Jwt-Refused')) ? issue_jwt() : get_rest_api_jwt();
    if (defined $rest_api_jwt && length($rest_api_jwt) > 0) {
        Dancer::headers('X-Rest-Api-Jwt', $rest_api_jwt);
    }
    return Dancer::to_json($data,{ allow_blessed => 1, convert_blessed => 1 });
}

sub json_error {
    Dancer::status(shift);
    my $forward = shift;
    my $respose_data = { msgs => set_error(@_), };
    if ($forward) {
        $respose_data->{forward} = Dancer::uri_for($forward);
    } else {
        clear_error();
    }
    return json_response($respose_data);

}

sub to_json_safe {
    my $data = shift;
    return Dancer::to_json($data,{ allow_blessed => 1, convert_blessed => 1, pretty => 0 });
}

sub to_json_base64 {
    my $data = shift;
    my $json = to_json_safe($data);
    return encode_base64(utf8::is_utf8($json) ? encode_utf8($json) : $json,'');
}

sub _save_param {
    my ($result,$params,$param_name) = @_;
    if (not exists $result->{$param_name}) {
        Dancer::session($param_name,$params->{$param_name});
        $result->{$param_name} = $params->{$param_name};
    }
}

sub save_params {
    my @params_to_save = @_;
    my $params = Dancer::params();
    my $result = {};
    foreach my $param (@params_to_save) {
        if ('HASH' eq ref $param or 'Regexp' eq ref $param) {
            my $name_regexp;
            my $regexp_match_cb;
            if ('Regexp' eq ref $param) {
                $name_regexp = $param;
            } else {
                $name_regexp = $param->{regexp};
                $regexp_match_cb = $param->{match_cb};
            }
            foreach my $param_name (sort keys %$params) {
                if (my @captures = $param_name =~ $name_regexp) {
                    if ('CODE' eq ref $regexp_match_cb) {
                        if (&$regexp_match_cb($param_name,$params->{$param_name},@captures)) {
                            _save_param($result,$params,$param_name);
                        }
                    } else {
                        _save_param($result,$params,$param_name);
                    }
                }
            }
        } else {
            _save_param($result,$params,$param);
        }
    }

    return $result;
}

sub get_restapi {
    return get_ctsms_site_lang_restapi(get_site_name(), get_lang());
}

my %file_size_limits = (); # site name -> [ limit, retrieved at ]
my $file_size_limit_ttl = 600;

sub get_input_field_file_size_limit {
    # the max. size (bytes) of a FILE inquiry upload: the ctsms limit for FILE values, capped by the
    # input_field_file_size_limit setting. undef if there is no limit.
    my $site_name = get_site_name();
    my $cached = $file_size_limits{$site_name};
    unless ($cached and time() - $cached->[1] < $file_size_limit_ttl) {
        my $limit;
        eval {
            $limit = CTSMS::BulkProcessor::RestRequests::ctsms::shared::ToolsService::InputFieldValueFileUploadSizeLimit::get_input_field_value_file_upload_size_limit(get_restapi());
        };
        if ($@) {
            # no limit but the setting, retried after a minute
            Dancer::error('failed to retrieve the input field value file upload size limit: ' . $@);
            $limit = undef;
            $cached = [ $limit, time() - $file_size_limit_ttl + 60 ];
        } else {
            $cached = [ $limit, time() ];
        }
        $file_size_limits{$site_name} = $cached;
    }
    my $limit = $cached->[0];
    if (defined $input_field_file_size_limit and (not defined $limit or $input_field_file_size_limit < $limit)) {
        $limit = $input_field_file_size_limit;
    }
    return $limit;
}

sub get_site_name {
    my $site_name = Dancer::session('site');
    if ($site_name) {
        if (exists $ctsms_sites->{$site_name}) {
            return $site_name;
        }
    }
    return $default_site;
}

sub get_lang {
    return Dancer::Plugin::I18N::language_tag();
    #my $lang = Dancer::Plugin::I18N::localize('lang');
    #if ($lang) {
    #    return $lang;
    #} else {
    #    die('no or empty lang in .po');
    #}
}

my %native_lang_labels = (); # language tag -> lang_label of its .po file (the language's name in that language)

sub _get_native_lang_label {
    my $lang_tag = shift;
    unless (exists $native_lang_labels{$lang_tag}) {
        my $label;
        eval {
            # a handle of that language, not the request's one (Dancer::Plugin::I18N::languages would switch the
            # language of the request)
            my $handle = Dancer::Plugin::I18N::I18N->get_handle($lang_tag);
            $label = $handle->maketext('lang_label') if ($handle and $handle->language_tag eq $lang_tag);
        };
        $native_lang_labels{$lang_tag} = ((defined $label and length($label) and $label ne 'lang_label') ? $label : undef);
    }
    return $native_lang_labels{$lang_tag};
}

my %site_langs_warned = (); # site name -> 1: warned that none of its credential languages is installed

# the languages that can be selected: the installed ones (.po files) that the selected site has credentials for (each
# language needs its own ctsms account). A site without credentials offers all installed ones; a site whose credential
# languages are all not installed none (a misconfiguration, logged).
sub get_site_langs {
    my $site_name = shift // get_site_name();
    my $installed_languages = Dancer::Plugin::I18N::installed_languages() // {};
    my $credential_langs = get_ctsms_site_langs($site_name);
    return [ sort keys %$installed_languages ] unless @$credential_langs;
    my @langs = grep { exists $installed_languages->{$_}; } @$credential_langs;
    if (not @langs and not $site_langs_warned{$site_name}) {
        Dancer::warning("site $site_name: no .po file for its credential languages " . join(', ', @$credential_langs));
        $site_langs_warned{$site_name} = 1;
    }
    return \@langs;
}

# makes the language of the request one that the selected site has: the selected one (parameter or session; the site
# may have changed since another one had to be used), else the current one, else the first of the browser's languages,
# if the site has it, else default_language_code, else the site's first one. Called for each request (after the I18N
# plugin set the language) and when the site changes.
sub apply_site_lang {
    my $site_langs = get_site_langs();
    my $lang = get_lang();
    return $lang unless @$site_langs; # none of the site's languages is installed: unchanged
    my %site_langs = map { $_ => 1; } @$site_langs;
    foreach my $candidate (Dancer::params()->{'lang'}, Dancer::session('lang'), $lang,
            @{[ @{Dancer::Plugin::I18N::languages() // []} ]}) {
        next unless (defined $candidate and length($candidate));
        my $tag = lc($candidate);
        $tag =~ s/[-_].*$//;
        next unless $site_langs{$tag};
        Dancer::Plugin::I18N::languages($tag) if $tag ne $lang;
        return $tag;
    }
    my $site_lang = get_ctsms_site_lang(get_site_name(),$lang);
    $site_lang = $site_langs->[0] unless $site_langs{$site_lang};
    Dancer::debug("language $lang not available for site " . get_site_name() . ", using $site_lang");
    Dancer::Plugin::I18N::languages($site_lang);
    return $site_lang;
}

sub _get_lang_options {
    my $installed_languages = Dancer::Plugin::I18N::installed_languages();
    my @result = ();
    foreach my $lang_tag (@{get_site_langs()}) {
        # the language's own name (lang_label of its .po file), else the English one
        my $lang_label = _get_native_lang_label($lang_tag) || $installed_languages->{$lang_tag};
        push(@result,{ lang => $lang_tag, lang_label => $lang_label });
    }
    return \@result;
}

# the sites listed on the start page: all but the ones with hidden: 1, which work as the others (ePRO and beacon
# links, a site selected before) but cannot be picked on the start page
sub get_site_options {
    my @result = map { get_site_option($_); } grep { not $ctsms_sites->{$_}->{hidden}; } sort keys %$ctsms_sites;
    return \@result;
}

sub get_site_option {
    my $site_name = shift;

    my $lang = Dancer::Plugin::I18N::localize('lang');
    my $selected_site_name = get_site_name();
    $site_name //= $selected_site_name;
    my $site = $ctsms_sites->{$site_name};
    my $site_lang = get_ctsms_site_lang($site_name,$lang);

    my $site_label = Dancer::Plugin::I18N::localize($site->{label}) || $site_name;
    my $description;
    $description = Dancer::Plugin::I18N::localize($site->{description}) if $site->{description};
    my $department = ((reftype($site->{department}) // '') eq 'HASH') ? $site->{department} : undef;
    my $department_name = ($department and (reftype($department->{name}) // '') eq 'HASH') ? $department->{name} : undef;
    my $department_label = (($department_name and exists $department_name->{$site_lang}) ? $department_name->{$site_lang} : undef)
        || (($department and exists $department->{nameL10nKey}) ? $department->{nameL10nKey} : undef);
    my $trial_department = ((reftype($site->{trial_department}) // '') eq 'HASH') ? $site->{trial_department} : undef;
    my $trial_department_name = ($trial_department and (reftype($trial_department->{name}) // '') eq 'HASH') ? $trial_department->{name} : undef;
    my $trial_department_label = (($trial_department_name and exists $trial_department_name->{$site_lang}) ? $trial_department_name->{$site_lang} : undef)
        || (($trial_department and exists $trial_department->{nameL10nKey}) ? $trial_department->{nameL10nKey} : undef);
    my $trial_count;
    eval {
        my $p = { page_size => 0, };
        my $trials = CTSMS::BulkProcessor::RestRequests::ctsms::trial::TrialService::Trial::get_signup_list(
            ($trial_department and exists $trial_department->{id}) ? $trial_department->{id} : undef,
            $p,
            undef,
            undef,$restapi);
        $trial_count = $p->{total_count};
    };
    return {
        site => $site_name,
        default => ($site->{default} ? \1 : \0),
        selected => ($selected_site_name eq $site_name ? \1 : \0),
        label => $site_label,
        description => $description,
        departmentLabel => $department_label,
        departmentId => (($department and exists $department->{id}) ? $department->{id} : undef),
        trialDepartmentLabel => $trial_department_label,
        trialCount => $trial_count,
        latitude => $site->{default_geolocation_latitude},
        longitude => $site->{default_geolocation_longitude},
        showMap => ($site->{show_map} ? \1 : \0),
        trialSignup => ($site->{trial_signup} ? \1 : \0),
        register => ($site->{register} ? \1 : \0),
    };

}

sub get_site {
    return dclone($ctsms_sites->{get_site_name()});
}

sub get_navigation_options {

    my ($label,$path,$previous_navigation_options,$next_navigation_options) = @_;
    my @result = ();
    if ('CODE' eq ref $previous_navigation_options) {
        $previous_navigation_options = &$previous_navigation_options();
    }
    if ('ARRAY' eq ref $previous_navigation_options) {
        foreach my $previous_navigation_options (@$previous_navigation_options) {
             push(@result,$previous_navigation_options);
        }
    }
    my $url;
    $url = (Dancer::uri_for($path) . '?ts=' . time()) if $path;
    push(@result,{ label => $label, url => $url });
    if ('CODE' eq ref $next_navigation_options) {
        $next_navigation_options = &$next_navigation_options();
    }
    if ('ARRAY' eq ref $next_navigation_options) {
        foreach my $next_navigation_options (@$next_navigation_options) {
             push(@result,$next_navigation_options);
        }
    }
    return \@result;

}

sub apply_lwp_file_response {
    my ($lwp_response, $filename, $for_download) = @_;
    my $response = Dancer::SharedData->response;
    $response->status($lwp_response->code);
    $response->content($lwp_response->content);
    $response->content_type($lwp_response->content_type);

    my $content_disposition = ($for_download ? 'attachment' : 'inline');
    if (defined $filename and length($filename) > 0) {
        # ASCII filename plus the UTF-8 filename* (RFC 6266), like the ctsms file download endpoints
        (my $ascii_filename = $filename) =~ s/[^\x20\x21\x23-\x5b\x5d-\x7e]/_/g;
        $content_disposition .= '; filename="' . $ascii_filename . '"';
        $content_disposition .= "; filename*=UTF-8''" . join('', map { /[A-Za-z0-9!#\$&+.^_`|~-]/ ? $_ : sprintf('%%%02X', ord($_)); } split(//, encode_utf8($filename)));
    }
    $response->header("Content-Disposition", $content_disposition);
    $response->header("X-Content-Type-Options", 'nosniff');
    return $response;
}

# images with more pixels per side are not decoded for thumbnails, like the bounded decoding of ctsms
my $thumbnail_max_source_dimension = 4096;

sub _get_image_dimensions {
    # format, width and height from the header of a png, gif or jpeg image, without decoding it
    my ($data) = @_;
    return () unless defined $data;
    if (length($data) >= 24 and substr($data,0,8) eq "\x89PNG\r\n\x1a\n" and substr($data,12,4) eq 'IHDR') {
        return ('png',unpack('NN',substr($data,16,8)));
    } elsif (length($data) >= 10 and substr($data,0,6) =~ /^GIF8[79]a$/) {
        return ('gif',unpack('vv',substr($data,6,4)));
    } elsif (length($data) >= 4 and substr($data,0,2) eq "\xff\xd8") {
        my $pos = 2;
        while ($pos + 4 <= length($data)) {
            return () unless ord(substr($data,$pos,1)) == 0xff;
            my $marker = ord(substr($data,$pos + 1,1));
            if ($marker == 0xff) {
                $pos++;
            } elsif ($marker == 0x01 or ($marker >= 0xd0 and $marker <= 0xd7)) {
                $pos += 2;
            } elsif ($marker == 0xd9 or $marker == 0xda) {
                return ();
            } else {
                my $length = unpack('n',substr($data,$pos + 2,2));
                if ($marker >= 0xc0 and $marker <= 0xcf and $marker != 0xc4 and $marker != 0xc8 and $marker != 0xcc) {
                    return () if $pos + 9 > length($data);
                    my ($height,$width) = unpack('nn',substr($data,$pos + 5,4));
                    return ('jpeg',$width,$height);
                }
                $pos += 2 + $length;
            }
        }
    }
    return ();
}

sub create_jpeg_thumbnail {
    # a re-encoded jpeg of max. $max_width x $max_height (aspect kept) from png, gif or jpeg image data, or undef.
    # GD is optional: without it there are no thumbnails.
    my ($data,$max_width,$max_height,$quality) = @_;
    my ($format,$width,$height) = _get_image_dimensions($data);
    return undef unless ($format and $width and $height
        and $width <= $thumbnail_max_source_dimension and $height <= $thumbnail_max_source_dimension);
    my $thumbnail;
    eval {
        require GD;
        my $image;
        if ('png' eq $format) {
            $image = GD::Image->newFromPngData($data,1);
        } elsif ('gif' eq $format) {
            $image = GD::Image->newFromGifData($data);
        } else {
            $image = GD::Image->newFromJpegData($data,1);
        }
        die("cannot decode $format image\n") unless $image;
        my $scale = $max_width / $width;
        $scale = $max_height / $height if $max_height / $height < $scale;
        $scale = 1 if $scale > 1;
        my $thumbnail_width = int($width * $scale + 0.5) || 1;
        my $thumbnail_height = int($height * $scale + 0.5) || 1;
        my $scaled = GD::Image->new($thumbnail_width,$thumbnail_height,1);
        # transparent areas become white
        $scaled->filledRectangle(0,0,$thumbnail_width - 1,$thumbnail_height - 1,$scaled->colorAllocate(255,255,255));
        $scaled->copyResampled($image,0,0,0,0,$thumbnail_width,$thumbnail_height,$image->width,$image->height);
        $thumbnail = $scaled->jpeg($quality // 85);
    };
    if ($@) {
        Dancer::debug('no thumbnail: ' . $@);
        return undef;
    }
    return $thumbnail;
}

# Dancer::Template::Abstract::_prepare_tokens_options always overwrites any
# session token with Dancer::Session->get (raw object). Complex values are
# JSON-encoded by the Dancer::session wrapper in app.pl; re-inject a decoded
# hash so nested TT access like session.trial.name works.
Dancer::hook(before_template_render => sub {
    my $tokens = shift;
    my $session_obj = Dancer::session();
    my %decoded;
    if (defined $session_obj) {
        my @keys = eval { keys %$session_obj };
        unless ($@) {
            foreach my $key (@keys) {
                $decoded{$key} = Dancer::session($key);
            }
        }
    }
    $tokens->{session} = \%decoded;
});

sub get_template {

    my $view_name = shift @_;
    my %params = @_;

    my $site = get_site();
    my $js_vars = delete $params{js_model};
    $js_vars //= {};
    $js_vars //= {} unless 'HASH' eq ref $js_vars;
    $js_vars->{uriBase} = Dancer::request->uri_base;
    $js_vars->{lang} = get_lang();
    $js_vars->{systemTimezone} = $system_timezone;
    $js_vars->{inputTimezone} = get_input_timezone($site);
    $js_vars->{dateFormat} = ($site ? $site->{date_format} : $default_date_format);
    $js_vars->{decimalSeparator} = ($site ? $site->{decimal_separator} : $default_decimal_separator);
    $js_vars->{idSeparatorString} = $id_separator_string;
    $js_vars->{enableGeolocationServices} = $js_vars->{enableGeolocationServices} // \0;
    $js_vars->{sessionTimeout} = Dancer::config->{session_expires};
    $js_vars->{sessionTimerPattern} = Dancer::Plugin::I18N::localize('session_timer_pattern');
    $js_vars->{enableSessionTimer} = (contains($view_name,[ 'start', '404', 'runtime_error' ]) ? \0 : \1);
    $js_vars->{jwtRefreshSkewSecs} = get_restapi()->jwt_refresh_skew_secs();
    unless (contains($view_name,[ 'start', '404', 'runtime_error' ])) {
        $js_vars->{restApiUrl} //= get_restapi_uri();
        # Always re-issue so page JWT lifetime matches the restarted UI session timer
        # (CTSMS JSValues REST_API_JWT / reissueRestApiJwt parity).
        my $rest_api_jwt = issue_jwt();
        $js_vars->{restApiJwt} = $rest_api_jwt if defined $rest_api_jwt;
    }

    # a JSON data block of the layout (read by context.js): no markup can end the block or start a comment in it
    my $js_context_json = to_json_safe($js_vars);
    $js_context_json =~ s/</\\u003c/g;
    $js_context_json =~ s/>/\\u003e/g;
    $js_context_json =~ s/&/\\u0026/g;

    my $script_names = delete $params{script_names};
    my $scripts;
    if ('ARRAY' eq ref $script_names) {
        $scripts = $script_names;
    } elsif ($script_names) {
        $scripts = [ $script_names ];
    } else {
        $scripts = [];
    }

    my $style_names = delete $params{style_names};
    my $styles;
    if ('ARRAY' eq ref $style_names) {
        $styles = $style_names;
    } elsif ($style_names) {
        $styles = [ $style_names ];
    } else {
        $styles = [];
    }

    # the script of Google is loaded by pages that use it only: the map of a site on the start page, and the
    # geolocation services of the field calculation. The content security policy lists the hosts of Google for
    # these pages only (see apply_security_headers).
    my $google_maps = 0;
    if ($google_maps_api_url) {
        my $geolocation_services = $js_vars->{enableGeolocationServices};
        $geolocation_services = $$geolocation_services if 'SCALAR' eq ref $geolocation_services;
        $google_maps = 1 if $geolocation_services;
        $google_maps = 1 if ($view_name eq 'start' and 'HASH' eq ref $ctsms_sites
            and scalar grep { 'HASH' eq ref $_ and $_->{show_map} and not $_->{hidden}; } values %$ctsms_sites);
    }
    Dancer::var('google_maps',$google_maps);

    my $navigation_options = delete $params{navigation_options};
    $navigation_options //= $CTSMS::BulkProcessor::Projects::WebApps::Signup::Controller::Start::navigation_options;
    if ('CODE' eq ref $navigation_options) {
        $navigation_options = &$navigation_options();
    }

    return Dancer::template($view_name,{
        head =>
            join("\n", map { '<script type="text/javascript" src="'. _get_static_uri('/js/'._get_minified($_,'.js')).'"></script>'; } @$scripts) . "\n" .
            join("\n", map { '<link rel="stylesheet" href="'. _get_static_uri('/css/'._get_minified($_,'.css')).'" />'; } @$styles) . "\n" .
            ($google_maps ? '<script type="text/javascript" src="' . $google_maps_api_url . '"></script>' : ''),
        ts => time(),
        static_uri => \&_get_static_uri,
        js_context_json => $js_context_json,
        lang_options => _get_lang_options(),
        selected_lang => get_lang(),
        site => $site, #logo..
        language_menu => $language_menu,
        navigation_options => $navigation_options,
        google_site_verification => $google_site_verification,
        favicon => $favicon,

        %params,
    });
}

# The response headers of everything this app answers (pages, json, files, redirects, error pages), set by the hooks
# of app.pl. Files of public/ are served by the web server in an installation, which sets the same headers for them
# (zz_ctsms_security.conf of the config repository).
my %security_headers = (
    'X-Content-Type-Options' => 'nosniff',
    'X-Frame-Options' => 'DENY',
    'Cross-Origin-Opener-Policy' => 'same-origin',
    'Cross-Origin-Resource-Policy' => 'same-origin',
    # geolocation is used by the field calculation (locationDistance.js)
    'Permissions-Policy' => 'accelerometer=(), camera=(), geolocation=(self), gyroscope=(), magnetometer=(), microphone=(), payment=(), usb=()',
);

# hosts of the Google Maps script and what it loads
my @google_maps_sources = ('https://*.googleapis.com', 'https://*.gstatic.com', 'https://*.google.com', 'https://*.ggpht.com');

sub apply_security_headers {
    my $response = shift;
    return unless ref $response;
    foreach my $name (keys %security_headers) {
        $response->header($name,$security_headers{$name});
    }
    my $content_type = $response->header('Content-Type') // '';
    if ($content_type =~ m!^(?:text/html|application/xhtml\+xml)!i) {
        $response->header('Content-Security-Policy',_get_content_security_policy());
    } elsif ($content_type =~ m!^application/pdf!i) {
        # the pdf viewer of the browser is left alone
        $response->header('Content-Security-Policy',"frame-ancestors 'none'");
    } else {
        $response->header('Content-Security-Policy',"default-src 'none'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'");
    }
}

# scheme, host and port of a uri; none for a loopback address (the REST API uri of config.cfg), which is of no use
# to a browser
sub _get_origin {
    my $uri = shift;
    return undef unless defined $uri and $uri =~ m!^(https?://[^/?#]+)!i;
    my $origin = lc($1);
    return undef if $origin =~ m!^https?://(?:localhost|127\.\d+\.\d+\.\d+|\[::1\])(?::\d+)?$!;
    return $origin;
}

# The policy of a page.
# - scripts: files of this app only, no inline script and no inline event handler. 'unsafe-eval' is needed by the field
#   calculation (expressions of the input fields), the time picker and the sketch pad.
# - styles: files of this app; 'unsafe-inline' is needed by the style attributes of the widget markup and of the site
#   and trial descriptions.
# - images and requests: this app and ctsms (input field images, REST API of the field calculation).
# - content_security_policy (settings.yml) adds sources per directive.
sub _get_content_security_policy {
    my %policy = (
        'default-src' => [ "'self'" ],
        'script-src' => [ "'self'", "'unsafe-eval'" ],
        'style-src' => [ "'self'", "'unsafe-inline'" ],
        'img-src' => [ "'self'", 'data:', 'blob:' ],
        'font-src' => [ "'self'", 'data:' ],
        'connect-src' => [ "'self'" ],
        'frame-src' => [ "'self'" ],
        'object-src' => [ "'none'" ],
        'base-uri' => [ "'self'" ],
        'form-action' => [ "'self'" ],
        'frame-ancestors' => [ "'none'" ],
    );
    my @order = qw(default-src script-src style-src img-src font-src connect-src frame-src object-src base-uri form-action frame-ancestors);
    my $own_origin = _get_origin(eval { Dancer::request->uri_base; }) // '';
    foreach my $ctsms_origin (grep { defined $_ and $_ ne $own_origin; } map { _get_origin(eval { $_->(); }); } (\&get_ctsms_baseuri, \&get_restapi_uri)) {
        foreach my $directive ('img-src','connect-src') {
            push(@{$policy{$directive}},$ctsms_origin) unless contains($ctsms_origin,$policy{$directive});
        }
    }
    if (Dancer::var('google_maps')) {
        my @sources = @google_maps_sources;
        my $api_origin = _get_origin($google_maps_api_url);
        unshift(@sources,$api_origin) if defined $api_origin;
        foreach my $directive ('script-src','img-src','connect-src','font-src') {
            push(@{$policy{$directive}},@sources);
        }
        push(@{$policy{'style-src'}},'https://fonts.googleapis.com');
    }
    if ('HASH' eq ref $content_security_policy) {
        foreach my $directive (sort keys %$content_security_policy) {
            my $sources = $content_security_policy->{$directive};
            my @sources = grep { defined $_ and length($_) > 0; } ('ARRAY' eq ref $sources ? @$sources : split(/\s+/,$sources // ''));
            next unless scalar @sources;
            push(@order,$directive) unless exists $policy{$directive};
            $policy{$directive} //= [];
            # a directive of 'none' takes the first added source instead
            @{$policy{$directive}} = grep { $_ ne "'none'"; } @{$policy{$directive}};
            foreach my $source (@sources) {
                $source =~ s/[;,\r\n]//g;
                push(@{$policy{$directive}},$source) unless contains($source,$policy{$directive});
            }
        }
    }
    return join('; ',map { $_ . ' ' . join(' ',@{$policy{$_}}); } @order);
}

# The address of a file of public/, with its time of change: after an upgrade a browser loads the new file, instead of
# combining an old script from its cache with the new version of a library.
sub _get_static_uri {
    my $path = shift;
    my $modified = (stat(Dancer::setting('public') . $path))[9];
    return Dancer::request->uri_base . $path . (defined $modified ? '?v=' . $modified : '');
}

sub _get_minified {
    my ($res,$ext) = @_;
    unless ($res =~ /\.min$/) {
        $res .= '.min';
    }
    return $res . $ext;
}

# the address of ctsms for the browser in the settings (ctsms_base_uri, global or of the site)
sub _get_configured_ctsms_baseuri {
    my $uri = $ctsms_base_uri;
    unless (defined $uri and length($uri) > 0) {
        my $site = $ctsms_sites->{get_site_name()};
        $uri = (defined $site ? $site->{ctsms_base_uri} : undef);
    }
    return undef unless (defined $uri and length($uri) > 0);
    $uri .= '/' if $uri !~ m!/$!;
    return $uri;
}

sub get_ctsms_baseuri {
    my $uri = _get_configured_ctsms_baseuri();
    return $uri if defined $uri;
    my $api = get_restapi();
    my $path = $api->path // '';
    $path =~ s!/*$ctsmsrestapi_path/*$!!;
    $path .= '/' if $path !~ m!/$!;
    $uri = $api->baseuri;
    $uri->path_query($path);
    return $uri->as_string();
}

# the REST API address for the browser (calculated fields using RestApi): below ctsms_base_uri. ctsmsrestapi_uri is the
# address for this web app, e.g. http://127.0.0.1:8080/rest, which no other host can reach; only used without ctsms_base_uri.
# always with the slash at the end: RestApi appends paths like tools/login, as in ctsms.
sub get_restapi_uri {
    my $uri = _get_configured_ctsms_baseuri();
    return $uri . $ctsmsrestapi_path . '/' if defined $uri;
    my $api = get_restapi();
    my $path = $api->path // '';
    $path .= '/' if $path !~ m!/$!;
    $uri = $api->baseuri;
    $uri->path_query($path);
    return $uri->as_string();
}

sub _get_rest_api_jwt_session_key {
    return get_site_name() . '|' . get_lang();
}

sub get_rest_api_jwt {
    my $key = _get_rest_api_jwt_session_key();
    my $cached = Dancer::session('rest_api_jwt');
    if (defined $cached && 'HASH' eq ref $cached && ($cached->{key} // '') eq $key && defined $cached->{jwt} && length($cached->{jwt}) > 0) {
        # each request restarts the session, so the jwt has to be valid for a whole session from now on:
        my $skew = get_restapi()->jwt_refresh_skew_secs() + (Dancer::config->{session_expires} // 0);
        return $cached->{jwt} unless jwt_needs_refresh($cached->{jwt}, $skew);
    }
    return issue_jwt();
}

sub issue_jwt {
    my $key = _get_rest_api_jwt_session_key();
    my $jwt;
    eval {
        # valid for two sessions, so requests can use it for one before a new one is needed (see get_rest_api_jwt):
        my $session_expires = Dancer::config->{session_expires};
        $jwt = CTSMS::BulkProcessor::RestRequests::ctsms::shared::ToolsService::Login::issue_jwt(
            (defined $session_expires ? 2 * $session_expires : undef),
            get_restapi(),
        );
    };
    if ($@) {
        Dancer::debug('failed to issue rest api jwt: ' . $@);
    } elsif (defined $jwt && !ref $jwt && length($jwt) > 0) {
        Dancer::session('rest_api_jwt', { key => $key, jwt => $jwt });
        return $jwt;
    }
    Dancer::session('rest_api_jwt', undef);
    return undef;
}

sub add_error_data {
    my ($msg,$inquiry_id,$error) = @_;
    $error //= {};
    $error->{data} //= {};
    $error->{data}->{$inquiry_id} = $msg if defined $inquiry_id;
    $error->{message} = $msg unless exists $error->{message};
    return $error;
}

sub set_error {
    my @errors = @_;
    my @error_msgs = ();
    my $prompt = Dancer::Plugin::I18N::localize('error_summary');
    foreach my $error (@errors) {
        if ('HASH' eq ref $error) {
            my $has_data = 0;
            foreach my $inquiry_id (keys %{$error->{data}}) {
                push(@error_msgs,{ summary => $prompt, detail => $error->{data}->{$inquiry_id}, messageId => $inquiry_id, });
                $has_data = 1;
            }
            push(@error_msgs,{ summary => $prompt, detail => $error->{message}, }) unless $has_data;
        } else {
            push(@error_msgs,{ summary => $prompt, detail => $error, });
        }
    }
    Dancer::session('api_error',\@error_msgs);
    return \@error_msgs;
}

sub clear_error {
    Dancer::session('api_error',undef);
}

sub get_error {
    my $clear = shift;
    my $error = Dancer::session('api_error');
    clear_error() if $clear;
    return $error;

}

sub get_page_index {
    my $params = shift;
    return int($params->{first} / $params->{rows});
}

sub get_filter {
    my $params = shift;
    my %filter = %$params;
    delete $filter{first};
    delete $filter{rows};
    # an empty filter (e.g. no search text) would match only rows having that property set:
    foreach my $key (keys %filter) {
        delete $filter{$key} unless (defined $filter{$key} and $filter{$key} =~ /\S/);
    }
    return \%filter;
}

sub get_paginated_response {
    my ($params,$get_rows) = @_;
    my $p = { page_size => $params->{rows}, page_num => get_page_index($params) + 1, total_count => undef };
    my $rows = &$get_rows($p);
    my $response;
    if ('ARRAY' eq ref $rows) {
        $response = { rows => $rows };
    } else {
        $response = { %{$rows} };
    }
    #not updated by api call:
    $p->{first} = ((delete $p->{page_num}) - 1) * $p->{page_size};
    $p->{rows} = delete $p->{page_size};
    $response->{paginator} = $p;
    return json_response($response);
}

sub check_done {
    my $forward = shift;
    my $params = Dancer::params();
    if ($params->{done}) {
        Dancer::forward('/end', undef, { method => 'GET' });
    } else {
        &$forward() if 'CODE' eq ref $forward;
    }
}

sub check_prev {
    my ($forward,$backward) = @_;
    my $params = Dancer::params();
    if ($params->{prev}) {
        &$backward() if 'CODE' eq ref $backward;
    } else {
        &$forward() if 'CODE' eq ref $forward;
    }
}

sub sanitize_decimal {

    my ($decimal) = @_;
    return undef if (not defined $decimal or length($decimal) == 0);
    $decimal =~ s/\s+//g;
    $decimal =~ s/[,.]/$decimal_point/;
    return $decimal;

}

sub sanitize_integer {

    my ($integer) = @_;
    return undef if (not defined $integer or length($integer) == 0);
    return $integer;

}

1;