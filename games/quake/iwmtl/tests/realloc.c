#include "zone.c"

void Q_memset(void *dst, int value, size_t size) { memset(dst, value, size); }
qboolean Sys_IsDebuggerPresent(void) { return false; }
void Sys_ReportError(const char *error, ...) { abort(); }

int main(void)
{
    for (int size = 240; size <= 304; size += 8) {
        mainzone = malloc(4096);
        Memory_InitZone(mainzone, 4096);
        byte *before = Z_Malloc(96);
        byte *data = Z_Malloc(256);
        Z_Malloc(64);
        for (int i = 0; i < 256; ++i)
            data[i] = i;
        Z_Free(before);
        mainzone->rover = (memblock_t *)before - 1;
        byte *moved = Z_Realloc(data, size);
        if (moved != before)
            return 1;
        for (int i = 0; i < q_min(256, size); ++i)
            if (moved[i] != i) {
                fprintf(stderr, "adjacent realloc to %d corrupted byte %d\n", size, i);
                return 1;
            }
        Z_CheckHeap();
        free(mainzone);
    }
    puts("adjacent realloc passed");
}
