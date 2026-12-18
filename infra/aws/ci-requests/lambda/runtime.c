#define _GNU_SOURCE
#ifdef __APPLE__
#define __STDC_WANT_LIB_EXT1__ 1
#endif
#include "runtime.h"
#include <curl/curl.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>

#define ID_HEADER "Lambda-Runtime-Aws-Request-Id:"
#define API_ROOT "/2018-06-01/runtime/invocation"
#define FAILURE_BODY                                                           \
  "{\"errorType\":\"InvocationError\",\"errorMessage\":\"Handler failed\"}"
#define ALNUM "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-"
enum {
  MAX_BODY = 8 * 1024 * 1024,
  ID_CAP = 128,
  OK = 200,
  ACCEPTED = 202,
  BAD_REQUEST = 400,
  AWS_SECONDS = 10
};

struct response {
  char *body;
  size_t len;
  char id[ID_CAP];
  CURLcode error;
  bool sensitive;
};

static void wipe(void *buffer, size_t length) {
  if (!buffer || !length) return;
#ifdef __APPLE__
  if (memset_s(buffer, length, 0, length)) abort();
#else
  explicit_bzero(buffer, length);
#endif
}

static char *grow_body(struct response *response, size_t length) {
  if (!response->sensitive) return realloc(response->body, length);
  char *body = malloc(length);
  if (body && response->body) {
    memcpy(body, response->body, response->len);
    wipe(response->body, response->len);
    free(response->body);
  }
  return body;
}

static size_t collect(char *ptr, size_t size, size_t count, void *data) {
  if (size && count > SIZE_MAX / size) {
    return 0;
  }
  struct response *response = data;
  const size_t bytes = size * count;
  if (bytes > MAX_BODY - response->len) {
    return 0;
  }
  char *new_body = grow_body(response, response->len + bytes + 1);
  if (!new_body) {
    return 0;
  }
  response->body = new_body;
  memcpy(new_body + response->len, ptr, bytes);
  response->len += bytes;
  new_body[response->len] = 0;
  return bytes;
}

static bool parse_request_id(struct response *response, const char *ptr,
                             size_t len, size_t offset) {
  while (offset < len && (ptr[offset] == ' ' || ptr[offset] == '\t')) {
    ++offset;
  }
  size_t n = len - offset;
  while (n && (ptr[offset + n - 1] == '\r' || ptr[offset + n - 1] == '\n')) {
    --n;
  }
  if (!n || n >= sizeof response->id) {
    return false;
  }
  memcpy(response->id, ptr + offset, n);
  response->id[n] = 0;
  return strspn(response->id, ALNUM) == n;
}

static size_t capture_request_id(char *ptr, size_t size, size_t count, void *data) {
  if (size && count > SIZE_MAX / size) return 0;
  size_t len = size * count;
  size_t offset = strlen(ID_HEADER);
  if (len > offset && !strncasecmp(ptr, ID_HEADER, offset) &&
      !parse_request_id(data, ptr, len, offset)) return 0;
  return len;
}

static bool add_header(struct curl_slist **headers, const char *text) {
  struct curl_slist *updated = curl_slist_append(*headers, text);
  if (updated) {
    *headers = updated;
  }
  return updated != NULL;
}

static bool set_str_opt(CURL *c, struct response *r, CURLoption option,
                        const char *value) {
  r->error = curl_easy_setopt(c, option, value);
  return r->error == CURLE_OK;
}

static bool set_common_options(CURL *c, const char *url, struct curl_slist *headers,
                               struct response *r, bool aws) {
  if (!set_str_opt(c, r, CURLOPT_URL, url) ||
      !set_str_opt(c, r, CURLOPT_PROTOCOLS_STR, aws ? "https" : "http") ||
      !set_str_opt(c, r, CURLOPT_NOPROXY, "*")) return false;
  r->error = curl_easy_setopt(c, CURLOPT_HTTPHEADER, headers);
  if (r->error != CURLE_OK) return false;
  r->error = curl_easy_setopt(c, CURLOPT_WRITEFUNCTION, collect);
  if (r->error != CURLE_OK) return false;
  r->error = curl_easy_setopt(c, CURLOPT_WRITEDATA, r);
  return r->error == CURLE_OK;
}

static bool set_mode_options(CURL *c, struct response *r, const char *body, bool aws) {
  if (!aws) {
    r->error = curl_easy_setopt(c, CURLOPT_HEADERFUNCTION, capture_request_id);
    if (r->error != CURLE_OK) return false;
    r->error = curl_easy_setopt(c, CURLOPT_HEADERDATA, r);
    if (r->error != CURLE_OK) return false;
  }
  if (body) {
    if (!set_str_opt(c, r, CURLOPT_POSTFIELDS, body)) return false;
    r->error = curl_easy_setopt(c, CURLOPT_TIMEOUT, (long)AWS_SECONDS);
  }
  return r->error == CURLE_OK;
}

