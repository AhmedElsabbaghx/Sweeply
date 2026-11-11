#include <signal.h>
#include <unistd.h>
static volatile sig_atomic_t done = 0;
static void stop(int value) { (void)value; done = 1; }
int main(void) {
    signal(SIGTERM, stop);
    while (!done) pause();
    return 0;
}
