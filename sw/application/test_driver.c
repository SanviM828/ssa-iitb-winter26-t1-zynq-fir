#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "fir_driver.h"
#include "fir_mock.h"
#include "fir_ref.h"
#include "vec_io.h"
#include "fir_platform.h"
#define BASE         0u
#define MAX_BLOCKS   1000
#define BOARD_BLOCKS 1000
#define BOARD_SEED   0x5EED1000u

static int failures;
#define CHECK(cond, msg) do { if (!(cond)) { printf("  FAIL: %s (line %d)\n", msg, __LINE__); failures++; } } while (0)

/* Sets and block counts written by scripts/gen_vectors.py. */
static const struct { const char *name; int blocks; } expected_sets[] = {
    { "zeros",         2 },
    { "impulse",       4 },
    { "satmax",        4 },
    { "altmax",        4 },
    { "rounding",      3 },
    { "short_n",       6 },
    { "onehot",       32 },
    { "extreme_coef",  8 },
    { "random_n",    100 },
    { "random_sim",  100 },
};
#define N_EXPECTED (sizeof expected_sets / sizeof expected_sets[0])

static int run_set(const char *dir, const char *name, int nblocks)
{
    char p[512];
    int16_t *coef = NULL, *in = NULL, *want = NULL, *nn = NULL;
    int bad = 0, errors = 0;

    if (nblocks < 1 || nblocks > MAX_BLOCKS) {
        printf("driver/%-12s bad block count %d  FAIL\n", name, nblocks);
        return 1;
    }
    coef = malloc(sizeof *coef * 16u  * (size_t)nblocks);
    in   = malloc(sizeof *in   * 256u * (size_t)nblocks);
    want = malloc(sizeof *want * 256u * (size_t)nblocks);
    nn   = malloc(sizeof *nn   *        (size_t)nblocks);
    if (!coef || !in || !want || !nn) { perror("malloc"); bad = 1; goto done; }

    snprintf(p, sizeof p, "%s/%s_coef.hex", dir, name); bad |= read_hex16(p, coef, 16u  * (size_t)nblocks);
    snprintf(p, sizeof p, "%s/%s_in.hex",   dir, name); bad |= read_hex16(p, in,   256u * (size_t)nblocks);
    snprintf(p, sizeof p, "%s/%s_exp.hex",  dir, name); bad |= read_hex16(p, want, 256u * (size_t)nblocks);
    snprintf(p, sizeof p, "%s/%s_n.hex",    dir, name); bad |= read_hex16(p, nn,          (size_t)nblocks);
    if (bad) goto done;

    for (int b = 0; b < nblocks; b++)
        if (nn[b] < 1 || nn[b] > 256) {
            printf("  %s block %d: invalid N = %d in _n.hex\n", name, b, nn[b]);
            bad = 1;
        }
    if (bad) goto done;

    for (int b = 0; b < nblocks; b++) {
        int16_t y[256] = {0};
        int rc = fir_set_coefs(BASE, &coef[16 * b]);
        if (rc == FIR_OK) rc = fir_run(BASE, &in[256 * b], y, (uint32_t)nn[b]);
        if (rc != FIR_OK) { printf("  %s block %d: driver error %d\n", name, b, rc); errors++; continue; }
        for (int i = 0; i < nn[b]; i++)
            if (y[i] != want[256 * b + i]) {
                if (errors < 5) printf("  MISMATCH %s block %d idx %d\n", name, b, i);
                errors++;
            }
    }

done:
    printf("driver/%-12s %4d blocks  %s\n", name, nblocks, (bad || errors) ? "FAIL" : "PASS");
    free(coef); free(in); free(want); free(nn);       /* free(NULL) is safe */
    return bad || errors;
}

/* Reads vectors/board_random.checksum, written by gen_vectors.py as:
 *     "<blocks> blocks seed 0x<SEED> fnv1a32 0x<HASH>\n"
 * Checks the format, the block count, the seed, and that the hash fits in 32 bits.
 * Returns 0 on success. */

