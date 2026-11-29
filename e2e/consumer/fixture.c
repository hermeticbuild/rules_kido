#include <errno.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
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

static int check_wrapper_runfiles(FILE *out) {
    const char *runfiles = getenv("RUNFILES_DIR");
    if (!runfiles) {
        fputs("Expected RUNFILES_DIR\n", stderr);
        return 0;
    }
    char path[PATH_MAX];
    int length = snprintf(path, sizeof(path), "%s/root aliases/tree/wrapper_input.txt", runfiles);
    return length >= 0 && (size_t)length < sizeof(path) && copy_line(out, path);
}

static int write_tree(const char *directory, const char *input) {
    char path[PATH_MAX];
    int length = snprintf(path, sizeof(path), "%s/nested/result.txt", directory);
    if (length < 0 || (size_t)length >= sizeof(path)) {
        fputs("Output tree path is too long\n", stderr);
        return 0;
    }
    if (mkdir(directory, 0777) != 0 && errno != EEXIST) {
        perror(directory);
        return 0;
    }
    char *separator = strrchr(path, '/');
    *separator = '\0';
    if (mkdir(path, 0777) != 0 && errno != EEXIST) {
        perror(path);
        return 0;
    }
    *separator = '/';
    FILE *out = fopen(path, "w");
    if (!out) {
        perror(path);
        return 0;
    }
    int copied = copy_line(out, input);
    return fclose(out) == 0 && copied;
}

int main(int argc, char **argv) {
    if (argc == 2 && strcmp(argv[1], "--fail") == 0) {
        fputs("Darwin fixture failed as requested\n", stderr);
        return 37;
    }
    int has_tree = argc == 8 && strcmp(argv[6], "--tree") == 0;
    if (argc != 6 && argc != 7 && !has_tree) {
        fprintf(stderr, "Expected input, output, three values and optional inputs or tree, got %d args\n", argc - 1);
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
    int copied = copy_line(out, argv[1]) &&
                 (argc != 7 || (copy_line(out, argv[6]) && check_wrapper_runfiles(out)));
    if (fclose(out) != 0 || !copied) {
        return 5;
    }
    return has_tree && !write_tree(argv[7], argv[1]) ? 6 : 0;
}
