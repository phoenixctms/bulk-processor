package CTSMS::BulkProcessor::Projects::WebApps::Signup::Controller::Start;

use strict;

## no critic

use Dancer qw();


use CTSMS::BulkProcessor::Projects::WebApps::Signup::Utils qw(
    get_site_options
    get_navigation_options
    get_template
    get_error
);

use CTSMS::BulkProcessor::Projects::WebApps::Signup::Settings qw(
    $enable_geolocation_services
);

use CTSMS::BulkProcessor::RestRequests::ctsms::proband::ProbandService::Proband qw();

our $navigation_options = sub {
    return &$CTSMS::BulkProcessor::Projects::WebApps::Signup::Controller::Proband::navigation_options() if CTSMS::BulkProcessor::Projects::WebApps::Signup::Controller::Inquiry::listentry_mode();
    return get_navigation_options(Dancer::Plugin::I18N::localize('navigation_start_label'),'/',
        undef,
        $CTSMS::BulkProcessor::Projects::WebApps::Signup::Controller::Proband::navigation_options);
};

Dancer::get('/',sub {

    return if CTSMS::BulkProcessor::Projects::WebApps::Signup::Controller::Inquiry::keep_listentry_mode();
    Dancer::session("referer",Dancer::request->referer);
    return get_template('start',
        script_names => 'start',
        style_names => 'start',
        js_model => {
            apiError => get_error(1),
            probandCreated => (CTSMS::BulkProcessor::Projects::WebApps::Signup::Controller::Proband::created() ? \1 : \0),
            probandDepartmentId => Dancer::session("proband_department_id"),
            start_js_model(),
        },
    );
});

Dancer::post('/',sub {
    # save_site starts a new session (clear_session). The forwarded request reads the session cookie of this request
    # again, i.e. the old session, and would lose the language of the new one: it gets the language as parameter.
    # the selected language, even if the current site doesn't have it (the new site may). Without a selected one the
    # language stays the browser's: as parameter it would be saved in the session.
    my $lang = Dancer::session('lang');
    CTSMS::BulkProcessor::Projects::WebApps::Signup::Controller::Proband::save_site();
    return Dancer::forward('/proband', ($lang ? { lang => $lang } : undef), { method => 'GET' });
});


sub start_js_model {
    return (
        siteOptions => get_site_options(),
        enableGeolocationServices => ($enable_geolocation_services ? \1 : \0),
        trialSitesHeader => Dancer::Plugin::I18N::localize('trial_sites_header'),
        selectSiteBtnLabel => Dancer::Plugin::I18N::localize('select_site_btn_label'),
    );
}

1;
