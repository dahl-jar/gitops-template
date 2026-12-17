#define _POSIX_C_SOURCE 200809L
#include "../runtime.h"
#include <ctype.h>
#include <errno.h>
#include <inttypes.h>
#include <openssl/evp.h>
#include <openssl/sha.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#define KEY "request_id"
#define HASH "content_hash"
#define DEV_PREFIX "dev-"
#define IMAGE_JOBS "IMAGE_JOBS"
#define SITE_JOBS "SITE_JOBS"
#define LOWER_HEX "0123456789abcdef"
#define UUID_V4_FORM "xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx"
#define UUID_V4_VARIANTS "89ab"
#define APP_CHARS "abcdefghijklmnopqrstuvwxyz0123456789-"
enum {
  HEX_CHARS = 2,
  ASCII_DELETE = 127,
  UNICODE_DIGITS = 4,
  HASH_SIZE = SHA256_DIGEST_LENGTH * HEX_CHARS + 1
};

static const char *text(json_t *object, const char *key) {
  json_t *item = json_object_get(object, key);
  const char *value = json_string_value(item);
  return value && strlen(value) == json_string_length(item) ? value : NULL;
}
static bool equal(const char *a, const char *b) {
  return a && b && !strcmp(a, b);
}

static bool write_escape(FILE *stream, const char **cursor) {
  const char *p = ++*cursor;
  if (fputc(*p, stream) == EOF) return false;
  if (*p == 'u') {
    for (size_t i = 0; i < UNICODE_DIGITS; ++i) {
      ++*cursor;
      if (fputc(tolower((unsigned char)**cursor), stream) == EOF) return false;
    }
  }
  return true;
}
static bool write_text(FILE *stream, const char *raw) {
  for (const char *p = raw; *p; ++p) {
    if (*p == ASCII_DELETE) {
      if (fputs("\\u007f", stream) == EOF) return false;
      continue;
    }
    if (fputc(*p, stream) == EOF) return false;
    if (*p == '\\' && !write_escape(stream, &p)) return false;
  }
  return true;
}
static char *encoded(json_t *object, size_t flags) {
  char *raw = json_dumps(object, flags | JSON_SORT_KEYS | JSON_ENSURE_ASCII);
  if (!raw) return NULL;
  char *output = NULL;
  size_t size = 0;
  FILE *stream = open_memstream(&output, &size);
  if (!stream) {
    free(raw);
    return NULL;
  }
  bool ok = write_text(stream, raw);
  free(raw);
  if (ferror(stream)) ok = false;
  if (fclose(stream) || !ok) {
    free(output);
    return NULL;
  }
  return output;
}

static bool content_hash(json_t *request, char output[HASH_SIZE]) {
  static const char *const ignored[] = {HASH, "status", "status_at",
                                        "status_detail"};
  json_auto_t *hashed = json_copy(request);
  if (!hashed) return false;
  for (size_t i = 0; i < sizeof ignored / sizeof ignored[0]; i++) {
    if (json_object_get(hashed, ignored[i])) {
      if (json_object_del(hashed, ignored[i])) return false;
    }
  }
  char *serialized = encoded(hashed, JSON_COMPACT);
  if (!serialized) return false;
  unsigned char digest[SHA256_DIGEST_LENGTH] = {0};
  bool ok = EVP_Digest(serialized, strlen(serialized), digest, NULL,
                       EVP_sha256(), NULL) == 1;
  free(serialized);
  if (!ok) return false;
  for (size_t i = 0; i < sizeof digest; i++) {
    int written = snprintf(output + HEX_CHARS * i, HEX_CHARS + 1, "%02x",
                           (unsigned int)digest[i]);
    if (written != HEX_CHARS) return false;
  }
  return true;
}

