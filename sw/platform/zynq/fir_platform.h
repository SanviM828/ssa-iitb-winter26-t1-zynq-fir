/* SPDX-License-Identifier: Apache-2.0
 * Board accessors for the Vitis bare-metal application: plain volatile 32-bit accesses. */
#ifndef FIR_PLATFORM_H
#define FIR_PLATFORM_H
#include <stdint.h>
#define FIR_WRITE32(base, off, val) \
    (*(volatile uint32_t *)((uintptr_t)(base) + (uintptr_t)(off)) = (uint32_t)(val))
#define FIR_READ32(base, off) \
    (*(volatile uint32_t *)((uintptr_t)(base) + (uintptr_t)(off)))
#endif
