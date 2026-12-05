#pragma once

// Odpowiedzi to JSON {"ok": ...} lub {"error": "..."}; zwalniaj przez ariva_free.
// Callback 2FA zwraca napis zaalokowany przez malloc (strdup) albo NULL.
typedef char *(*ariva_two_factor_fn)(void *ctx, const char *params);
typedef void (*ariva_progress_fn)(void *ctx, double fraction);

char *ariva_login(const char *request, ariva_two_factor_fn callback, void *ctx);
void ariva_logout(void);
char *ariva_check_device(const char *request);
char *ariva_install(const char *request, ariva_progress_fn progress, void *ctx);
void ariva_free(char *value);
