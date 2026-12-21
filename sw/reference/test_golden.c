#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <stddef.h>
#include <string.h>

#include "fir_ref.h"
#include "vec_io.h"

#define BOARD_BLOCKS 1000u
#define BOARD_SEED   0x5EED1000u

#define PATH_SIZE 512
#define NAME_SIZE 64

static const struct {
    const char *name;
    int blocks;
} expected_sets[] = {
    { "zeros",          2 },
    { "impulse",        4 },
    { "satmax",         4 },
    { "altmax",         4 },
    { "rounding",       3 },
    { "short_n",        6 },
    { "onehot",        32 },
    { "extreme_coef",   8 },
    { "random_n",     100 },
    { "random_sim",   100 }
};

#define N_EXPECTED (sizeof(expected_sets) / sizeof(expected_sets[0]))

/* Construct a path and reject truncation. */
static int make_path(char *dst, size_t size,
                     const char *dir, const char *filename)
{
    int n = snprintf(dst, size, "%s/%s", dir, filename);

    if (n < 0 || (size_t)n >= size) {
        fprintf(stderr, "ERROR: file path is too long: %s/%s\n",
                dir, filename);
        return -1;
    }

    return 0;
}

/* Find a vector set in the expected-set table. */
static int find_expected_set(const char *name)
{
    for (size_t i = 0; i < N_EXPECTED; i++) {
        if (strcmp(name, expected_sets[i].name) == 0)
            return (int)i;
    }

    return -1;
}

/* Load and verify one generated vector set. */
static int run_set(const char *dir, const char *name, int nblocks)
{
    char filename[NAME_SIZE + 32];
    char path[PATH_SIZE];

    int errors = 0;
    int bad = 0;

    int16_t *coef = NULL;
    int16_t *in   = NULL;
    int16_t *exp  = NULL;
    int16_t *nn   = NULL;

    if (nblocks <= 0) {
        fprintf(stderr, "ERROR: invalid block count for %s\n", name);
        return 1;
    }

    coef = malloc(sizeof(*coef) * 16u * (size_t)nblocks);
    in   = malloc(sizeof(*in) * 256u * (size_t)nblocks);
    exp  = malloc(sizeof(*exp) * 256u * (size_t)nblocks);
    nn   = malloc(sizeof(*nn) * (size_t)nblocks);

    if (!coef || !in || !exp || !nn) {
        fprintf(stderr, "ERROR: memory allocation failed for %s\n", name);
        bad = 1;
        goto cleanup;
    }

    /* Read coefficient vectors. */
    snprintf(filename, sizeof(filename), "%s_coef.hex", name);
    if (make_path(path, sizeof(path), dir, filename) != 0 ||
        read_hex16(path, coef, 16u * (size_t)nblocks) != 0) {
        fprintf(stderr, "ERROR: failed to read coefficients for %s\n", name);
        bad = 1;
        goto cleanup;
    }

    /* Read input vectors. */
    snprintf(filename, sizeof(filename), "%s_in.hex", name);
    if (make_path(path, sizeof(path), dir, filename) != 0 ||
        read_hex16(path, in, 256u * (size_t)nblocks) != 0) {
        fprintf(stderr, "ERROR: failed to read inputs for %s\n", name);
        bad = 1;
        goto cleanup;
    }

    /* Read expected output vectors. */
    snprintf(filename, sizeof(filename), "%s_exp.hex", name);
    if (make_path(path, sizeof(path), dir, filename) != 0 ||
        read_hex16(path, exp, 256u * (size_t)nblocks) != 0) {
        fprintf(stderr, "ERROR: failed to read expected outputs for %s\n",
                name);
        bad = 1;
        goto cleanup;
    }

    /* Read block lengths. */
    snprintf(filename, sizeof(filename), "%s_n.hex", name);
    if (make_path(path, sizeof(path), dir, filename) != 0 ||
        read_hex16(path, nn, (size_t)nblocks) != 0) {
        fprintf(stderr, "ERROR: failed to read block lengths for %s\n", name);
        bad = 1;
        goto cleanup;
    }

    for (int b = 0; b < nblocks; b++) {
        int n = nn[b];
        int16_t y[FIR_NMAX];

        if (n < 1 || n > (int)FIR_NMAX) {
            fprintf(stderr,
                    "ERROR: invalid N=%d in %s block %d (valid range 1..%u)\n",
                    n, name, b, (unsigned)FIR_NMAX);
            bad = 1;
            continue;
        }

        memset(y, 0, sizeof(y));

        fir_ref_block(&coef[16u * (size_t)b],
                      &in[256u * (size_t)b],
                      y,
                      (uint32_t)n);

        for (int i = 0; i < n; i++) {
            if (y[i] != exp[256u * (size_t)b + (size_t)i]) {
                if (errors < 5) {
                    printf("  MISMATCH %s block %d idx %d: "
                           "C=%d golden=%d\n",
                           name, b, i,
                           (int)y[i],
                           (int)exp[256u * (size_t)b + (size_t)i]);
                }
                errors++;
            }
        }
    }

cleanup:
    printf("%-13s %4d blocks  %s\n",
           name, nblocks, (bad || errors) ? "FAIL" : "PASS");

    free(coef);
    free(in);
    free(exp);
    free(nn);

    return bad || errors;
}