static int load_expected_fnv(const char *dir, uint32_t *out)
{
    char p[512], buf[128];
    unsigned int blocks = 0;
    unsigned int seed = 0;
    unsigned int fnv = 0;
    int used = 0;

    snprintf(p, sizeof p, "%s/board_random.checksum", dir);

    FILE *f = fopen(p, "r");
    if (!f) {
        perror(p);
        return -1;
    }

    char *got = fgets(buf, sizeof buf, f);
    fclose(f);

    if (!got) {
        fprintf(stderr, "%s: empty file\n", p);
        return -1;
    }

    if (strchr(buf, '-') ||
        sscanf(buf,
               "%u blocks seed 0x%x fnv1a32 0x%x%n",
               &blocks, &seed, &fnv, &used) != 3) {
        fprintf(stderr,
                "%s: malformed (expected '<n> blocks seed 0x<seed> fnv1a32 0x<hash>')\n",
                p);
        return -1;
    }

    for (const char *t = buf + used; *t; t++) {
        if (*t != ' ' && *t != '\t' &&
            *t != '\r' && *t != '\n') {
            fprintf(stderr,
                    "%s: unexpected text after the checksum\n", p);
            return -1;
        }
    }

    if (blocks != BOARD_BLOCKS || seed != BOARD_SEED) {
        fprintf(stderr,
                "%s: says %u blocks seed 0x%08X, "
                "this test uses %u blocks seed 0x%08X\n",
                p, blocks, seed, BOARD_BLOCKS, BOARD_SEED);
        return -1;
    }

    *out = (uint32_t)fnv;
    return 0;
}


