// Run the actual helper entry point with the two OS boundaries replaced.
// This file never calls sudo, execve or pmset.
#include <assert.h>
#include <errno.h>
#include <stdio.h>
#include <string.h>
#include <sysexits.h>
#include <unistd.h>

static uid_t effective = 501;
static uid_t test_uid(void) { return effective; }
static const char *expected = NULL;
static int calls = 0;

static int test_exec(const char *path, char *const *args, char *const *env) {
    ++calls;
    assert(expected != NULL);
    assert(!strcmp(path, "/usr/bin/pmset"));
    assert(!strcmp(args[0], path));
    assert(!strcmp(args[1], "-a"));
    assert(!strcmp(args[2], "disablesleep"));
    assert(!strcmp(args[3], expected));
    assert(!args[4]);
    assert(!strcmp(env[0], "PATH=/usr/bin:/bin:/usr/sbin:/sbin"));
    assert(!strcmp(env[1], "LC_ALL=C"));
    assert(!env[2]);
    errno = ENOENT;
    return -1;
}

#define geteuid test_uid
#define execve test_exec
#define main helper_main
#include "../Sources/BenihimeHelper/main.c"
#undef main
#undef execve
#undef geteuid

int main(void) {
    char *args[] = {"arbitrary name", "on", "extra", NULL};
    assert(helper_main(2, args) == EX_NOPERM);
    effective = 0;
    assert(helper_main(1, args) == EX_USAGE);
    assert(helper_main(3, args) == EX_USAGE);
    const char *invalid[] = {"", "0", "1", "ON", "off ", "on off", "display-sleep",
                             "indicator-hide", "indicator-show", "indicator-restore", "--help"};
    for (size_t i = 0; i < sizeof invalid / sizeof *invalid; i++) {
        args[1] = (char *)invalid[i];
        assert(helper_main(2, args) == EX_USAGE);
    }
    assert(calls == 0);
    args[1] = "on";
    expected = "1";
    assert(helper_main(2, args) == EX_OSERR && calls == 1);
    args[1] = "off";
    expected = "0";
    assert(helper_main(2, args) == EX_OSERR && calls == 2);
    return 0;
}
