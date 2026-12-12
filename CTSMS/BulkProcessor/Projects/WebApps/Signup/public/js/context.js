// The page context (js_model of the controller) is a JSON data block of the layout and read here, so the pages
// have no inline script and the Content-Security-Policy can leave out 'unsafe-inline' for scripts.

function parseJson(json) {
    return jQuery.parseJSON(json);
}
var context = parseJson(document.getElementById('js_context').textContent);

var ID_SEPARATOR_STRING = context.idSeparatorString;

var ENABLE_GEOLOCATION_SERVICES = context.enableGeolocationServices;
var FORCE_DEFAULT_GEOLOCATION = context.forceDefaultGeolocation;
var DEFAULT_GEOLOCATION_LATITUDE = parseFloat(context.defaultGeolocationLatitude);
var DEFAULT_GEOLOCATION_LONGITUDE = parseFloat(context.defaultGeolocationLongitude);

var REST_API_URL = context.restApiUrl;
var REST_API_JWT = context.restApiJwt;
var JWT_REFRESH_SKEW_SECS = (context.jwtRefreshSkewSecs != null) ? context.jwtRefreshSkewSecs : 55;
var SESSION_TIMER_PATTERN = context.sessionTimerPattern;

$(document).ready(function() {
    $(window).keydown(function(event){
        if(event.keyCode == 13) {
            event.preventDefault();
            return false;
        }
    });
    initMainPrimeUI(context);
    initPrimeUI(context);
});
