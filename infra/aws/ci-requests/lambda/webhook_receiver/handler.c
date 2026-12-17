#define _POSIX_C_SOURCE 200809L
#include "../runtime.h"
#include <inttypes.h>
#include <openssl/crypto.h>
#include <openssl/evp.h>
#include <openssl/hmac.h>
#include <openssl/sha.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <time.h>

#define SIGNATURE "sha256="
#define HEX "0123456789abcdef"
#define INVALID "invalid"
#define PUSH "push"
#define PR "pull_request"
#define REF_PREFIX "refs/"
#define DOTS ".."
#define REF_CHARS "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._/-"
#define ALNUM_DASH "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-"
#define NAME_CHARS ALNUM_DASH "._"
#define MISSING_REPOSITORY "payload has no repository.full_name"
#define NOT_REPOSITORY "payload field repository.full_name is not owner/name"
#define MISSING_HEAD_REPOSITORY "payload has no pull_request.head.repo.full_name"
#define NOT_HEAD_REPOSITORY "payload field pull_request.head.repo.full_name is not owner/name"
enum limits {
  MAX_MESSAGE_ID = 128,
  MAX_BODY_BYTES = 4194304,
  SECRET_LENGTH = 64,
  SHA_LENGTH = 40,
  HEX_PER_BYTE = 2,
  REREAD_SECONDS = 60,
  MAX_AGE_SECONDS = 300,
  MS_PER_SECOND = 1000,
  NS_PER_MS = 1000000,
  BASE64_WIDTH = 4,
  DECODE_WIDTH = 3
};
enum http_status {
  OK = 200,
  ACCEPTED = 202,
  BAD_REQUEST = 400,
  UNAUTHORIZED = 401,
  FORBIDDEN = 403,
  METHOD_NOT_ALLOWED = 405,
  TOO_LARGE = 413,
  UNAVAILABLE = 503
};

struct cache {
  char value[SECRET_LENGTH];
  bool valid;
  bool attempted;
  bool failed;
  int64_t read_at;
  int64_t attempted_at;
};
static struct cache secret = {0};
static int64_t milliseconds(clockid_t clock) {
  struct timespec t = {0};
  if (clock_gettime(clock, &t)) return -1;
  return (int64_t)t.tv_sec * MS_PER_SECOND + t.tv_nsec / NS_PER_MS;
}
static bool equals(const char *a, const char *b) { return a && !strcmp(a, b); }
static const char *string(json_t *item) {
  const char *s = json_string_value(item);
  return s && strlen(s) == json_string_length(item) ? s : NULL;
}
static const char *header(json_t *headers, const char *name) {
  const char *key = NULL;
  const char *result = NULL;
  json_t *value = NULL;
  json_object_foreach(headers, key, value) {
    if (!strcasecmp(key, name)) result = string(value);
  }
  return result;
}
static bool hex(const char *s, size_t n) {
  return s && strlen(s) == n && strspn(s, HEX) == n;
}
static const char *delivery_id(const char *s) {
  const char pattern[] = "xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx";
  if (!s || strlen(s) != strlen(pattern)) return INVALID;
  for (size_t i = 0; pattern[i]; i++) {
    if (pattern[i] == '-' ? s[i] != '-' : !strchr(HEX, s[i])) return INVALID;
  }
  return s;
}
static json_t *answer(int status, const char *text) {
  return json_pack("{s:i,s:{s:s},s:s}", "statusCode", status, "headers",
                   "content-type", "text/plain", "body", text);
}
static json_t *refuse(int status, const char *reason, const char *delivery) {
  const char *ns = getenv("METRIC_NAMESPACE");
  int64_t timestamp = milliseconds(CLOCK_REALTIME);
  if (!ns || timestamp < 0) return NULL;
  enum { STATUS_WIDTH = 4 };
  char code[STATUS_WIDTH] = {0};
  int n = snprintf(code, sizeof code, "%d", status);
  if (n < 0 || (size_t)n >= sizeof code) return NULL;
  json_auto_t *line = json_pack(
      "{s:{s:I,s:[{s:s,s:[[s]],s:[{s:s,s:s}]}]},s:s,s:i}", "_aws", "Timestamp",
      (json_int_t)timestamp, "CloudWatchMetrics",
      "Namespace", ns, "Dimensions", "Status", "Metrics", "Name", "Refusals",
      "Unit", "Count", "Status", code, "Refusals", 1);
  if (!line) return NULL;
  if (fprintf(stderr, "webhook refused status=%d reason=%s delivery=%s\n",
              status, reason, delivery) < 0) {
    clearerr(stderr);
  }
  int error = json_dumpf(line, stdout, JSON_COMPACT);
  if (!error) {
    error = putchar('\n') == EOF;
  }
  if (!error) {
    error = fflush(stdout);
  }
  return error ? NULL : answer(status, reason);
}