static void protocol_tests(void)
{
    int16_t h[16], x[256], y[256];
    int failures_before = failures;
    for (int k = 0; k < 16; k++) h[k] = (int16_t)(100 * (k + 1));
    for (int i = 0; i < 256; i++) x[i] = (int16_t)(i * 7 - 900);

    mock_reset_all();
    CHECK(fir_init(BASE) == FIR_OK, "init with correct ID");
    mock_set_id(0x12345678u);
    CHECK(fir_init(BASE) == FIR_E_ID, "init detects wrong ID");
    mock_reset_all();
    fir_init(BASE);

    CHECK(fir_load(BASE, x, 0) == FIR_E_N, "driver rejects n = 0");
    CHECK(fir_load(BASE, x, 257) == FIR_E_N, "driver rejects n = 257");
    FIR_WRITE32(BASE, FIR_REG_N_SAMPLES, 0x300u);
    CHECK(FIR_READ32(BASE, FIR_REG_N_SAMPLES) == 256u, "N_SAMPLES 0x300 rejected (no aliasing to 256)");
    FIR_WRITE32(BASE, FIR_REG_N_SAMPLES, 0u);
    CHECK(FIR_READ32(BASE, FIR_REG_N_SAMPLES) == 256u, "N_SAMPLES 0 rejected");
    FIR_WRITE32(BASE, FIR_REG_N_SAMPLES, 17u);
    CHECK(FIR_READ32(BASE, FIR_REG_N_SAMPLES) == 17u, "N_SAMPLES 17 accepted");

    CHECK(fir_set_coefs(BASE, h) == FIR_OK, "set coefs + readback");
    CHECK(fir_load(BASE, x, 256) == FIR_OK, "load 256 samples");
    CHECK((fir_status(BASE) & (FIR_STATUS_BUSY | FIR_STATUS_DONE | FIR_STATUS_ERROR)) == 0, "idle before start");

    fir_start(BASE);
    CHECK(fir_status(BASE) & FIR_STATUS_BUSY, "BUSY after start (first poll)");
    CHECK(FIR_READ32(BASE, FIR_REG_OUT(0)) == 0u, "OUT_BUF reads 0 while BUSY");
    FIR_WRITE32(BASE, FIR_REG_COEF(0), 0x7FFFu);
    CHECK((int16_t)FIR_READ32(BASE, FIR_REG_COEF(0)) == h[0], "COEF write ignored while BUSY");
    fir_start(BASE);                                      /* START while BUSY */
    /* Mock latency is 4 polls, so the block cannot finish during this first poll: ERROR is seen. */
    CHECK(fir_wait(BASE) == FIR_E_HW, "second START raised ERROR while BUSY");

    int done = 0;                                         /* bounded: fail instead of hanging */
    for (int i = 0; i < 1000 && !done; i++) done = fir_is_done(BASE);
    CHECK(done, "block finishes within 1000 polls");
    CHECK(fir_status(BASE) & FIR_STATUS_ERROR, "ERROR sticky after START-while-BUSY");
    CHECK(fir_is_done(BASE) && fir_is_done(BASE), "DONE sticky across reads");
    /* Mock-only value (N + 16 placeholder). Against RTL, replace with a range check or just log it. */
    CHECK(fir_get_cycles(BASE) == 256u + 16u, "CYCLES readable after DONE (mock value)");

    CHECK(fir_read(BASE, y, 256) == FIR_OK, "read 256 outputs");
    int16_t ref[256]; fir_ref_block(h, x, ref, 256);
    CHECK(memcmp(y, ref, sizeof y) == 0, "outputs match C reference (circular with the mock; protocol check only)");

    CHECK(fir_run(BASE, x, y, 256) == FIR_OK, "next fir_run succeeds (ERROR/DONE cleared by accepted START)");
    CHECK(!(fir_status(BASE) & FIR_STATUS_ERROR), "ERROR cleared by accepted START");

    FIR_WRITE32(BASE, FIR_REG_CTRL, FIR_CTRL_SOFT_RESET);
    CHECK(fir_status(BASE) == 0u, "SOFT_RESET clears BUSY/DONE/ERROR");
    CHECK(fir_get_cycles(BASE) == 0u, "SOFT_RESET clears CYCLES");
    CHECK((int16_t)FIR_READ32(BASE, FIR_REG_COEF(3)) == h[3], "SOFT_RESET keeps COEF");
    FIR_WRITE32(BASE, FIR_REG_ID, 0u);
    CHECK(FIR_READ32(BASE, FIR_REG_ID) == FIR_ID_VALUE, "ID is read-only");
    CHECK(FIR_READ32(BASE, 0x054u) == 0u && FIR_READ32(BASE, 0xC00u) == 0u, "reserved offsets read 0");

    /* ---- write strobes (register_map.md 4.1) and lane-masked N_SAMPLES validation (3.3, R2) ---- */
    mock_reset_all(); fir_init(BASE);
    FIR_WRITE32(BASE, FIR_REG_COEF(0), 0x1111u);
    mock_write_strb(FIR_REG_COEF(0), 0x7FFFu, 0x1u);
    CHECK((int16_t)FIR_READ32(BASE, FIR_REG_COEF(0)) == 0x1111, "COEF write with WSTRB=0001 ignored");
    mock_write_strb(FIR_REG_COEF(0), 0x7FFFu, 0xCu);
    CHECK((int16_t)FIR_READ32(BASE, FIR_REG_COEF(0)) == 0x1111, "COEF write with WSTRB=1100 ignored");
    mock_write_strb(FIR_REG_COEF(0), 0u, 0x0u);
    CHECK((int16_t)FIR_READ32(BASE, FIR_REG_COEF(0)) == 0x1111, "COEF write with WSTRB=0000 ignored");
    mock_write_strb(FIR_REG_COEF(0), 0xABCD0123u, 0x3u);
    CHECK((int16_t)FIR_READ32(BASE, FIR_REG_COEF(0)) == 0x0123, "COEF write with WSTRB=0011 stores bits 15:0 only");
    mock_write_strb(FIR_REG_COEF(1), 0x8000u, 0xFu);
    CHECK(FIR_READ32(BASE, FIR_REG_COEF(1)) == 0xFFFF8000u, "COEF reads sign-extended");

    mock_write_strb(FIR_REG_N_SAMPLES, 0x00010005u, 0x3u);
    CHECK(FIR_READ32(BASE, FIR_REG_N_SAMPLES) == 5u, "N_SAMPLES: unstrobed upper lanes count as 0 (accepted)");
    mock_write_strb(FIR_REG_N_SAMPLES, 0x00010007u, 0xFu);
    CHECK(FIR_READ32(BASE, FIR_REG_N_SAMPLES) == 5u, "N_SAMPLES: full-word value 0x10007 rejected");
    mock_write_strb(FIR_REG_N_SAMPLES, 0x9u, 0x1u);
    CHECK(FIR_READ32(BASE, FIR_REG_N_SAMPLES) == 5u, "N_SAMPLES: WSTRB=0001 ignored");
    mock_write_strb(FIR_REG_N_SAMPLES, 257u, 0xFu);
    CHECK(FIR_READ32(BASE, FIR_REG_N_SAMPLES) == 5u, "N_SAMPLES: 257 rejected");
    mock_write_strb(FIR_REG_N_SAMPLES, 256u, 0xFu);
    CHECK(FIR_READ32(BASE, FIR_REG_N_SAMPLES) == 256u, "N_SAMPLES: 256 accepted");

    mock_write_strb(FIR_REG_CTRL, FIR_CTRL_START, 0x2u);
    CHECK(fir_status(BASE) == 0u, "START with WSTRB=0010 ignored");
    FIR_WRITE32(BASE, FIR_REG_CTRL, FIR_CTRL_START | FIR_CTRL_SOFT_RESET);
    CHECK(fir_status(BASE) == 0u, "SOFT_RESET wins over START, no ERROR");

    /* ---- SOFT_RESET keeps N_SAMPLES: fir_load must rewrite it every block ---- */
    mock_reset_all(); fir_init(BASE);
    FIR_WRITE32(BASE, FIR_REG_N_SAMPLES, 40u);
    fir_soft_reset(BASE);
    CHECK(FIR_READ32(BASE, FIR_REG_N_SAMPLES) == 40u, "SOFT_RESET keeps N_SAMPLES (does not restore 256)");
    CHECK(fir_load(BASE, x, 256) == FIR_OK && FIR_READ32(BASE, FIR_REG_N_SAMPLES) == 256u, "fir_load writes N=256 explicitly");

    /* ---- timeout recovery: fir_run soft-resets the IP ---- */
    mock_reset_all(); fir_init(BASE); fir_set_coefs(BASE, h);
    mock_set_latency(FIR_POLL_LIMIT + 10);
    CHECK(fir_run(BASE, x, y, 256) == FIR_E_TIMEOUT, "fir_run reports timeout when DONE never comes");
    CHECK(fir_status(BASE) == 0u, "IP left idle (soft-reset) after timeout");
    mock_set_latency(4);
    CHECK(fir_run(BASE, x, y, 256) == FIR_OK, "fir_run works again after recovery");

    printf("driver/protocol rules       %s\n", (failures == failures_before) ? "PASS" : "FAIL");
}

