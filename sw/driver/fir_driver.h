#ifndef FIR_DRIVER_H
#define FIR_DRIVER_H

#include <stdint.h>
#include "fir_regs.h"

#include "fir_platform.h"
#if !defined(FIR_READ32) || !defined(FIR_WRITE32)
#error "fir_platform.h must define FIR_READ32(base, off) and FIR_WRITE32(base, off, val)"
#endif
#ifndef FIR_POLL_LIMIT
#define FIR_POLL_LIMIT 1000000u      // STATUS reads before fir_wait() gives up 
#endif

#define FIR_NTAPS_ 16u
#define FIR_NMAX_  256u

enum {
    FIR_OK        =  0,
    FIR_E_ID      = -1,   /* ID register mismatch: wrong base address or wrong bitstream */
    FIR_E_N       = -2,   /* block length outside 1..256, or N_SAMPLES readback mismatch   */
    FIR_E_TIMEOUT = -3,   /* DONE never set within FIR_POLL_LIMIT polls                    */
    FIR_E_HW      = -4    /* ERROR bit set, or a coefficient readback mismatch             */
};

/* Abort any computation and clear BUSY/DONE/ERROR/CYCLES (COEF, N_SAMPLES, buffers are kept). */
static inline void fir_soft_reset(uintptr_t base)
{
    FIR_WRITE32(base, FIR_REG_CTRL, FIR_CTRL_SOFT_RESET);
}

/* Soft-reset the IP, then check the ID (register_map.md section 5, step 1). */
static inline int fir_init(uintptr_t base)
{
    fir_soft_reset(base);
    return (FIR_READ32(base, FIR_REG_ID) == FIR_ID_VALUE) ? FIR_OK : FIR_E_ID;
}

/* Write the 16 coefficients (Q1.15) and read them back. */
static inline int fir_set_coefs(uintptr_t base, const int16_t coefs[FIR_NTAPS_])
{
    for (unsigned k = 0; k < FIR_NTAPS_; k++)
        FIR_WRITE32(base, FIR_REG_COEF(k), (uint32_t)(uint16_t)coefs[k]);
    for (unsigned k = 0; k < FIR_NTAPS_; k++)
        if ((int16_t)FIR_READ32(base, FIR_REG_COEF(k)) != coefs[k]) return FIR_E_HW;
    return FIR_OK;
}

/* Set N_SAMPLES (and read it back), then write n input samples. */
static inline int fir_load(uintptr_t base, const int16_t *samples, uint32_t n)
{
    if (n < 1u || n > FIR_NMAX_) return FIR_E_N;
    FIR_WRITE32(base, FIR_REG_N_SAMPLES, n);
    if (FIR_READ32(base, FIR_REG_N_SAMPLES) != n) return FIR_E_N;
    for (uint32_t i = 0; i < n; i++)
        FIR_WRITE32(base, FIR_REG_IN(i), (uint32_t)(uint16_t)samples[i]);
    return FIR_OK;
}

static inline void fir_start(uintptr_t base)
{
    FIR_WRITE32(base, FIR_REG_CTRL, FIR_CTRL_START);
}

static inline uint32_t fir_status(uintptr_t base)
{
    return FIR_READ32(base, FIR_REG_STATUS);
}

/* True when the DONE bit is set. */
static inline int fir_is_done(uintptr_t base)
{
    return (fir_status(base) & FIR_STATUS_DONE) != 0;
}

/* Poll until DONE. Stops on the ERROR bit or after FIR_POLL_LIMIT polls. */
static inline int fir_wait(uintptr_t base)
{
    for (uint32_t i = 0; i < FIR_POLL_LIMIT; i++) {
        uint32_t st = fir_status(base);
        if (st & FIR_STATUS_DONE)  return FIR_OK;
        if (st & FIR_STATUS_ERROR) return FIR_E_HW;
    }
    return FIR_E_TIMEOUT;
}


static inline int fir_read(uintptr_t base, int16_t *out, uint32_t n)
{
    if (n < 1u || n > FIR_NMAX_) return FIR_E_N;
    for (uint32_t i = 0; i < n; i++)
        out[i] = (int16_t)FIR_READ32(base, FIR_REG_OUT(i));
    return FIR_OK;
}

static inline uint32_t fir_get_cycles(uintptr_t base)
{
    return FIR_READ32(base, FIR_REG_CYCLES);
}

static inline int fir_run(uintptr_t base, const int16_t *in, int16_t *out, uint32_t n)
{
    int rc = fir_load(base, in, n);
    if (rc != FIR_OK) return rc;
    fir_start(base);
    rc = fir_wait(base);
    if (rc != FIR_OK) { fir_soft_reset(base); return rc; }
    return fir_read(base, out, n);
}

#endif
