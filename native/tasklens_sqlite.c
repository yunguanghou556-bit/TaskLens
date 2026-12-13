// Register the aggregate on each Drift connection without changing the database schema.
#define SQLITE_EXTRA_AUTOEXT tasklens_init
#include "../third_party/sqlite3/sqlite3.c"

typedef struct { sqlite3_int64 counts[4]; } TaskLensCounts;

static void tasklens_step(sqlite3_context *ctx, int argc, sqlite3_value **argv) {
    (void)argc;
    if (sqlite3_value_type(argv[0]) == SQLITE_NULL) return;
    const unsigned char *code = sqlite3_value_text(argv[0]);
    if (!code) { sqlite3_result_error_nomem(ctx); return; }
    const int len = sqlite3_value_bytes(argv[0]);
    if (len < 1 || len > 3 || code[0] != 'I') return;
    int slot;
    if (len == 1) slot = 0;
    else if (len == 2 && code[1] == 'I') slot = 1;
    else if (len == 3 && code[1] == 'I' && code[2] == 'I') slot = 2;
    else if (len == 2 && code[1] == 'V') slot = 3;
    else return;
    TaskLensCounts *state = sqlite3_aggregate_context(ctx, sizeof(TaskLensCounts));
    if (!state) { sqlite3_result_error_nomem(ctx); return; }
    state->counts[slot]++;
}

static void tasklens_final(sqlite3_context *ctx) {
    const TaskLensCounts *state = sqlite3_aggregate_context(ctx, 0);
    if (!state) { sqlite3_result_text(ctx, "[0,0,0,0]", -1, SQLITE_STATIC); return; }
    const sqlite3_int64 *c = state->counts;
    char result[96];
    sqlite3_snprintf(sizeof(result), result, "[%lld,%lld,%lld,%lld]", c[0], c[1], c[2], c[3]);
    sqlite3_result_text(ctx, result, -1, SQLITE_TRANSIENT);
}

int tasklens_init(sqlite3 *db) {
    return sqlite3_create_function(db, "tasklens_counts", 1,
        SQLITE_UTF8 | SQLITE_DETERMINISTIC | SQLITE_INNOCUOUS,
        0, 0, tasklens_step, tasklens_final);
}
