#pragma once
#include <stdbool.h>

// Odpowiedzi to JSON {"ok": ...} lub {"error": "..."}; zwalniaj przez ariva_free.
// Callback z pytaniem zwraca JSON zaalokowany przez malloc (strdup) albo NULL.
typedef char *(*ariva_ask_fn)(void *ctx, const char *params);
typedef void (*ariva_progress_fn)(void *ctx, double fraction);

char *ariva_login(const char *request, ariva_ask_fn callback, void *ctx);
void ariva_logout(void);
char *ariva_check_device(const char *request);
char *ariva_install(const char *request, ariva_progress_fn progress, ariva_ask_fn choose, void *ctx);
char *ariva_refresh(const char *request, ariva_progress_fn progress, ariva_ask_fn choose, void *ctx);
char *ariva_list_apps(const char *request);
char *ariva_unpack_ipa(const char *request);
char *ariva_export_certificate(ariva_ask_fn choose, void *ctx);
typedef void (*ariva_event_fn)(void *ctx, const char *event);
char *ariva_pair_host(const char *request, ariva_event_fn event, void *ctx);
void ariva_pair_cancel(void);
bool ariva_ipa_icon(const char *ipa, const char *out);
void ariva_free(char *value);