static long request(CURL *c, const char *url, struct curl_slist *headers,
                    const char *body, struct response *r, bool aws) {
  long status = 0;
  if (!set_common_options(c, url, headers, r, aws) ||
      !set_mode_options(c, r, body, aws)) return 0;
  r->error = curl_easy_perform(c);
  if (r->error != CURLE_OK) {
    return 0;
  }
  r->error = curl_easy_getinfo(c, CURLINFO_RESPONSE_CODE, &status);
  if (r->error != CURLE_OK) {
    return 0;
  }
  return status;
}

static const char *error_type(json_t *answer) {
  const char *type = json_string_value(json_object_get(answer, "__type"));
  if (!type) return "unknown";
  const char *sep = strrchr(type, '#');
  if (sep) type = sep + 1;
  enum { MAX_TYPE = 128 };
  const char allowed[] = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_";
  if (!*type || strlen(type) > MAX_TYPE || strspn(type, allowed) != strlen(type))
    return "unknown";
  return type;
}

struct aws_request {
  const char *region;
  const char *key;
  const char *secret;
  const char *token;
  char *url;
  char *auth;
  char *session;
  char *operation;
  struct curl_slist *headers;
};

static CURL *aws_curl;

static bool known_service(const char *service) {
  return service && (!strcmp(service, "ssm") || !strcmp(service, "dynamodb") ||
                     !strcmp(service, "sqs"));
}

static bool valid_region(const char *region) {
  return region && *region && strspn(region, ALNUM) == strlen(region);
}

static bool header_value(const char *value) {
  return value && *value && !strpbrk(value, "\r\n");
}

static bool valid_aws_args(const struct aws_request *a, const char *target) {
  if (!target || strpbrk(target, "\r\n")) return false;
  return valid_region(a->region) && header_value(a->key) &&
         a->secret && *a->secret && header_value(a->token);
}

static bool format_aws_request(struct aws_request *a, const char *service,
                               const char *target) {
  if (asprintf(&a->url, "https://%s.%s.amazonaws.com/", service, a->region) <= 0) {
    a->url = NULL;
    return false;
  }
  if (asprintf(&a->auth, "aws:amz:%s:%s", a->region, service) <= 0) {
    a->auth = NULL;
    return false;
  }
  if (asprintf(&a->session, "X-Amz-Security-Token: %s", a->token) <= 0) {
    a->session = NULL;
    return false;
  }
  if (asprintf(&a->operation, "X-Amz-Target: %s", target) <= 0) {
    a->operation = NULL;
    return false;
  }
  return true;
}

static bool configure_aws_request(CURL *c, struct aws_request *a, struct response *r,
                                  bool ssm) {
  return add_header(&a->headers, a->session) &&
         add_header(&a->headers, a->operation) &&
         add_header(&a->headers, ssm ? "Content-Type: application/x-amz-json-1.1"
                                     : "Content-Type: application/x-amz-json-1.0") &&
         set_str_opt(c, r, CURLOPT_USERNAME, a->key) &&
         set_str_opt(c, r, CURLOPT_PASSWORD, a->secret) &&
         set_str_opt(c, r, CURLOPT_AWS_SIGV4, a->auth);
}

static void log_aws_error(const char *service, const char *target, long status,
                          CURLcode error, const char *type) {
  if (!known_service(service)) service = "invalid";
  if (!target || (strcmp(target, "AmazonSSM.GetParameter") &&
                  strcmp(target, "AmazonSQS.SendMessage") &&
                  strcmp(target, "DynamoDB_20120810.GetItem"))) target = "invalid";
  int written = error == CURLE_OK
      ? fprintf(stderr, "aws call failed service=%s target=%s http=%ld type=%s\n",
                service, target, status, type)
      : fprintf(stderr, "aws call failed service=%s target=%s curl=%d type=%s\n",
                service, target, (int)error, type);
  if (written < 0) clearerr(stderr);
}

static json_t *parse_aws_reply(const char *service, const char *target, long status,
                               const struct response *r) {
  json_auto_t *answer = r->body ? json_loadb(r->body, r->len, JSON_REJECT_DUPLICATES, NULL) : NULL;
  if (status == OK && json_is_object(answer)) return json_incref(answer);
  const char *type = error_type(answer);
  if (status == BAD_REQUEST && service && !strcmp(service, "ssm") &&
      !strcmp(type, "ParameterNotFound")) return json_null();
  log_aws_error(service, target, status, r->error, type);
  return NULL;
}

