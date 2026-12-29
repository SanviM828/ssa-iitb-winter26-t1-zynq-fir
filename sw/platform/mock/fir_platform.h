/* SPDX-License-Identifier: Apache-2.0
 * PC accessors: route every register access to the register-level model in sw/fir_mock.c.
 * An AXI-VIP wrapper for xsim would be another fir_platform.h with the same two macros. */
#ifndef FIR_PLATFORM_H
#define FIR_PLATFORM_H
#include <stdint.h>
#include "fir_mock.h"
#define FIR_READ32(base, off)       ((void)(base), mock_read(off))
#define FIR_WRITE32(base, off, val) ((void)(base), mock_write((off), (uint32_t)(val)))
#endif
