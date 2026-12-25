// This is the entire privileged runtime. No shell, paths, flags or environment
// supplied by the caller are passed on to pmset.
#include <stdio.h>
#include <string.h>
#include <sysexits.h>
#include <unistd.h>

int main(int argc, char *argv[]) {
    if (argc != 2 || (strcmp(argv[1], "on") && strcmp(argv[1], "off"))) {
        fputs("usage: benihime-pmset on|off\n", stderr);
        return EX_USAGE;
    }
    if (geteuid() != 0) {
        fputs("benihime-pmset: root is required\n", stderr);
        return EX_NOPERM;
    }

    char *const args[] = {
        "/usr/bin/pmset", "-a", "disablesleep", strcmp(argv[1], "on") == 0 ? "1" : "0", NULL
    };
    char *const env[] = {"PATH=/usr/bin:/bin:/usr/sbin:/sbin", "LC_ALL=C", NULL};
    execve(args[0], args, env);
    perror("benihime-pmset: execve");
    return EX_OSERR;
}
