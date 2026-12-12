#ifndef VEC_IO_H
#define VEC_IO_H
#include <stdio.h>
#include <stdint.h>

static inline int read_hex16(const char *path, int16_t *dst, size_t count)
{
    FILE *f = fopen(path, "r");
    if (!f) { perror(path); return -1; }
    for (size_t i = 0; i < count; i++) {
        unsigned v;
        if (fscanf(f, "%x", &v) != 1) { fprintf(stderr, "%s: short file at line %zu\n", path, i + 1); fclose(f); return -1; }
        dst[i] = (int16_t)(uint16_t)v;
    }
    fclose(f);
    return 0;
}
#endif