static void __attribute__((format(printf, 1, 2)))
log_stderr(const char *format, ...) {
  va_list args;
  va_start(args, format);
  json_auto_t *line = json_vsprintf(format, args);
  va_end(args);
  char *quoted = line ? encoded(line, JSON_ENCODE_ANY) : NULL;
  if (!quoted) return;
  quoted[strlen(quoted) - 1] = '\0';
  if (fprintf(stderr, "%s\n", quoted + 1) < 0) clearerr(stderr);
  free(quoted);
}

static void __attribute__((format(printf, 3, 4)))
refuse(const char *id, const char *owner, const char *format, ...) {
  va_list args;
  va_start(args, format);
  json_auto_t *detail = json_vsprintf(format, args);
  va_end(args);
  if (!detail) return;
  log_stderr("approval refused request_id=%s reason=%s %s %s",
             id, owner, id, json_string_value(detail));
}

static const char *missing(const char *id, const char *owner, const char *name) {
  refuse(id, owner, "has no string attribute %s", name);
  return NULL;
}
static json_t *decode_attribute(json_t *attr, const char *id,
                                const char *owner, const char *name) {
  json_t *s = json_object_get(attr, "S");
  if (json_is_string(s)) return text(attr, "S") ? json_incref(s) : NULL;
  const char *n = text(attr, "N");
  if (!n) {
    const char *type = json_object_size(attr)
                           ? json_object_iter_key(json_object_iter(attr)) : "none";
    refuse(id, owner, "has attribute %s of type %s, expected S or N", name, type);
    return NULL;
  }
  char *end = NULL;
  errno = 0;
  intmax_t value = strtoimax(n, &end, 10);
  if (errno || end == n || *end || (intmax_t)(json_int_t)value != value) {
    refuse(id, owner, "has attribute %s with number %s, expected an integer", name, n);
    return NULL;
  }
  return json_integer((json_int_t)value);
}
static json_t *plain_item(json_t *response, const char *id, bool decision) {
  json_t *item = json_object_get(response, "Item");
  if (!json_is_object(item)) {
    refuse(id, "request", "%s",
           decision ? "has no decision item"
                    : "has no item in the approvals table");
    return NULL;
  }
  json_auto_t *plain = json_object();
  if (!plain) return NULL;
  const char *name = NULL;
  json_t *attr = NULL;
  json_object_foreach(item, name, attr) {
    if (strlen(name) != json_object_iter_key_len(json_object_key_to_iter(name))) return NULL;
    const char *owner = decision ? "decision" : "request";
    json_t *value = decode_attribute(attr, id, owner, name);
    if (!value || json_object_set_new(plain, name, value)) return NULL;
  }
  return json_incref(plain);
}

static json_t *read_item(const char *variable, const char *id) {
  const char *table = getenv(variable);
  if (!table || !*table) return NULL;
  json_auto_t *payload = json_pack("{s:s,s:{s:{s:s}},s:b}", "TableName", table,
                                   "Key", KEY, "S", id, "ConsistentRead", 1);
  return payload ? aws_call("dynamodb", "DynamoDB_20120810.GetItem", payload)
                 : NULL;
}

static bool allowed_job(const char *variable, const char *job) {
  const char *list = getenv(variable);
  if (!list || !job || !*job) return false;
  size_t length = strlen(job);
  while (*list) {
    size_t n = strcspn(list, ",");
    if (n == length && !memcmp(list, job, n)) return true;
    list += n;
    if (*list) {
      list++;
    }
  }
  return false;
}

