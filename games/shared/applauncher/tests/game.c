#include <stdlib.h>
#include <unistd.h>

int main(int argc, char **argv)
{
    if (argc != 2 || getenv("APPLAUNCHER_PLAY")) return 2;
    char *end;
    unsigned seconds = (unsigned)strtoul(argv[1], &end, 10);
    if (*end) return 1;
    sleep(seconds);
    return 0;
}
