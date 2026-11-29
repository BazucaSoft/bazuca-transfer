#ifndef CCURL_H
#define CCURL_H

#include <curl/curl.h>

// Swift cannot call curl's variadic setopt/getinfo, so these wrap them.
typedef size_t (*ct_data_cb)(char *ptr, size_t size, size_t nmemb, void *userdata);
typedef int (*ct_progress_cb)(void *clientp, curl_off_t dltotal, curl_off_t dlnow,
                              curl_off_t ultotal, curl_off_t ulnow);

typedef int (*ct_debug_cb)(CURL *handle, curl_infotype type, char *data, size_t size, void *userdata);

CURLcode ct_set_debug(CURL *h, ct_debug_cb cb, void *userdata);
CURLcode ct_set_long(CURL *h, CURLoption opt, long value);
CURLcode ct_set_off(CURL *h, CURLoption opt, curl_off_t value);
CURLcode ct_set_string(CURL *h, CURLoption opt, const char *value);
CURLcode ct_set_slist(CURL *h, CURLoption opt, struct curl_slist *list);
CURLcode ct_set_errorbuffer(CURL *h, char *buffer);
CURLcode ct_set_write(CURL *h, ct_data_cb cb, void *userdata);
CURLcode ct_set_read(CURL *h, ct_data_cb cb, void *userdata);
CURLcode ct_set_header(CURL *h, ct_data_cb cb, void *userdata);
CURLcode ct_set_progress(CURL *h, ct_progress_cb cb, void *userdata);
long ct_response_code(CURL *h);

#endif