static bool valid_app(const char *app) {
  size_t length = strlen(app);
  return length && strspn(app, APP_CHARS) == length;
}
static const char *deploy_app(const char *id, json_t *request, bool *dev) {
  const char *app = text(request, "app");
  const char *environment = text(request, "environment");
  if (!app || !environment)
    return missing(id, "request", app ? "environment" : "app");
  if (!valid_app(app)) {
    refuse(id, "request", "has app %s, expected lowercase letters, digits and -", app);
    return NULL;
  }
  *dev = equal(environment, "dev");
  return app;
}
static const char *rerun_job(const char *id, const char *kind, json_t *request) {
  const char *job = text(request, "job");
  if (!job) return missing(id, "request", "job");
  if (allowed_job(equal(kind, "image") ? IMAGE_JOBS : SITE_JOBS, job)) return job;
  refuse(id, "request", "has job %s, expected a job of kind %s", job, kind);
  return NULL;
}
static bool is_passthrough_kind(const char *kind) {
  return equal(kind, "terraform") || equal(kind, "library") || equal(kind, "release");
}
static const char *message_app(const char *id, const char *kind, json_t *request) {
  const char *app = "";
  bool dev = false;
  if (!kind) return missing(id, "request", "kind");
  if (equal(kind, "deploy")) {
    app = deploy_app(id, request, &dev);
  } else if (equal(kind, "image") || equal(kind, "site")) {
    app = rerun_job(id, kind, request);
  } else if (!is_passthrough_kind(kind)) {
    refuse(id, "request", "has kind %s, expected one of deploy, terraform, "
           "library, image, site, release", kind);
    return NULL;
  }
  if (!app) return NULL;
  if (dev != (!strncmp(id, DEV_PREFIX, strlen(DEV_PREFIX)))) {
    refuse(id, "request", "%s",
           dev ? "is a dev deploy, expected an id that starts with dev-"
               : "has a dev- id, expected a dev deploy");
    return NULL;
  }
  return app;
}
static bool valid_hash(const char *id, json_t *request, json_t *decision) {
  char digest[HASH_SIZE] = {0};
  if (!content_hash(request, digest)) return false;
  const char *stored = text(request, HASH);
  const char *approved = text(decision, HASH);
  if (!stored) {
    missing(id, "request", HASH);
  } else if (!equal(digest, stored)) {
    refuse(id, "request", "has content hash %s, and its stored content_hash is %s",
           digest, stored);
  } else if (!approved) {
    missing(id, "decision", HASH);
  } else if (!equal(digest, approved)) {
    refuse(id, "request", "has content hash %s, and its decision approved %s",
           digest, approved);
  } else {
    return true;
  }
  return false;
}

