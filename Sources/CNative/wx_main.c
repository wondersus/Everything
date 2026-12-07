#include "include/everything_mac_native.h"
#include <signal.h>

int main(void) {
    signal(SIGPIPE, SIG_IGN);
    return cn_cli_main();
}
