// Owned stand-in for a stuck helper: spins one core, or idles when the flag file passed as argv[1] exists.
#include <unistd.h>
int main(int argc, char **argv) {
    if (argc > 1 && access(argv[1], F_OK) == 0) { sleep(120); return 0; }
    volatile unsigned long n = 0;
    for (;;) { n++; }
}
