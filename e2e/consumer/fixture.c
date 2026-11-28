#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/utsname.h>

#if !defined(__APPLE__) || !defined(__aarch64__)
#error "Build this fixture for Darwin arm64"
#endif

static int copy_line(FILE *out, const char *path) {
    char line[128];
    FILE *input = fopen(path, "r");
    if (!input) {
        perror(path);
        return 0;
    }
    int copied = fgets(line, sizeof(line), input) && fputs(line, out) >= 0;
    fclose(input);
    return copied;
}

int main(int argc, char **argv) {
    if (argc == 2 && strcmp(argv[1], "--fail") == 0) {
        fputs("Darwin fixture failed as requested\n", stderr);
        return 37;
    }
    if (argc != 6 && argc != 7) {
        fprintf(stderr, "Expected input, output, three values [and wrapper input], got %d args\n", argc - 1);
        return 2;
    }
    struct utsname host;
    if (uname(&host) != 0) {
        perror("uname");
        return 3;
    }
    FILE *out = strcmp(argv[2], "-") == 0 ? stdout : fopen(argv[2], "w");
    if (!out) {
        perror(argv[2]);
        return 4;
    }
    fprintf(out, "%s %s\nvalues=<%s><%s><%s>\n", host.sysname, host.machine, argv[3], argv[4], argv[5]);
    const char *value = getenv("RULES_KIDO_FIXTURE_VALUE");
    if (value) {
        fprintf(out, "env=<%s>\n", value);
    }
    int copied = copy_line(out, argv[1]) && (argc != 7 || copy_line(out, argv[6]));
    return fclose(out) == 0 && copied ? 0 : 5;
}
