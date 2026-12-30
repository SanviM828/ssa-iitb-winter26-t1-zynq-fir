
/* SPDX-License-Identifier: Apache-2.0
 * Common FIR accelerator driver implementation.
 * Platform-specific register access is supplied by fir_platform.h.
 */

#include "fir_driver.h"
#include "fir_platform.h"

#if !defined(FIR_READ32) || !defined(FIR_WRITE32)
#error "fir_platform.h must define FIR_READ32(base, off) and FIR_WRITE32(base, off, val)"
#endif

void fir_soft_reset(uintptr_t base)
{
    FIR_WRITE32(base, FIR_REG_CTRL, FIR_CTRL_SOFT_RESET);
}

int fir_init(uintptr_t base)
{
    fir_soft_reset(base);

    return (FIR_READ32(base, FIR_REG_ID) == FIR_ID_VALUE)
           ? FIR_OK : FIR_E_ID;
}

int fir_set_coefs(uintptr_t base,
                  const int16_t coefs[FIR_NTAPS_])
{
    for (unsigned k = 0; k < FIR_NTAPS_; k++) {
        FIR_WRITE32(base, FIR_REG_COEF(k),
                    (uint32_t)(uint16_t)coefs[k]);
    }

    for (unsigned k = 0; k < FIR_NTAPS_; k++) {
        if ((int16_t)FIR_READ32(base, FIR_REG_COEF(k)) != coefs[k]) {
            return FIR_E_HW;
        }
    }

    return FIR_OK;
}

int fir_load(uintptr_t base,
             const int16_t *samples,
             uint32_t n)
{
    if (n < 1u || n > FIR_NMAX_) {
        return FIR_E_N;
    }

    FIR_WRITE32(base, FIR_REG_N_SAMPLES, n);

    if (FIR_READ32(base, FIR_REG_N_SAMPLES) != n) {
        return FIR_E_N;
    }

    for (uint32_t i = 0; i < n; i++) {
        FIR_WRITE32(base, FIR_REG_IN(i),
                    (uint32_t)(uint16_t)samples[i]);
    }

    return FIR_OK;
}

void fir_start(uintptr_t base)
{
    FIR_WRITE32(base, FIR_REG_CTRL, FIR_CTRL_START);
}

uint32_t fir_status(uintptr_t base)
{
    return FIR_READ32(base, FIR_REG_STATUS);
}

int fir_is_done(uintptr_t base)
{
    return (fir_status(base) & FIR_STATUS_DONE) != 0u;
}

int fir_wait(uintptr_t base)
{
    for (uint32_t i = 0; i < FIR_POLL_LIMIT; i++) {
        uint32_t st = fir_status(base);

        /* ERROR takes priority: ERROR and DONE can both be set. */
        if (st & FIR_STATUS_ERROR) {
            return FIR_E_HW;
        }

        if (st & FIR_STATUS_DONE) {
            return FIR_OK;
        }
    }

    return FIR_E_TIMEOUT;
}

int fir_read(uintptr_t base,
             int16_t *out,
             uint32_t n)
{
    if (n < 1u || n > FIR_NMAX_) {
        return FIR_E_N;
    }

    for (uint32_t i = 0; i < n; i++) {
        out[i] = (int16_t)FIR_READ32(base, FIR_REG_OUT(i));
    }

    return FIR_OK;
}

uint32_t fir_get_cycles(uintptr_t base)
{
    return FIR_READ32(base, FIR_REG_CYCLES);
}

int fir_run(uintptr_t base,
            const int16_t *in,
            int16_t *out,
            uint32_t n)
{
    int rc = fir_load(base, in, n);

    if (rc != FIR_OK) {
        return rc;
    }

    fir_start(base);

    rc = fir_wait(base);

    if (rc != FIR_OK) {
        fir_soft_reset(base);
        return rc;
    }

    return fir_read(base, out, n);
}
