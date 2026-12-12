#ifndef FIR_REF_H
#define FIR_REF_H
#include <stdint.h>

#define FIR_NTAPS 16u
#define FIR_NMAX  256u

void fir_ref_block(const int16_t h[FIR_NTAPS], const int16_t *x, int16_t *y, uint32_t n);

typedef struct { uint32_t s; } fir_rng_t;
void     fir_rng_seed(fir_rng_t *r, uint32_t seed);
uint32_t fir_rng_next(fir_rng_t *r);
int16_t  fir_rng_s16(fir_rng_t *r);
int16_t  fir_rng_small(fir_rng_t *r, int lim);

void fir_ref_random_block(fir_rng_t *r, uint32_t i, int16_t h[FIR_NTAPS], int16_t x[FIR_NMAX]);

uint32_t fir_ref_fnv1a(uint32_t hash, const int16_t *y, uint32_t n);
#define FIR_FNV_INIT 0x811C9DC5u

#endif
