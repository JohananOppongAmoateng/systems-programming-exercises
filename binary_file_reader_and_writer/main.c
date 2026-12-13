#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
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

int main(int argc, char *argv[]) {
    if (argc != 2) {
        fprintf(stderr, "Usage: %s <file>\n", argv[0]);
        return 1;
    }

    const char *filename = argv[1];
    int fd = open(filename, O_RDONLY | O_BINARY);
    if (fd == -1) {
        perror("open");
        return 1;
    }

    unsigned char buffer[4096];
    for (;;) {
        ssize_t bytes_read = read(fd, buffer, sizeof(buffer));
        if (bytes_read < 0) {
            if (errno == EINTR) {
                continue;
            }

            perror("read");
            (void)close(fd);
            return 1;
        }
        if (bytes_read == 0) {
            break;
        }

        if (write_all(STDOUT_FILENO, buffer, (size_t)bytes_read) == -1) {
            perror("write");
            (void)close(fd);
            return 1;
        }
    }

    if (close(fd) == -1) {
        perror("close");
        return 1;
    }
    return 0;
}