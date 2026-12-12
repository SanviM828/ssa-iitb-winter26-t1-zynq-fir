#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "fir_ref.h"
#include "vec_io.h"

static int run_set(const char *dir, const char *name, int nblocks)
{
    char p[512];
    int16_t *coef = malloc(sizeof(int16_t) * 16 * nblocks);
    int16_t *in   = malloc(sizeof(int16_t) * 256 * nblocks);
    int16_t *exp  = malloc(sizeof(int16_t) * 256 * nblocks);
    int16_t *nn   = malloc(sizeof(int16_t) * nblocks);
    int bad = 0;
    snprintf(p, sizeof p, "%s/%s_coef.hex", dir, name); bad |= read_hex16(p, coef, 16 * nblocks);
    snprintf(p, sizeof p, "%s/%s_in.hex",   dir, name); bad |= read_hex16(p, in,   256 * nblocks);
    snprintf(p, sizeof p, "%s/%s_exp.hex",  dir, name); bad |= read_hex16(p, exp,  256 * nblocks);
    snprintf(p, sizeof p, "%s/%s_n.hex",    dir, name); bad |= read_hex16(p, nn,   nblocks);
    int errors = 0;
    if (!bad) {
        for (int b = 0; b < nblocks; b++) {
            int16_t y[256];
            memset(y, 0, sizeof y);
            fir_ref_block(&coef[16 * b], &in[256 * b], y, (uint32_t)nn[b]);
            for (int i = 0; i < nn[b]; i++)
                if (y[i] != exp[256 * b + i]) {
                    if (errors < 5) printf("  MISMATCH %s block %d idx %d: C=%d golden=%d\n", name, b, i, y[i], exp[256 * b + i]);
                    errors++;
                }
        }
    }
    printf("%-11s %4d blocks  %s\n", name, nblocks, (bad || errors) ? "FAIL" : "PASS");
    free(coef); free(in); free(exp); free(nn);
    return bad || errors;
}

int main(int argc, char **argv)
{
    const char *dir = argc > 1 ? argv[1] : "vectors";
    char p[512], name[64];
    int nblocks, fails = 0;
    snprintf(p, sizeof p, "%s/manifest.txt", dir);
    FILE *m = fopen(p, "r");
    if (!m) { perror(p); return 2; }
    while (fscanf(m, "%63s %d", name, &nblocks) == 2) fails += run_set(dir, name, nblocks);
    fclose(m);

    /* 1000-block random test, regenerated with the shared PRNG, compared by checksum */
    fir_rng_t r;
    fir_rng_seed(&r, 0x5EED1000u);
    uint32_t hsh = FIR_FNV_INIT;
    for (uint32_t i = 0; i < 1000; i++) {
        int16_t h[FIR_NTAPS], x[FIR_NMAX], y[FIR_NMAX];
        fir_ref_random_block(&r, i, h, x);
        fir_ref_block(h, x, y, FIR_NMAX);
        hsh = fir_ref_fnv1a(hsh, y, FIR_NMAX);
    }
    printf("board_random 1000 blocks  fnv1a32 = 0x%08X\n", hsh);
    return fails ? 1 : 0;
}
