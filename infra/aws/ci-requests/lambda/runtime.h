#ifndef CI_REQUESTS_RUNTIME_H
#define CI_REQUESTS_RUNTIME_H
#include <jansson.h>

json_t *handle_event(json_t *event);
json_t *aws_call(const char *service, const char *target, json_t *payload);
#endif
