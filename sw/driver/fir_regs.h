#ifndef FIR_REGS_H
#define FIR_REGS_H

#define FIR_REG_CTRL        0x000u
#define FIR_REG_STATUS      0x004u
#define FIR_REG_N_SAMPLES   0x008u
#define FIR_REG_ID          0x00Cu
#define FIR_REG_COEF(k)     (0x010u + 4u * (unsigned)(k))   /* k = 0..15   */
#define FIR_REG_CYCLES      0x050u
#define FIR_REG_IN(n)       (0x400u + 4u * (unsigned)(n))   /* n = 0..255  */
#define FIR_REG_OUT(n)      (0x800u + 4u * (unsigned)(n))   /* n = 0..255  */

#define FIR_CTRL_START      (1u << 0)
#define FIR_CTRL_SOFT_RESET (1u << 1)
#define FIR_STATUS_BUSY     (1u << 0)
#define FIR_STATUS_DONE     (1u << 1)
#define FIR_STATUS_ERROR    (1u << 2)

#define FIR_ID_VALUE        0xF1A00100u
#define FIR_N_DEFAULT       256u

#endif
