#define _POSIX_C_SOURCE 200809L

#include <errno.h>
#include <fcntl.h>
#include <inttypes.h>
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>
#include <unistd.h>

// Define O_BINARY as 0 on POSIX systems (Linux/macOS) where it doesn't exist
#ifndef O_BINARY
#define O_BINARY 0
#endif

static int write_all(int fd, const unsigned char *buffer, size_t length) {
    size_t offset = 0;

    while (offset < length) {
        ssize_t bytes_written = write(fd, buffer + offset, length - offset);
        if (bytes_written < 0) {
            if (errno == EINTR) {
                continue;
            }
            return -1;
        }
        if (bytes_written == 0) {
            errno = EIO;
            return -1;
        }

        offset += (size_t)bytes_written;
    }

    return 0;
}

static int parse_uintmax(const char *text, uintmax_t *value) {
    if (text == NULL || text[0] == '\0') {
        return -1;
    }

    for (const unsigned char *character = (const unsigned char *)text;
         *character != '\0'; character++) {
        if (*character < '0' || *character > '9') {
            return -1;
        }
    }

    errno = 0;
    char *end = NULL;
    uintmax_t parsed = strtoumax(text, &end, 10);
    if (errno == ERANGE || end == text || *end != '\0') {
        return -1;
    }

    *value = parsed;
    return 0;
}

static uintmax_t max_offset_value(void) {
    size_t off_t_bits = sizeof(off_t) * CHAR_BIT;
    size_t uintmax_bits = sizeof(uintmax_t) * CHAR_BIT;

    if (off_t_bits >= uintmax_bits) {
        return (uintmax_t)INTMAX_MAX;
    }
    return (UINTMAX_C(1) << (off_t_bits - 1)) - 1;
}

static void print_usage(const char *program) {
    fprintf(stderr,
            "Usage: %s <file> [--buffer-size N] [--offset N] [--length N]\n",
            program);
}

int main(int argc, char *argv[]) {
    const char *filename;
    size_t buffer_size = 4096;
    uintmax_t length = 0;
    off_t offset = 0;
    int buffer_size_seen = 0;
    int offset_seen = 0;
    int length_seen = 0;

    if (argc < 2) {
        print_usage(argv[0]);
        return EXIT_FAILURE;
    }
    filename = argv[1];

    for (int i = 2; i < argc; i++) {
        uintmax_t value;

        if (i + 1 >= argc || parse_uintmax(argv[i + 1], &value) == -1) {
            print_usage(argv[0]);
            return EXIT_FAILURE;
        }

        if (strcmp(argv[i], "--buffer-size") == 0) {
            if (buffer_size_seen || value == 0 || value > SIZE_MAX) {
                print_usage(argv[0]);
                return EXIT_FAILURE;
            }
            buffer_size = (size_t)value;
            buffer_size_seen = 1;
        } else if (strcmp(argv[i], "--offset") == 0) {
            if (offset_seen || value > max_offset_value()) {
                print_usage(argv[0]);
                return EXIT_FAILURE;
            }
            offset = (off_t)value;
            if (offset < 0 || (uintmax_t)offset != value) {
                print_usage(argv[0]);
                return EXIT_FAILURE;
            }
            offset_seen = 1;
        } else if (strcmp(argv[i], "--length") == 0) {
            if (length_seen) {
                print_usage(argv[0]);
                return EXIT_FAILURE;
            }
            length = value;
            length_seen = 1;
        } else {
            print_usage(argv[0]);
            return EXIT_FAILURE;
        }

        i++;
    }

    unsigned char *buffer = malloc(buffer_size);
    if (buffer == NULL) {
        perror("malloc");
        return EXIT_FAILURE;
    }

    int fd = open(filename, O_RDONLY | O_BINARY);
    if (fd == -1) {
        perror("open");
        free(buffer);
        return EXIT_FAILURE;
    }

    int result = EXIT_FAILURE;
    if (lseek(fd, offset, SEEK_SET) == (off_t)-1) {
        perror("lseek");
        goto cleanup;
    }

    uintmax_t remaining = length;
    for (;;) {
        if (length_seen && remaining == 0) {
            break;
        }

        size_t read_size = buffer_size;
        if (length_seen && remaining < (uintmax_t)read_size) {
            read_size = (size_t)remaining;
        }
        if (read_size > (size_t)SSIZE_MAX) {
            read_size = (size_t)SSIZE_MAX;
        }

        ssize_t bytes_read = read(fd, buffer, read_size);

        if (bytes_read < 0) {
            if (errno == EINTR) {
                continue;
            }

            perror("read");
            goto cleanup;
        }
        if (bytes_read == 0) {
            break;
        }

        if (length_seen) {
            remaining -= (uintmax_t)bytes_read;
        }

        if (write_all(STDOUT_FILENO, buffer, (size_t)bytes_read) == -1) {
            perror("write");
            goto cleanup;
        }
    }

    if (close(fd) == -1) {
        fd = -1;
        perror("close");
        goto cleanup;
    }
    fd = -1;
    result = EXIT_SUCCESS;

cleanup:
    if (fd != -1) {
        (void)close(fd);
    }
    free(buffer);
    return result;
}