enum read_status { MISSING, READY, ERROR };
static enum read_status reread(int64_t now) {
  if (secret.attempted &&
      now - secret.attempted_at < REREAD_SECONDS * MS_PER_SECOND) {
    return secret.failed ? ERROR : MISSING;
  }
  secret.attempted = true;
  secret.attempted_at = now;
  secret.failed = true;
  const char *name = getenv("SECRET_PARAMETER");
  if (!name) return ERROR;
  json_auto_t *request = json_pack("{s:s,s:b}", "Name", name, "WithDecryption", 1);
  if (!request) return ERROR;
  json_auto_t *reply = aws_call("ssm", "AmazonSSM.GetParameter", request);
  const char *value =
      string(json_object_get(json_object_get(reply, "Parameter"), "Value"));
  if (!value && !json_is_null(reply)) return ERROR;
  OPENSSL_cleanse(secret.value, sizeof secret.value);
  secret.valid = hex(value, SECRET_LENGTH);
  if (secret.valid) {
    memcpy(secret.value, value, SECRET_LENGTH);
  }
  secret.failed = false;
  secret.read_at = now;
  return secret.valid ? READY : MISSING;
}
static bool matches(const unsigned char *bytes, size_t len,
                    const char *signature) {
  if (!signature || strncmp(signature, SIGNATURE, strlen(SIGNATURE))) return false;
  const char *digest = signature + strlen(SIGNATURE);
  if (!hex(digest, SHA256_DIGEST_LENGTH * HEX_PER_BYTE)) return false;
  unsigned char sum[SHA256_DIGEST_LENGTH] = {0};
  if (!HMAC(EVP_sha256(), secret.value, SECRET_LENGTH, bytes, len, sum, NULL)) return false;
  char expected[SHA256_DIGEST_LENGTH * HEX_PER_BYTE] = {0};
  const unsigned int radix = 16;
  for (size_t i = 0; i < sizeof sum; i++) {
    expected[i * HEX_PER_BYTE] = HEX[sum[i] / radix];
    expected[i * HEX_PER_BYTE + 1] = HEX[sum[i] % radix];
  }
  return CRYPTO_memcmp(expected, digest, sizeof expected) == 0;
}
static bool secret_is_fresh(int64_t now) {
  return secret.valid && now - secret.read_at < MAX_AGE_SECONDS * MS_PER_SECOND;
}
static int ensure_fresh_secret(int64_t now) {
  if (now < 0) return 0;
  if (secret_is_fresh(now)) return OK;
  enum read_status status = reread(now);
  if (status == ERROR) return 0;
  return status == MISSING ? UNAVAILABLE : OK;
}
static int authenticate(const unsigned char *bytes, size_t len,
                        const char *signature) {
  int ready = ensure_fresh_secret(milliseconds(CLOCK_MONOTONIC));
  if (ready != OK) return ready;
  if (matches(bytes, len, signature)) return OK;
  int64_t now = milliseconds(CLOCK_MONOTONIC);
  if (now < 0) return 0;
  enum read_status status = reread(now);
  if (status == MISSING) {
    return secret.valid ? UNAUTHORIZED : UNAVAILABLE;
  }
  if (status == ERROR) {
    return secret_is_fresh(now) ? UNAUTHORIZED : 0;
  }
  return matches(bytes, len, signature) ? OK : UNAUTHORIZED;
}

static json_t *field(json_t *object, const char *name) {
  json_t *item = json_object_get(object, name);
  if (json_is_integer(item)) {
    return json_sprintf("%" JSON_INTEGER_FORMAT, json_integer_value(item));
  }
  return string(item) ? json_incref(item) : NULL;
}
static bool listed(const char *ids, const char *id) {
  if (!id || !*id || strspn(id, "0123456789") != strlen(id)) return false;
  size_t len = strlen(id);
  while (ids) {
    size_t n = strcspn(ids, ",");
    if (n == len && !memcmp(ids, id, n)) return true;
    ids = ids[n] ? ids + n + 1 : NULL;
  }
  return false;
}
static const char *message_id(const char *id) {
  size_t length = strlen(id);
  return length && length <= MAX_MESSAGE_ID && strspn(id, ALNUM_DASH) == length ? id : INVALID;
}
static json_t *queue(json_t *message, const char *delivery, const char *kind) {
  const char *url = getenv("QUEUE_URL");
  if (!url || !message) return NULL;
  char *body = json_dumps(message, JSON_SORT_KEYS | JSON_ENSURE_ASCII);
  if (!body) return NULL;
  json_auto_t *request =
      json_pack("{s:s,s:s}", "QueueUrl", url, "MessageBody", body);
  free(body);
  if (!request) return NULL;
  json_auto_t *response = aws_call("sqs", "AmazonSQS.SendMessage", request);
  const char *id = string(json_object_get(response, "MessageId"));
  bool sent = id != NULL;
  if (sent) {
    if (fprintf(stderr, "webhook queued delivery=%s message=%s event=%s\n",
                delivery, message_id(id), kind) < 0) {
      clearerr(stderr);
    }
  }
  return sent ? answer(ACCEPTED, "queued") : NULL;
}

