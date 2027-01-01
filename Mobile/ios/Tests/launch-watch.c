// macOS host only. Read the simulator process's own peak even if memory pressure
// delays the host's next poll. Sampling only after a timeout can miss all the work.
#include <errno.h>
#include <libproc.h>
#include <limits.h>
#include <signal.h>
#include <spawn.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/resource.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

extern char **environ;

static double now(void) {
    return (double)clock_gettime_nsec_np(CLOCK_MONOTONIC) / 1e9;
}

static bool ready(const char *file, pid_t pid) {
    FILE *stream = fopen(file, "r");
    if (!stream) return false;
    int owner = 0;
    int fields = fscanf(stream, "%d", &owner);
    fclose(stream);
    return fields == 1 && owner == pid;
}

int main(int argc, char **argv) {
    if (argc != 5) return 2;
    char *end;
    long number = strtol(argv[1], &end, 10);
    if (*end || number < 2 || number > INT_MAX) return 2;
    pid_t pid = (pid_t)number;
    const double start = now();
    const uint64_t mib = 1024 * 1024;
    uint64_t peak = 0, rss = 0, launched = 0;
    bool opened = false;
    pid_t sampler = -1;
    while (now() - start < 90 && kill(pid, 0) == 0) {
        struct rusage_info_v4 usage = {0};
        if (proc_pid_rusage(pid, RUSAGE_INFO_V4, (rusage_info_t *)&usage) == 0) {
            if (launched && launched != usage.ri_proc_start_abstime) break;
            launched = usage.ri_proc_start_abstime;
            if (usage.ri_resident_size > rss) rss = usage.ri_resident_size;
            if (usage.ri_lifetime_max_phys_footprint > peak) peak = usage.ri_lifetime_max_phys_footprint;
        }
        if (ready(argv[3], pid)) {
            opened = true;
            break;
        }
        if (sampler == -1 && launched && (peak >= 512 * mib || now() - start >= 25)) {
            char *args[] = {"sample", argv[1], "1", "5", "-file", argv[4], NULL};
            if (posix_spawn(&sampler, "/usr/bin/sample", NULL, NULL, args, environ)) sampler = 0;
        }
        usleep(100000);
    }
    printf("%s %s in %.2fs, peak footprint %llu MiB, observed RSS %llu MiB\n", argv[2],
           opened ? "ready" : "failed to open", now() - start, peak / mib, rss / mib);
    if (sampler > 0) {
        while (waitpid(sampler, NULL, 0) < 0 && errno == EINTR) {}
    }
    return opened ? 0 : 1;
}
