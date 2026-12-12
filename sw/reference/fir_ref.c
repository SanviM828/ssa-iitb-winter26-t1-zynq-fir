#include "fir_ref.h"

void fir_ref_block(const int16_t h[FIR_NTAPS], const int16_t *x, int16_t *y, uint32_t n)
{
    for (uint32_t i = 0; i < n; i++) {
        int64_t acc = 0;
        for (uint32_t k = 0; k < FIR_NTAPS && k <= i; k++)
            acc += (int64_t)h[k] * (int64_t)x[i - k];
        acc = (acc + 0x4000) >> 15;              
        if (acc > 32767)  acc = 32767;
        if (acc < -32768) acc = -32768;
        y[i] = (int16_t)acc;
    }
}

void fir_rng_seed(fir_rng_t *r, uint32_t seed) { r->s = seed ? seed : 1u; }

uint32_t fir_rng_next(fir_rng_t *r)
{
    uint32_t s = r->s;
    s ^= s << 13;
    s ^= s >> 17;
    s ^= s << 5;
    r->s = s;
    return s;
}

int16_t fir_rng_s16(fir_rng_t *r) { return (int16_t)(uint16_t)(fir_rng_next(r) >> 16); }

int16_t fir_rng_small(fir_rng_t *r, int lim)
{
    return (int16_t)((int)((fir_rng_next(r) >> 8) % (uint32_t)(2 * lim + 1)) - lim);
}

void fir_ref_random_block(fir_rng_t *r, uint32_t i, int16_t h[FIR_NTAPS], int16_t x[FIR_NMAX])
{
    for (uint32_t k = 0; k < FIR_NTAPS; k++)
        h[k] = (i % 2 == 0) ? fir_rng_s16(r) : fir_rng_small(r, 1024);
    for (uint32_t n = 0; n < FIR_NMAX; n++)
        x[n] = fir_rng_s16(r);
}

uint32_t fir_ref_fnv1a(uint32_t hash, const int16_t *y, uint32_t n)
{
    for (uint32_t i = 0; i < n; i++) {
        uint16_t v = (uint16_t)y[i];
        hash ^= (uint8_t)(v & 0xFF);       hash *= 0x01000193u;
        hash ^= (uint8_t)((v >> 8) & 0xFF); hash *= 0x01000193u;
    }
    return hash;
}