static json_t *nonempty_string(json_t *object, const char *key) {
  json_t *item = json_object_get(object, key);
  const char *value = string(item);
  return value && *value ? item : NULL;
}
static bool valid_segment(const char *segment, size_t length) {
  return length && (length > strlen(DOTS) || strncmp(segment, DOTS, length));
}
static bool valid_repository(const char *name) {
  size_t owner = name ? strspn(name, ALNUM_DASH) : 0;
  if (!owner || name[owner] != '/') return false;
  const char *repo = name + owner + 1;
  size_t length = strlen(repo);
  return strspn(repo, NAME_CHARS) == length && valid_segment(repo, length);
}
static const char *repository_fault(json_t *repo, const char *missing, const char *invalid) {
  if (!repo) return missing;
  return valid_repository(string(repo)) ? NULL : invalid;
}
static bool valid_ref(const char *ref) {
  size_t prefix = strlen(REF_PREFIX);
  size_t length = ref ? strlen(ref) : 0;
  if (length <= prefix || strncmp(ref, REF_PREFIX, prefix) || strspn(ref, REF_CHARS) != length)
    return false;
  for (const char *part = ref + prefix;; part += strcspn(part, "/") + 1) {
    size_t size = strcspn(part, "/");
    if (!valid_segment(part, size)) return false;
    if (!part[size]) return true;
  }
}
static json_t *build_push_message(json_t *payload, json_t *repository,
                                  const char *delivery) {
  if (json_is_true(json_object_get(payload, "deleted")))
    return answer(OK, "ref deletion ignored");
  json_t *repo = nonempty_string(repository, "full_name");
  json_t *ref = nonempty_string(payload, "ref");
  json_auto_t *sha = field(payload, "after");
  json_auto_t *before = field(payload, "before");
  const char *fault = repository_fault(repo, MISSING_REPOSITORY, NOT_REPOSITORY);
  if (fault) return refuse(BAD_REQUEST, fault, delivery);
  if (!ref) return refuse(BAD_REQUEST, "payload has no ref", delivery);
  if (!sha) return refuse(BAD_REQUEST, "payload has no after", delivery);
  if (!hex(string(sha), SHA_LENGTH))
    return refuse(BAD_REQUEST, "payload field after is not a 40-hex SHA", delivery);
  if (!before) return refuse(BAD_REQUEST, "payload has no before", delivery);
  if (!hex(string(before), SHA_LENGTH))
    return refuse(BAD_REQUEST, "payload field before is not a 40-hex SHA", delivery);
  if (!valid_ref(string(ref)))
    return refuse(BAD_REQUEST, "payload field ref is not refs/ followed by "
                               "segments of A-Za-z0-9._- that are not . or ..", delivery);
  json_auto_t *message = json_pack("{s:O,s:O,s:O,s:s,s:O}", "repo", repo, "ref",
                                   ref, "sha", sha, "kind", PUSH, "before", before);
  return queue(message, delivery, PUSH);
}
static bool accepted_action(const char *action) {
  return equals(action, "opened") || equals(action, "synchronize") ||
         equals(action, "reopened");
}
static json_t *build_pr_message(json_t *payload, json_t *repository,
                                const char *delivery) {
  if (!accepted_action(string(json_object_get(payload, "action"))))
    return answer(OK, "pull request action ignored");
  json_t *pr = json_object_get(payload, PR);
  json_t *head = json_object_get(pr, "head");
  json_t *number = json_object_get(pr, "number");
  if (!json_is_integer(number) || json_integer_value(number) <= 0)
    return refuse(BAD_REQUEST, "payload has no pull_request.number", delivery);
  json_t *repo = nonempty_string(repository, "full_name");
  json_auto_t *ref = json_sprintf("refs/pull/%" JSON_INTEGER_FORMAT "/head",
                                  json_integer_value(number));
  json_auto_t *sha = field(head, "sha");
  json_t *head_repo = nonempty_string(json_object_get(head, "repo"), "full_name");
  const char *fault = repository_fault(repo, MISSING_REPOSITORY, NOT_REPOSITORY);
  if (fault) return refuse(BAD_REQUEST, fault, delivery);
  if (!ref) return NULL;
  if (!sha) return refuse(BAD_REQUEST, "payload has no pull_request.head.sha", delivery);
  if (!hex(string(sha), SHA_LENGTH))
    return refuse(BAD_REQUEST, "payload field pull_request.head.sha is not a 40-hex SHA", delivery);
  fault = repository_fault(head_repo, MISSING_HEAD_REPOSITORY, NOT_HEAD_REPOSITORY);
  if (fault) return refuse(BAD_REQUEST, fault, delivery);
  json_auto_t *message = json_pack("{s:O,s:O,s:O,s:s,s:O}", "repo", repo, "ref",
                                   ref, "sha", sha, "kind", PR, "head_repo", head_repo);
  return queue(message, delivery, PR);
}

