#include <string.h>
#include "fir_mock.h"
#include "fir_ref.h"
#include "fir_regs.h"

static struct {
    int16_t  coef[16], in[256], out[256];
    uint32_t n, cycles, id;
    int      busy, done, error, polls, latency;
} m;

void mock_reset_all(void) { memset(&m, 0, sizeof m); m.n = FIR_N_DEFAULT; m.id = FIR_ID_VALUE; m.latency = 4; }
void mock_set_latency(int status_polls) { m.latency = status_polls; }
void mock_set_id(uint32_t id) { m.id = id; }

static void complete(void)
{
    fir_ref_block(m.coef, m.in, m.out, m.n);
    m.busy = 0; m.done = 1;               /* same edge: BUSY clears, DONE sets, last CYCLES increment */
    m.cycles = m.n + 16u;                 /* placeholder, not a hardware measurement */
}

uint32_t mock_read(uint32_t off)
{
    if (off & 3u) return 0;
    if (off == FIR_REG_STATUS) {
        if (m.busy && --m.polls <= 0) complete();
        return (m.busy ? FIR_STATUS_BUSY : 0u) | (m.done ? FIR_STATUS_DONE : 0u) | (m.error ? FIR_STATUS_ERROR : 0u);
    }
    if (off == FIR_REG_N_SAMPLES) return m.n;
    if (off == FIR_REG_ID)        return m.id;
    if (off == FIR_REG_CYCLES)    return m.cycles;
    if (off >= FIR_REG_COEF(0) && off <= FIR_REG_COEF(15)) return (uint32_t)(int32_t)m.coef[(off - FIR_REG_COEF(0)) / 4];
    if (off >= FIR_REG_OUT(0) && off <= FIR_REG_OUT(255))
        return m.busy ? 0u : (uint32_t)(int32_t)m.out[(off - FIR_REG_OUT(0)) / 4];
    return 0;                             /* CTRL, IN_BUF, reserved: read 0 */
}

static uint32_t lane_data(uint32_t v, uint32_t strb)   /* unstrobed lanes count as 0 */
{
    uint32_t r = 0;
    for (int i = 0; i < 4; i++) if ((strb >> i) & 1u) r |= v & (0xFFu << (8 * i));
    return r;
}

void mock_write_strb(uint32_t off, uint32_t v, uint32_t strb)
{
    strb &= 0xFu;
    if ((off & 3u) || strb == 0) return;       /* WSTRB = 0 changes nothing */
    if (off == FIR_REG_CTRL) {
        if (!(strb & 1u)) return;              /* START / SOFT_RESET need WSTRB[0] */
        if (v & FIR_CTRL_SOFT_RESET) { m.busy = m.done = m.error = 0; m.cycles = 0; m.polls = 0; }
        else if (v & FIR_CTRL_START) {
            if (m.busy) m.error = 1;
            else { m.done = m.error = 0; m.cycles = 0; m.busy = 1; m.polls = m.latency; }
        }
        return;
    }
    if (m.busy) return;                        /* COEF, N_SAMPLES, IN_BUF writes ignored while BUSY */
    int both_low = (strb & 3u) == 3u;          /* 16-bit registers need WSTRB[1:0] = 2'b11 */
    if (off == FIR_REG_N_SAMPLES) {
        uint32_t val = lane_data(v, strb);     /* register_map.md 3.3: validate strobed lanes only */
        if (both_low && val >= 1u && val <= 256u) m.n = val;
        return;
    }
    if (!both_low) return;
    if (off >= FIR_REG_COEF(0) && off <= FIR_REG_COEF(15)) { m.coef[(off - FIR_REG_COEF(0)) / 4] = (int16_t)(uint16_t)v; return; }
    if (off >= FIR_REG_IN(0) && off <= FIR_REG_IN(255))    { m.in[(off - FIR_REG_IN(0)) / 4] = (int16_t)(uint16_t)v; return; }
    /* STATUS, ID, CYCLES, OUT_BUF, reserved: ignored */
}

void mock_write(uint32_t off, uint32_t v) { mock_write_strb(off, v, 0xFu); }