static bool uuid_v4(const char *s) {
  const char form[] = UUID_V4_FORM;
  if (strlen(s) != strlen(form)) return false;
  for (size_t i = 0; form[i]; i++) {
    const char *allowed = form[i] == 'y' ? UUID_V4_VARIANTS : LOWER_HEX;
    bool fixed = form[i] == '-' || form[i] == '4';
    if (fixed ? s[i] != form[i] : !strchr(allowed, s[i])) return false;
  }
  return true;
}
static const char *record_request_id(json_t *record) {
  json_t *keys = json_object_get(json_object_get(record, "dynamodb"), "Keys");
  const char *id = text(json_object_get(keys, KEY), "S");
  size_t prefix = strlen(DEV_PREFIX);
  const char *uuid = id && !strncmp(id, DEV_PREFIX, prefix) ? id + prefix : id;
  if (!uuid || !uuid_v4(uuid)) {
    const char *event_id = text(record, "eventID");
    log_stderr("record %s has no request_id key", event_id ? event_id : "unknown");
    return NULL;
  }
  log_stderr("approval received request_id=%s", id);
  return id;
}
static json_t *load_approved_decision(json_t *row, const char *id) {
  json_auto_t *decision = plain_item(row, id, true);
  if (!decision) return NULL;
  const char *verdict = text(decision, "decision");
  if (equal(verdict, "approved")) return json_incref(decision);
  if (!verdict) {
    missing(id, "decision", "decision");
  } else {
    refuse(id, "decision", "has decision %s, expected approved", verdict);
  }
  return NULL;
}
static json_t *load_pending_request(json_t *row, const char *id) {
  json_auto_t *request = plain_item(row, id, false);
  if (!request) return NULL;
  const char *status = text(request, "status");
  if (!status) {
    missing(id, "request", "status");
    return NULL;
  }
  if (equal(status, "pending")) return json_incref(request);
  log_stderr("approval skipped request_id=%s status=%s", id, status);
  return json_null();
}
static bool before_expiry(json_t *record, json_int_t deadline) {
  json_t *db = json_object_get(record, "dynamodb");
  json_t *created = json_object_get(db, "ApproximateCreationDateTime");
  time_t now = time(NULL);
  if (now == (time_t)-1 || now >= deadline) return false;
  if (json_is_integer(created)) return json_integer_value(created) < deadline;
  return json_is_real(created) && json_real_value(created) < (double)deadline;
}
static bool within_deadline(const char *id, json_t *decision, json_t *request,
                            json_t *record) {
  json_t *decided = json_object_get(decision, "decided_at");
  json_t *deadline = json_object_get(request, "approve_before");
  if (!json_is_integer(decided) || !json_is_integer(deadline)) {
    if (!json_is_integer(decided)) {
      refuse(id, "decision", "has no number attribute %s", "decided_at");
    } else {
      refuse(id, "request", "has no number attribute %s", "approve_before");
    }
    return false;
  }
  if (json_integer_value(decided) >= json_integer_value(deadline)) {
    refuse(id, "request",
           "expired at %" JSON_INTEGER_FORMAT
           ", and its decision was made at %" JSON_INTEGER_FORMAT,
           json_integer_value(deadline), json_integer_value(decided));
    return false;
  }
  if (before_expiry(record, json_integer_value(deadline))) return true;
  refuse(id, "request", "cannot confirm delivery before %" JSON_INTEGER_FORMAT,
         json_integer_value(deadline));
  return false;
}
static json_t *checked_message(json_t *record) {
  const char *id = record_request_id(record);
  if (!id) return NULL;
  json_auto_t *decision_row = read_item("DECISIONS_TABLE", id);
  if (!decision_row) return NULL;
  json_auto_t *request_row = read_item("APPROVALS_TABLE", id);
  if (!request_row) return NULL;
  json_auto_t *decision = load_approved_decision(decision_row, id);
  if (!decision) return NULL;
  json_auto_t *request = load_pending_request(request_row, id);
  if (json_is_null(request)) return json_null();
  if (!request || !within_deadline(id, decision, request, record)) return NULL;
  const char *kind = text(request, "kind");
  const char *app = message_app(id, kind, request);
  if (!app) return NULL;
  if (!valid_hash(id, request, decision)) return NULL;
  return json_pack("{s:s,s:s,s:s}", "app", app, "kind", kind, KEY, id);
}
static bool send_message(json_t *message) {
  const char *url = getenv("QUEUE_URL");
  if (!url || !*url) return false;
  char *body = encoded(message, 0);
  if (!body) return false;
  json_auto_t *payload =
      json_pack("{s:s,s:s}", "QueueUrl", url, "MessageBody", body);
  free(body);
  if (!payload) return false;
  json_auto_t *response = aws_call("sqs", "AmazonSQS.SendMessage", payload);
  if (!response) return false;
  log_stderr("approval forwarded kind=%s request_id=%s",
             text(message, "kind"), text(message, KEY));
  return true;
}
json_t *handle_event(json_t *event) {
  json_t *records = json_object_get(event, "Records");
  if (!json_is_array(records)) return NULL;
  json_auto_t *messages = json_array();
  if (!messages) return NULL;
  size_t i = 0;
  json_t *record = NULL;
  json_array_foreach(records, i, record) {
    json_auto_t *message = checked_message(record);
    if (!message) return NULL;
    if (json_is_null(message)) continue;
    if (json_array_append(messages, message)) return NULL;
  }
  json_t *message = NULL;
  json_array_foreach(messages, i, message) {
    if (!send_message(message)) return NULL;
  }
  return json_null();
}
