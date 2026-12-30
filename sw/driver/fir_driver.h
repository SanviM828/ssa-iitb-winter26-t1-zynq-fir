
#ifndef FIR_DRIVER_H
#define FIR_DRIVER_H

#include <stdint.h>
#include "fir_regs.h"

#ifndef FIR_POLL_LIMIT
#define FIR_POLL_LIMIT 1000000u
#endif

#define FIR_NTAPS_ 16u
#define FIR_NMAX_  256u

enum {
    FIR_OK        =  0,
    FIR_E_ID      = -1,
    FIR_E_N       = -2,
    FIR_E_TIMEOUT = -3,
    FIR_E_HW      = -4
};

/* Clear BUSY, DONE, ERROR and CYCLES.
 * Coefficients, N_SAMPLES and buffers are preserved.
 */
void fir_soft_reset(uintptr_t base);

/* Soft-reset the IP and verify its ID register. */
int fir_init(uintptr_t base);

/* Write and verify all 16 Q1.15 coefficients. */
int fir_set_coefs(uintptr_t base,
                  const int16_t coefs[FIR_NTAPS_]);

/* Configure block length and write input samples. */
int fir_load(uintptr_t base,
             const int16_t *samples,
             uint32_t n);

/* Start one FIR block. */
void fir_start(uintptr_t base);

/* Read the complete STATUS register. */
uint32_t fir_status(uintptr_t base);

/* Return nonzero if DONE is set. */
int fir_is_done(uintptr_t base);

/* Poll until completion, hardware error or timeout. */
int fir_wait(uintptr_t base);

/* Read n output samples. */
int fir_read(uintptr_t base,
             int16_t *out,
             uint32_t n);

/* Read the CYCLES register. */
uint32_t fir_get_cycles(uintptr_t base);

/* Load, start, wait for and read one FIR block. */
int fir_run(uintptr_t base,
            const int16_t *in,
            int16_t *out,
            uint32_t n);

#endif /* FIR_DRIVER_H */