int main(int argc, char **argv)
{
    const char *dir = argc > 1 ? argv[1] : "vectors";
    char p[512], name[64], line[256];
    int nblocks, fails = 0, lineno = 0;
    int seen[N_EXPECTED] = {0};

    mock_reset_all();
    if (fir_init(BASE) != FIR_OK) { printf("FAIL: fir_init on fresh mock\n"); return 1; }

    snprintf(p, sizeof p, "%s/manifest.txt", dir);
    FILE *m = fopen(p, "r");
    if (!m) { perror(p); return 2; }

    while (fgets(line, sizeof line, m)) {
        lineno++;
        if (!strchr(line, '\n') && !feof(m)) {            /* line longer than the buffer */
            printf("FAIL: manifest line %d too long\n", lineno); fails++;
            int c; while ((c = fgetc(m)) != '\n' && c != EOF) { }
            continue;
        }
        char *s = line + strspn(line, " \t\r\n");
        if (*s == '\0' || *s == '#') continue;            /* blank or comment */
        char extra[2];
        if (sscanf(s, "%63s %d %1s", name, &nblocks, extra) != 2) {
            printf("FAIL: manifest line %d malformed: %s", lineno, line); fails++;
            continue;
        }
        size_t idx = N_EXPECTED;
        for (size_t i = 0; i < N_EXPECTED; i++)
            if (strcmp(name, expected_sets[i].name) == 0) { idx = i; break; }
        if (idx == N_EXPECTED) { printf("FAIL: manifest lists unexpected set '%s'\n", name); fails++; continue; }
        if (seen[idx])         { printf("FAIL: manifest lists '%s' twice\n", name); fails++; continue; }
        seen[idx] = 1;
        if (nblocks != expected_sets[idx].blocks) {
            printf("FAIL: set '%s' has %d blocks in manifest, expected %d\n",
                   name, nblocks, expected_sets[idx].blocks);
            fails++; continue;
        }
        fails += run_set(dir, name, nblocks);
    }
    fclose(m);

    for (size_t i = 0; i < N_EXPECTED; i++)
        if (!seen[i]) {
            printf("FAIL: set '%s' missing from manifest\n", expected_sets[i].name);
            fails++;
        }

    /* ---- 1000-block random test: checksum compared with the Python golden model's value ---- */
    fir_rng_t r; fir_rng_seed(&r, BOARD_SEED);
    uint32_t hsh = FIR_FNV_INIT;
    int rand_ok = 1;
    for (uint32_t i = 0; i < BOARD_BLOCKS; i++) {
        int16_t h[FIR_NTAPS], x[FIR_NMAX], y[FIR_NMAX];
        fir_ref_random_block(&r, i, h, x);
        if (fir_set_coefs(BASE, h) != FIR_OK || fir_run(BASE, x, y, FIR_NMAX) != FIR_OK) {
            printf("  random block %u: driver error\n", (unsigned)i);
            rand_ok = 0;
            break;
        }
        hsh = fir_ref_fnv1a(hsh, y, FIR_NMAX);
    }
    if (!rand_ok) {
        printf("driver/board_random 1000 blocks  FAIL\n");
        fails++;
    } else {
        uint32_t expect;
        if (load_expected_fnv(dir, &expect) != 0) {
            printf("driver/board_random 1000 blocks  FAIL (expected checksum missing or invalid)\n");
            fails++;
        } else if (hsh != expect) {
            printf("driver/board_random 1000 blocks  FAIL: fnv1a32 0x%08X != Python 0x%08X\n", hsh, expect);
            fails++;
        } else {
            printf("driver/board_random 1000 blocks  PASS  fnv1a32 = 0x%08X\n", hsh);
        }
    }

    protocol_tests();
    return (fails || failures) ? 1 : 0;
}