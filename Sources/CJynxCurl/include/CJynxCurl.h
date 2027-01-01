// libcurl, and the calls of it that Swift can't make: those with a variable number of arguments, or
// answers in a union.
#pragma once
#include <curl/curl.h>
#include <stdbool.h>
#include <stddef.h>

CURLcode jynx_curl_set_long(CURL *easy, CURLoption option, long value);
CURLcode jynx_curl_set_string(CURL *easy, CURLoption option, const char *value);
CURLcode jynx_curl_set_headers(CURL *easy, struct curl_slist *headers);
/// `buffer` holds CURL_ERROR_SIZE characters.
CURLcode jynx_curl_set_error_buffer(CURL *easy, char *buffer);
/// Makes it a POST with a copy of the bytes.
CURLcode jynx_curl_set_body(CURL *easy, const void *bytes, size_t count);
CURLcode jynx_curl_set_writer(CURL *easy, size_t (*write)(char *bytes, size_t size, size_t count, void *context), void *context);

/// The status of the last response.
long jynx_curl_status(CURL *easy);

/// Takes the next transfer that is done, if there is one.
bool jynx_curl_next_done(CURLM *multi, CURL **easy, CURLcode *result);
