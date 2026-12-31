
#include <stdint.h>
#include "xil_printf.h"
#include "xparameters.h"
#include "xiltimer.h"

#include "../fir_driver.h"
#include "../fir_ref.h"

#define TIMER_COUNTS_PER_SECOND \
    (XPAR_CPU_CORE_CLOCK_FREQ_HZ / 2U)

#define FIR_BASE_ADDR ((uintptr_t)XPAR_FIR_ACCELERATOR_TOP_0_BASEADDR)
#define BENCH_RUNS    100U
#define TEST_LENGTH   FIR_NMAX

static uint32_t software_ticks[BENCH_RUNS];
static uint32_t hardware_ticks[BENCH_RUNS];
static uint32_t hardware_cycles[BENCH_RUNS];

/* Calculate integer square root using Newton iteration. */
static uint64_t integer_sqrt(uint64_t value)
{
    if (value < 2U) {
        return value;
    }

    uint64_t x = value;
    uint64_t y = (x + 1U) / 2U;

    while (y < x) {
        x = y;
        y = (x + value / x) / 2U;
    }

    return x;
}

/* Print mean and population standard deviation in timer ticks. */
static void print_stats(const char *name, const uint32_t *values)
{
    uint64_t sum = 0U;

    for (uint32_t i = 0U; i < BENCH_RUNS; i++) {
        sum += values[i];
    }

    uint64_t mean = sum / BENCH_RUNS;
    uint64_t squared_deviation_sum = 0U;

    for (uint32_t i = 0U; i < BENCH_RUNS; i++) {
        int64_t difference = (int64_t)values[i] - (int64_t)mean;
        squared_deviation_sum +=
            (uint64_t)(difference * difference);
    }

    uint64_t variance = squared_deviation_sum / BENCH_RUNS;
    uint64_t stddev = integer_sqrt(variance);

    uint64_t mean_us =
        (mean * 1000000ULL) / (uint64_t)TIMER_COUNTS_PER_SECOND;
    uint64_t stddev_us =
        (stddev * 1000000ULL) / (uint64_t)TIMER_COUNTS_PER_SECOND;

    xil_printf("%s\r\n", name);
    xil_printf("  Mean ticks : %lu\r\n", (unsigned long)mean);
    xil_printf("  Stddev ticks: %lu\r\n", (unsigned long)stddev);
    xil_printf("  Mean us    : %lu\r\n", (unsigned long)mean_us);
    xil_printf("  Stddev us  : %lu\r\n", (unsigned long)stddev_us);
}


static void print_cycle_stats(const uint32_t *values)
{
    uint64_t sum = 0U;

    for (uint32_t i = 0U; i < BENCH_RUNS; i++) {
        sum += values[i];
    }

    uint64_t mean = sum / BENCH_RUNS;
    uint64_t squared_deviation_sum = 0U;

    for (uint32_t i = 0U; i < BENCH_RUNS; i++) {
        int64_t difference = (int64_t)values[i] - (int64_t)mean;
        squared_deviation_sum +=
            (uint64_t)(difference * difference);
    }

    uint64_t variance = squared_deviation_sum / BENCH_RUNS;
    uint64_t stddev = integer_sqrt(variance);

    xil_printf("  Mean cycles  : %lu\r\n", (unsigned long)mean);
    xil_printf("  Stddev cycles: %lu\r\n", (unsigned long)stddev);
}


int main(void)
{
    static int16_t coefficients[FIR_NTAPS];
    static int16_t input[FIR_NMAX];
    static int16_t reference_output[FIR_NMAX];
    static int16_t hardware_output[FIR_NMAX];

    fir_rng_t rng;
    XTime start_time;
    XTime end_time;

    xil_printf("\r\n====================================\r\n");
    xil_printf("T-1 FIR Accelerator: Benchmark\r\n");
    xil_printf("====================================\r\n");

    xil_printf("Timer frequency: %lu Hz\r\n",
               (unsigned long)TIMER_COUNTS_PER_SECOND);

    /* Initialize hardware and verify the accelerator ID. */
    int rc = fir_init(FIR_BASE_ADDR);

    if (rc != FIR_OK) {
        xil_printf("FAIL: FIR initialization, error %d\r\n", rc);
        return 1;
    }

    xil_printf("PASS: FIR initialization\r\n");

    /* Generate one reproducible test vector. */
    fir_rng_seed(&rng, 0x12345678U);
    fir_ref_random_block(&rng, 0U, coefficients, input);

    /* Use the same block length for all 100 repetitions. */
    const uint32_t n = TEST_LENGTH;

    /* Calculate expected output once. */
    fir_ref_block(coefficients, input, reference_output, n);

    /* Program coefficients once, outside the timed hardware runs. */
    rc = fir_set_coefs(FIR_BASE_ADDR, coefficients);

    if (rc != FIR_OK) {
        xil_printf("FAIL: Coefficient programming, error %d\r\n", rc);
        return 1;
    }

    xil_printf("Test samples: %lu\r\n", (unsigned long)n);
    xil_printf("Benchmark repetitions: %u\r\n", BENCH_RUNS);

    /* Measure software reference execution. */
    xil_printf("\r\nMeasuring software reference...\r\n");

    for (uint32_t run = 0U; run < BENCH_RUNS; run++) {
        XTime_GetTime(&start_time);

        fir_ref_block(coefficients, input, reference_output, n);

        XTime_GetTime(&end_time);

        software_ticks[run] = (uint32_t)(end_time - start_time);
    }

    /* Measure hardware end-to-end execution. */
    xil_printf("Measuring hardware accelerator...\r\n");

    for (uint32_t run = 0U; run < BENCH_RUNS; run++) {
        XTime_GetTime(&start_time);

        rc = fir_run(FIR_BASE_ADDR, input, hardware_output, n);

        XTime_GetTime(&end_time);

        if (rc != FIR_OK) {
            xil_printf("FAIL: Hardware run %lu, error %d\r\n",
                       (unsigned long)run, rc);
            return 1;
        }

        hardware_ticks[run] = (uint32_t)(end_time - start_time);
        hardware_cycles[run] = fir_get_cycles(FIR_BASE_ADDR);

        /* Check every output sample. */
        for (uint32_t i = 0U; i < n; i++) {
            if (hardware_output[i] != reference_output[i]) {
                xil_printf("FAIL: Run %lu, sample %lu\r\n",
                           (unsigned long)run,
                           (unsigned long)i);
                xil_printf("Hardware: %d, Reference: %d\r\n",
                           (int)hardware_output[i],
                           (int)reference_output[i]);
                return 1;
            }
        }
    }

    xil_printf("\r\nPASS: All 100 hardware runs matched reference.\r\n");

    /* Print individual measurements as CSV for later analysis. */
    xil_printf("\r\nRun,SoftwareTicks,HardwareTicks,HardwareCycles\r\n");

    for (uint32_t i = 0U; i < BENCH_RUNS; i++) {
        xil_printf("%lu,%lu,%lu,%lu\r\n",
                   (unsigned long)(i + 1U),
                   (unsigned long)software_ticks[i],
                   (unsigned long)hardware_ticks[i],
                   (unsigned long)hardware_cycles[i]);
    }

    xil_printf("\r\n========== SUMMARY ==========\r\n");

    print_stats("Software reference:", software_ticks);
    print_stats("Hardware end-to-end:", hardware_ticks);

    xil_printf("Hardware accelerator cycles:\r\n");
    print_cycle_stats(hardware_cycles);

    xil_printf("\r\nPASS: Benchmark completed.\r\n");

    return 0;
}
