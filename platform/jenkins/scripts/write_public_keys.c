#include <jansson.h>
#include <openssl/bn.h>
#include <openssl/evp.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { GROUP = 3, WIDTH = 4, FIRST_ID = 3, MAX_DIGITS = 16384 };

static BIGNUM *parse_positive_bn(const char *number, bool hex) {
  size_t digits = strlen(number);
  if (!digits || digits > MAX_DIGITS || (hex && digits % 2))
    return NULL;
  BIGNUM *value = NULL;
  int parsed = hex ? BN_hex2bn(&value, number) : BN_dec2bn(&value, number);
  if (!value || (size_t)parsed != digits ||
      BN_is_negative(value) || BN_is_zero(value)) {
    BN_free(value);
    return NULL;
  }
  return value;
}

static json_t *to_base64url(const unsigned char *bytes, int length) {
  unsigned char *encoded =
      malloc((size_t)(WIDTH * ((length + GROUP - 1) / GROUP)) + 1);
  if (!encoded)
    return NULL;
  json_t *result = NULL;
  int n = EVP_EncodeBlock(encoded, bytes, length);
  if (n <= 0)
    goto out_encoded;
  for (int i = 0; i < n; ++i) {
    if (encoded[i] == '+')
      encoded[i] = '-';
    if (encoded[i] == '/')
      encoded[i] = '_';
    if (encoded[i] == '=') {
      encoded[i] = 0;
      break;
    }
  }
  result = json_string((char *)encoded);
out_encoded:
  free(encoded);
  return result;
}

static json_t *encode(const char *number, bool hex) {
  BIGNUM *value = parse_positive_bn(number, hex);
  if (!value)
    return NULL;
  int length = hex ? (int)(strlen(number) / 2) : BN_num_bytes(value);
  unsigned char *bytes = malloc((size_t)length);
  json_t *result = NULL;
  if (bytes && BN_bn2binpad(value, bytes, length) == length)
    result = to_base64url(bytes, length);
  free(bytes);
  BN_free(value);
  return result;
}

static json_t *build_jwks(int argc, char **argv) {
  json_t *modulus = encode(argv[1], true);
  json_t *exponent = encode(argv[2], false);
  json_t *keys = json_array();
  bool ok = keys && modulus && exponent;
  for (int i = FIRST_ID; ok && i < argc; ++i) {
    json_t *key =
        json_pack("{s:s,s:s,s:s,s:s,s:O,s:O}", "kty", "RSA", "kid", argv[i],
                  "use", "sig", "alg", "RS256", "n", modulus, "e", exponent);
    if (!key) {
      ok = false;
      break;
    }
    ok = json_array_append_new(keys, key) == 0;
  }
  json_t *document = ok ? json_pack("{s:O}", "keys", keys) : NULL;
  json_decref(keys);
  json_decref(modulus);
  json_decref(exponent);
  return document;
}

int main(int argc, char **argv) {
  if (argc <= FIRST_ID)
    return EXIT_FAILURE;
  json_t *document = build_jwks(argc, argv);
  bool ok = document && json_dumpf(document, stdout, JSON_INDENT(2)) == 0 &&
            putchar('\n') != EOF && fflush(stdout) == 0;
  json_decref(document);
  return ok ? EXIT_SUCCESS : EXIT_FAILURE;
}
