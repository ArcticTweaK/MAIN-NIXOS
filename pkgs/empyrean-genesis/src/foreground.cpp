// Gives the terminal back to the group of processes this one belongs to.
//
// Python's debugger hands the terminal to the program it runs and leaves it there when
// that ends. After that nothing can read a key, and the Run tab would close at once.
#include <csignal>
#include <unistd.h>

int main()
{
    std::signal(SIGTTOU, SIG_IGN); // asking from the background is the whole point
    return tcsetpgrp(STDIN_FILENO, getpgrp()) == 0 ? 0 : 1;
}
