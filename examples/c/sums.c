// Has Calculator work out 7 × 6, from C.
//
//   sh build.sh && sh examples/build.sh && build/sums-c

#include "computer_use.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static const uint8_t *bytes(const char *words) { return (const uint8_t *)words; }

/// What a tool said, as JSON. The caller frees it.
static char *use(uint64_t session, const char *tool, const char *given) {
    uint64_t length = 0;
    int32_t status = computer_use_call(session, bytes(tool), strlen(tool), bytes(given), strlen(given), &length);
    char *said = calloc(length + 1, 1);
    if (status == COMPUTER_USE_OK) status = computer_use_answer(session, (uint8_t *)said, length);
    if (status == COMPUTER_USE_OK) return said;
    fprintf(stderr, "%s failed: %d\n", tool, status);
    exit(1);
}

int main(void) {
    const char *name = "Sums";
    uint64_t session = 0;
    if (computer_use_open(bytes(name), strlen(name), COMPUTER_USE_ASK, &session) != COMPUTER_USE_OK) return 1;

    free(use(session, "open", "{\"app\": \"Calculator\"}"));
    free(use(session, "act", "{\"steps\": [{\"do\": \"press\", \"key\": \"Escape\"}, {\"do\": \"type\", \"text\": \"7*6=\"}]}"));
    char *said = use(session, "view", "{\"read\": true}");
    puts(said);
    free(said);
    return computer_use_close(session) == COMPUTER_USE_OK ? 0 : 1;
}