static void release_aws_call(CURL *c, struct aws_request *a, struct response *r,
                             char *body) {
  if (c) curl_easy_reset(c);
  for (struct curl_slist *node = a->headers; node; node = node->next) {
    wipe(node->data, strlen(node->data));
  }
  curl_slist_free_all(a->headers);
  if (a->session) wipe(a->session, strlen(a->session));
  if (r->sensitive) wipe(r->body, r->len);
  free(a->url);
  free(a->auth);
  free(a->session);
  free(a->operation);
  free(body);
  free(r->body);
}

json_t *aws_call(const char *service, const char *target, json_t *payload) {
  struct aws_request a = {.region = getenv("AWS_REGION"),
                          .key = getenv("AWS_ACCESS_KEY_ID"),
                          .secret = getenv("AWS_SECRET_ACCESS_KEY"),
                          .token = getenv("AWS_SESSION_TOKEN")};
  struct response r = {.sensitive = service && !strcmp(service, "ssm")};
  CURL *c = NULL;
  char *body = NULL;
  long status = 0;

  if (known_service(service) && payload && valid_aws_args(&a, target)) {
    if (!aws_curl) aws_curl = curl_easy_init();
    c = aws_curl;
    if (c) body = json_dumps(payload, JSON_COMPACT);
    else r.error = CURLE_FAILED_INIT;
    if (body && format_aws_request(&a, service, target) &&
        configure_aws_request(c, &a, &r, r.sensitive))
      status = request(c, a.url, a.headers, body, &r, true);
  }
  json_t *answer = parse_aws_reply(service, target, status, &r);
  release_aws_call(c, &a, &r, body);
  return answer;
}

static bool post_reply(CURL *c, const char *api, const char *id, const char *result) {
  char *reply = NULL;
  struct response response = {0};
  struct curl_slist *headers = NULL;
  bool delivered = false;
  curl_easy_reset(c);
  if (asprintf(&reply, "http://%s" API_ROOT "/%s/%s", api, id,
               result ? "response" : "error") <= 0) {
    reply = NULL;
    goto cleanup;
  }
  if (!add_header(&headers, "Content-Type: application/json")) {
    goto cleanup;
  }
  if (!result) {
    if (!add_header(
            &headers,
            "Lambda-Runtime-Function-Error-Type: Runtime.InvocationError")) {
      goto cleanup;
    }
  }
  delivered = request(c, reply, headers, result ? result : FAILURE_BODY,
                      &response, false) == ACCEPTED;
cleanup:
  curl_slist_free_all(headers);
  free(reply);
  free(response.body);
  return delivered;
}

static bool invoke(const char *api) {
  CURL *c = curl_easy_init();
  char *url = NULL;
  char *result = NULL;
  struct response event = {0};
  bool delivered = false;
  if (!c) {
    goto cleanup;
  }
  if (asprintf(&url, "http://%s" API_ROOT "/next", api) <= 0) {
    url = NULL;
    goto cleanup;
  }
  if (request(c, url, NULL, NULL, &event, false) != OK) {
    goto cleanup;
  }
  if (!event.id[0]) {
    goto cleanup;
  }
  json_t *input = event.body ? json_loadb(event.body, event.len,
                                          JSON_REJECT_DUPLICATES, NULL)
                             : NULL;
  json_t *output = json_is_object(input) ? handle_event(input) : NULL;
  if (output) {
    result = json_dumps(output, JSON_COMPACT | JSON_ENCODE_ANY);
  }
  json_decref(output);
  json_decref(input);
  delivered = post_reply(c, api, event.id, result);
cleanup:
  if (c) curl_easy_cleanup(c);
  free(url);
  free(result);
  free(event.body);
  return delivered;
}

static bool valid_runtime_api(const char *api) {
  return api && *api && strspn(api, ALNUM ".:[]") == strlen(api);
}

int main(int argc, char **argv) {
  if (argc == 2 && !strcmp(argv[1], "--check")) {
    const curl_version_info_data *info = curl_version_info(CURLVERSION_NOW);
    return info && (info->features & CURL_VERSION_SSL) ? EXIT_SUCCESS
                                                       : EXIT_FAILURE;
  }
  const char *api = getenv("AWS_LAMBDA_RUNTIME_API");
  if (!valid_runtime_api(api)) {
    return EXIT_FAILURE;
  }
  if (curl_global_init(CURL_GLOBAL_DEFAULT)) {
    return EXIT_FAILURE;
  }
  while (invoke(api)) {
  }
  if (fputs("Lambda runtime transport failure\n", stderr) == EOF) {
    clearerr(stderr);
  }
  if (aws_curl) {
    curl_easy_cleanup(aws_curl);
    aws_curl = NULL;
  }
  curl_global_cleanup();
  return EXIT_FAILURE;
}
