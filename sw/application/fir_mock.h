#ifndef FIR_MOCK_H
#define FIR_MOCK_H
#include <stdint.h>
void     mock_reset_all(void);          /* power-on state */
void     mock_set_id(uint32_t id);      /* to test the ID check */
uint32_t mock_read(uint32_t off);
void     mock_set_latency(int status_polls);   /* STATUS reads before a block completes */
void     mock_write(uint32_t off, uint32_t val);                 /* WSTRB = 4'b1111 */
void     mock_write_strb(uint32_t off, uint32_t val, uint32_t wstrb);
#endif
