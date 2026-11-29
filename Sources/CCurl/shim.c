#include "ccurl.h"

CURLcode ct_set_long(CURL *h, CURLoption opt, long value) { return curl_easy_setopt(h, opt, value); }
CURLcode ct_set_off(CURL *h, CURLoption opt, curl_off_t value) { return curl_easy_setopt(h, opt, value); }
CURLcode ct_set_string(CURL *h, CURLoption opt, const char *value) { return curl_easy_setopt(h, opt, value); }
CURLcode ct_set_slist(CURL *h, CURLoption opt, struct curl_slist *list) { return curl_easy_setopt(h, opt, list); }
CURLcode ct_set_errorbuffer(CURL *h, char *buffer) { return curl_easy_setopt(h, CURLOPT_ERRORBUFFER, buffer); }

CURLcode ct_set_write(CURL *h, ct_data_cb cb, void *userdata) {
    curl_easy_setopt(h, CURLOPT_WRITEFUNCTION, cb);
    return curl_easy_setopt(h, CURLOPT_WRITEDATA, userdata);
}

CURLcode ct_set_read(CURL *h, ct_data_cb cb, void *userdata) {
    curl_easy_setopt(h, CURLOPT_READFUNCTION, cb);
    return curl_easy_setopt(h, CURLOPT_READDATA, userdata);
}

CURLcode ct_set_header(CURL *h, ct_data_cb cb, void *userdata) {
    curl_easy_setopt(h, CURLOPT_HEADERFUNCTION, cb);
    return curl_easy_setopt(h, CURLOPT_HEADERDATA, userdata);
}

CURLcode ct_set_progress(CURL *h, ct_progress_cb cb, void *userdata) {
    curl_easy_setopt(h, CURLOPT_NOPROGRESS, 0L);
    curl_easy_setopt(h, CURLOPT_XFERINFOFUNCTION, cb);
    return curl_easy_setopt(h, CURLOPT_XFERINFODATA, userdata);
}

CURLcode ct_set_debug(CURL *h, ct_debug_cb cb, void *userdata) {
    curl_easy_setopt(h, CURLOPT_VERBOSE, 1L);
    curl_easy_setopt(h, CURLOPT_DEBUGFUNCTION, cb);
    return curl_easy_setopt(h, CURLOPT_DEBUGDATA, userdata);
}

long ct_response_code(CURL *h) {
    long code = 0;
    curl_easy_getinfo(h, CURLINFO_RESPONSE_CODE, &code);
    return code;
}
