/* SPDX-License-Identifier: Apache-2.0 - XSim platform: register access via DPI-C */
#ifndef FIR_PLATFORM_H
#define FIR_PLATFORM_H
#include <stdint.h>

extern int sv_write32(int addr, int data);    /* exported by tb_driver_dpi.sv */
extern int sv_read32(int addr, int *data);

static inline uint32_t xsim_read32(uintptr_t addr)
{
    int d = 0;
    sv_read32((int)addr, &d);
    return (uint32_t)d;
}

#define FIR_READ32(base, off)       xsim_read32((base) + (off))
#define FIR_WRITE32(base, off, val) ((void)sv_write32((int)((base) + (off)), (int)(val)))
#endif
