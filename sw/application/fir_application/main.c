
#include <stdint.h>
#include "xil_printf.h"

#include "../fir_driver.h"
#include "../fir_ref.h"
#include "xparameters.h"

#define FIR_BASE_ADDR ((uintptr_t)XPAR_FIR_ACCELERATOR_TOP_0_BASEADDR)
#define TEST_BLOCKS   1000U
#define TEST_SEED     0x5EED1000U   /* same seed as the golden tests */
#define GOLDEN_FNV    0x72CCE4AEU   /* checksum of the 1000 golden blocks */

int main(void)
{
    static int16_t coefficients[FIR_NTAPS];
    static int16_t input[FIR_NMAX];
    static int16_t hardware_output[FIR_NMAX];
    static int16_t reference_output[FIR_NMAX];

    fir_rng_t rng;
    uint32_t checksum = FIR_FNV_INIT;
    uint32_t total_samples = 0U;

    xil_printf("\r\n========================================\r\n");
    xil_printf("T-1 FIR Accelerator: Hardware Test\r\n");
    xil_printf("========================================\r\n");

    /* Initialize the accelerator and verify its ID. */
    int rc = fir_init(FIR_BASE_ADDR);

    if (rc != FIR_OK) {
        xil_printf("FAIL: FIR initialization, error %d\r\n", rc);
        return 1;
    }

    xil_printf("PASS: FIR initialization and IP ID check\r\n");

    /* Fixed seed makes this test reproducible. */
    fir_rng_seed(&rng, TEST_SEED);

    for (uint32_t block = 0U; block < TEST_BLOCKS; block++) {

        /* Generate deterministic coefficients and input samples. */
        fir_ref_random_block(&rng, block, coefficients, input);

        /* Full-length block, as in the golden tests. */
        const uint32_t n = FIR_NMAX;

        /* Calculate the expected output in software. */
        fir_ref_block(coefficients, input, reference_output, n);

        /* Configure coefficients in hardware. */
        rc = fir_set_coefs(FIR_BASE_ADDR, coefficients);

        if (rc != FIR_OK) {
            xil_printf("FAIL: Coefficient write at block %lu, error %d\r\n",
                       (unsigned long)block, rc);
            return 1;
        }

        /* Execute one hardware block. */
        rc = fir_run(FIR_BASE_ADDR, input, hardware_output, n);

        if (rc != FIR_OK) {
            xil_printf("FAIL: Hardware execution at block %lu, error %d\r\n",
                       (unsigned long)block, rc);
            return 1;
        }

        /* Compare every output sample. */
        for (uint32_t i = 0U; i < n; i++) {
            if (hardware_output[i] != reference_output[i]) {
                xil_printf("FAIL: Block %lu, sample %lu\r\n",
                           (unsigned long)block,
                           (unsigned long)i);
                xil_printf("Hardware: %d, Reference: %d\r\n",
                           (int)hardware_output[i],
                           (int)reference_output[i]);
                return 1;
            }
        }

        /* Extend the checksum over this block's outputs. */
        checksum = fir_ref_fnv1a(checksum, hardware_output, n);
        total_samples += n;

        if (((block + 1U) % 100U) == 0U) {
            xil_printf("PROGRESS: %lu/%u blocks, %lu samples\r\n",
                       (unsigned long)(block + 1U),
                       TEST_BLOCKS,
                       (unsigned long)total_samples);
        }
    }

    xil_printf("----------------------------------------\r\n");
    xil_printf("Blocks completed : %u\r\n", TEST_BLOCKS);
    xil_printf("Samples checked  : %lu\r\n",
               (unsigned long)total_samples);
    xil_printf("Mismatches       : 0\r\n");
    xil_printf("FNV-1a checksum  : 0x%08lx\r\n",
               (unsigned long)checksum);
    xil_printf("Last block cycles: %lu\r\n",
               (unsigned long)fir_get_cycles(FIR_BASE_ADDR));
    xil_printf("----------------------------------------\r\n");
    if (checksum != GOLDEN_FNV) {
        xil_printf("FAIL: checksum differs from golden value 0x%08lx\r\n",
                   (unsigned long)GOLDEN_FNV);
        return 1;
    }

    xil_printf("PASS: All hardware outputs match reference.\r\n");


    return 0;
}