static int load_expected_fnv(const char *dir, uint32_t *expected_hash)
{
    char path[PATH_SIZE];
    unsigned int blocks;
    unsigned int seed;
    unsigned int hash;
    int trailing;

    if (make_path(path, sizeof(path), dir, "board_random.checksum") != 0)
        return -1;

    FILE *f = fopen(path, "r");
    if (!f) {
        perror(path);
        return -1;
    }

    int parsed = fscanf(f,
                        "%u blocks seed 0x%x fnv1a32 0x%x",
                        &blocks, &seed, &hash);

    if (parsed != 3) {
        fprintf(stderr, "ERROR: invalid checksum file format: %s\n", path);
        fclose(f);
        return -1;
    }

    /* Reject any non-whitespace trailing content. */
    do {
        trailing = fgetc(f);
    } while (trailing == ' ' || trailing == '\t' ||
             trailing == '\r' || trailing == '\n');

    if (trailing != EOF) {
        fprintf(stderr, "ERROR: unexpected trailing data in %s\n", path);
        fclose(f);
        return -1;
    }

    if (ferror(f)) {
        fprintf(stderr, "ERROR: error reading %s\n", path);
        fclose(f);
        return -1;
    }

    fclose(f);

    if (blocks != BOARD_BLOCKS) {
        fprintf(stderr,
                "ERROR: checksum block count is %u; expected %u\n",
                blocks, BOARD_BLOCKS);
        return -1;
    }

    if (seed != BOARD_SEED) {
        fprintf(stderr,
                "ERROR: checksum seed is 0x%08X; expected 0x%08X\n",
                seed, BOARD_SEED);
        return -1;
    }

    *expected_hash = (uint32_t)hash;
    return 0;
}

/* Verify that the manifest contains exactly the expected sets and counts. */
static int check_manifest(const char *dir)
{
    char path[PATH_SIZE];
    char line[256];
    char name[NAME_SIZE];
    int nblocks;
    char extra;

    int seen[N_EXPECTED] = { 0 };
    int fails = 0;

    if (make_path(path, sizeof(path), dir, "manifest.txt") != 0)
        return 1;

    FILE *m = fopen(path, "r");
    if (!m) {
        perror(path);
        return 1;
    }

    while (fgets(line, sizeof(line), m)) {
        /* Ignore blank lines. */
        if (line[strspn(line, " \t\r\n")] == '\0')
            continue;

        /* Require exactly two fields: set name and block count. */
        if (sscanf(line, "%63s %d %c", name, &nblocks, &extra) != 2) {
            fprintf(stderr, "FAIL: malformed manifest line: %s", line);
            fails++;
            continue;
        }

        int index = find_expected_set(name);

        if (index < 0) {
            fprintf(stderr, "FAIL: unexpected set '%s' in manifest\n", name);
            fails++;
            continue;
        }

        if (seen[index]) {
            fprintf(stderr, "FAIL: duplicate set '%s' in manifest\n", name);
            fails++;
            continue;
        }

        seen[index] = 1;

        if (nblocks != expected_sets[index].blocks) {
            fprintf(stderr,
                    "FAIL: set '%s' has %d blocks; expected %d\n",
                    name, nblocks, expected_sets[index].blocks);
            fails++;
            continue;
        }

        fails += run_set(dir, name, nblocks);
    }

    if (ferror(m)) {
        fprintf(stderr, "ERROR: failed while reading manifest\n");
        fails++;
    }

    fclose(m);

    for (size_t i = 0; i < N_EXPECTED; i++) {
        if (!seen[i]) {
            printf("FAIL: set '%s' missing from manifest\n",
                   expected_sets[i].name);
            fails++;
        }
    }

    return fails;
}

/* Regenerate the board-random sequence and verify its FNV-1a checksum. */
static int check_board_random(const char *dir)
{
    fir_rng_t r;
    uint32_t hash = FIR_FNV_INIT;
    uint32_t expected_hash;

    if (load_expected_fnv(dir, &expected_hash) != 0)
        return 1;

    fir_rng_seed(&r, BOARD_SEED);

    for (uint32_t i = 0; i < BOARD_BLOCKS; i++) {
        int16_t h[FIR_NTAPS];
        int16_t x[FIR_NMAX];
        int16_t y[FIR_NMAX];

        fir_ref_random_block(&r, i, h, x);
        fir_ref_block(h, x, y, FIR_NMAX);

        hash = fir_ref_fnv1a(hash, y, FIR_NMAX);
    }

    printf("board_random %u blocks  fnv1a32 = 0x%08X  %s\n",
           BOARD_BLOCKS,
           hash,
           (hash == expected_hash) ? "PASS" : "FAIL");

    if (hash != expected_hash) {
        fprintf(stderr,
                "ERROR: board checksum mismatch: C=0x%08X Python=0x%08X\n",
                hash, expected_hash);
        return 1;
    }

    return 0;
}

int main(int argc, char **argv)
{
    const char *dir = (argc > 1) ? argv[1] : "vectors";
    int fails = 0;

    printf("Golden FIR reference test\n");
    printf("Vector directory: %s\n\n", dir);

    fails += check_manifest(dir);
    fails += check_board_random(dir);

    printf("\nGolden test result: %s (%d failures)\n",
           fails ? "FAIL" : "PASS", fails);

    return fails ? 1 : 0;
}