static json_t *forward(json_t *payload, const char *kind,
                       const char *delivery) {
  if (!json_is_object(payload)) {
    return refuse(BAD_REQUEST, "body is not a JSON object", delivery);
  }
  json_t *repository = json_object_get(payload, "repository");
  json_auto_t *id = field(repository, "id");
  if (!id) {
    return refuse(BAD_REQUEST, "payload has no repository.id", delivery);
  }
  const char *ids = getenv("REPOSITORY_IDS");
  if (!ids) return NULL;
  if (!listed(ids, string(id))) {
    return refuse(FORBIDDEN, "repository not allowed", delivery);
  }
  return equals(kind, PUSH) ? build_push_message(payload, repository, delivery)
                            : build_pr_message(payload, repository, delivery);
}

static json_t *accept_webhook(json_t *headers, const char *delivery,
                              const unsigned char *bytes, size_t length) {
  if (length > MAX_BODY_BYTES) {
    return refuse(TOO_LARGE, "body too large", delivery);
  }
  int status =
      authenticate(bytes, length, header(headers, "x-hub-signature-256"));
  if (!status) return NULL;
  if (status != OK) {
    return refuse(status,
                  status == UNAVAILABLE ? "webhook secret missing"
                                        : "signature mismatch",
                  delivery);
  }
  if (equals(delivery, INVALID)) {
    return refuse(BAD_REQUEST, "delivery header missing or invalid", delivery);
  }
  const char *kind = header(headers, "x-github-event");
  if (equals(kind, "ping")) {
    if (fprintf(stderr, "webhook answered ping delivery=%s\n", delivery) < 0) {
      clearerr(stderr);
    }
    return answer(OK, "pong");
  }
  if (!equals(kind, PUSH) && !equals(kind, PR)) {
    return answer(OK, "event ignored");
  }
  json_auto_t *payload = json_loadb((const char *)bytes, length, 0, NULL);
  return forward(payload, kind, delivery);
}

json_t *handle_event(json_t *event) {
  json_t *headers = json_object_get(event, "headers");
  const char *delivery = delivery_id(header(headers, "x-github-delivery"));
  json_t *http =
      json_object_get(json_object_get(event, "requestContext"), "http");
  if (!equals(string(json_object_get(http, "method")), "POST")) {
    return refuse(METHOD_NOT_ALLOWED, "method not allowed", delivery);
  }
  json_t *body = json_object_get(event, "body");
  const unsigned char *bytes =
      (const unsigned char *)(json_is_string(body) ? json_string_value(body)
                                                   : "");
  size_t n = json_string_length(body);
  if (!n || !json_is_true(json_object_get(event, "isBase64Encoded"))) {
    return accept_webhook(headers, delivery, bytes, n);
  }
  if (n > (MAX_BODY_BYTES + DECODE_WIDTH - 1) / DECODE_WIDTH * BASE64_WIDTH) {
    return refuse(TOO_LARGE, "body too large", delivery);
  }
  if (n % BASE64_WIDTH) return NULL;
  size_t padding = (bytes[n - 1] == '=') + (size_t)(bytes[n - 2] == '=');
  unsigned char *decoded = malloc(n / BASE64_WIDTH * DECODE_WIDTH + 1);
  if (!decoded) return NULL;
  int decoded_size = EVP_DecodeBlock(decoded, bytes, (int)n);
  json_t *result = NULL;
  if (decoded_size >= 0 && (size_t)decoded_size >= padding) {
    result =
        accept_webhook(headers, delivery, decoded, (size_t)decoded_size - padding);
  }
  free(decoded);
  return result;
}
