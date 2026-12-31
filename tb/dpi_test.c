/* SPDX-License-Identifier: Apache-2.0 - unmodified driver against the RTL in XSim */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "fir_driver.h"
#include "fir_ref.h"
#include "vec_io.h"

static FILE *csv;
static unsigned fails, blocks;

static void one(const char *set, int b, const int16_t *h, const int16_t *x,
                const int16_t *exp, uint32_t n)
{
    int16_t y[FIR_NMAX];
    int rc = fir_set_coefs(0, h);
    if (rc == FIR_OK) rc = fir_run(0, x, y, n);
    int ok = rc == FIR_OK && memcmp(y, exp, n * sizeof y[0]) == 0;
    blocks++;
    if (!ok) { fails++; printf("FAIL %s block %d rc=%d\n", set, b, rc); }
    fprintf(csv, "%s,%d,%u,%u,%s\n", set, b, (unsigned)n,
            (unsigned)(rc == FIR_OK ? fir_get_cycles(0) : 0), ok ? "PASS" : "FAIL");
}

static int16_t *load(const char *root, const char *set, const char *kind, size_t count)
{
    char p[600];
    int16_t *d = malloc(count * sizeof *d);
    snprintf(p, sizeof p, "%s/vectors/%s_%s.hex", root, set, kind);
    if (d && read_hex16(p, d, count) == 0) return d;
    free(d);
    return NULL;
}

int run_driver_test(void)
{
    const char *root = getenv("FIR_ROOT");
    char p[600], set[64];
    int nb, sets = 0;
    if (!root) root = ".";
    snprintf(p, sizeof p, "%s/results/xsim_cycles.csv", root);
    csv = fopen(p, "w");
    snprintf(p, sizeof p, "%s/vectors/manifest.txt", root);
    FILE *m = fopen(p, "r");
    if (!csv || !m || fir_init(0) != FIR_OK) { printf("DRIVER RESULT: FAIL (setup)\n"); return 0; }
    fprintf(csv, "set,block,n,cycles,result\n");

    while (fscanf(m, "%63s %d", set, &nb) == 2) {
        int16_t *h = load(root, set, "coef", 16u * nb), *x = load(root, set, "in", 256u * nb);
        int16_t *e = load(root, set, "exp", 256u * nb), *n = load(root, set, "n", nb);
        if (h && x && e && n)
            for (int b = 0; b < nb; b++)
                one(set, b, h + 16 * b, x + 256 * b, e + 256 * b, (uint32_t)n[b]);
        else { fails++; printf("FAIL cannot load set %s\n", set); }
        printf("set %s done\n", set);
        free(h); free(x); free(e); free(n);
        sets++;
    }
    fclose(m);

    fir_rng_t r;
    uint32_t hash = FIR_FNV_INIT;
    fir_rng_seed(&r, 0x5EED1000u);
    for (int i = 0; i < 1000; i++) {
        int16_t h[FIR_NTAPS], x[FIR_NMAX], ref[FIR_NMAX];
        fir_ref_random_block(&r, (uint32_t)i, h, x);
        fir_ref_block(h, x, ref, FIR_NMAX);
        one("board_random", i, h, x, ref, FIR_NMAX);
        hash = fir_ref_fnv1a(hash, ref, FIR_NMAX);
        if (i % 50 == 49) printf("random %d/1000\n", i + 1);
    }
    fclose(csv);
    printf("reference fnv1a32 = 0x%08X\n", (unsigned)hash);
    printf("DRIVER RESULT: %s (%d vector sets, %u blocks, %u failed)\n",
           (fails || !sets) ? "FAIL" : "PASS", sets, blocks, fails);
    return 0;
}
