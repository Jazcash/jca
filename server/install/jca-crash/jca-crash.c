// jca-crash.so: preloaded into wf_server (LD_PRELOAD, set in warfork.service) so a crash leaves evidence.
//
// The engine catches SIGSEGV/SIGBUS/SIGILL/SIGFPE/SIGABRT/SIGTRAP itself (source/unix/unix_sys.c InitSig):
// it prints "Received signal N", returns, faults again and _exit(1)s, so there's no core and no backtrace.
// This library installs its own handler for those signals and ignores the engine's attempts to replace it
// (sigaction/signal for those signals are intercepted; every other signal goes through untouched). On a
// crash the handler writes $JCA_CRASH_DIR/crash-<unix time>-<pid>.txt (signal, faulting address and
// instruction pointer, a backtrace, /proc/self/maps to turn addresses into file:line with addr2line), then
// chdirs to $JCA_CRASH_DIR and lets the signal kill the process with the default action, so the kernel
// writes a core there (core_pattern "core", LimitCORE=infinity in the unit).
//
// Cost while the server runs: nothing (no hooks on any hot path; sigaction is only called at startup).
// Build: scripts/build-crash-shim.sh (commit the .so with the source).
#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <execinfo.h>
#include <fcntl.h>
#include <signal.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ucontext.h>
#include <time.h>
#include <unistd.h>

static int is_fatal(int sig) {
    return sig == SIGSEGV || sig == SIGBUS || sig == SIGILL || sig == SIGFPE || sig == SIGABRT || sig == SIGTRAP;
}

static int (*real_sigaction)(int, const struct sigaction *, struct sigaction *);
static char crash_dir[512];
static int installed;

// --- async-signal-safe output helpers -------------------------------------------------------------
static void put(int fd, const char *s) {
    size_t n = strlen(s);
    while (n > 0) {
        ssize_t w = write(fd, s, n);
        if (w <= 0) { if (w < 0 && errno == EINTR) continue; return; }
        s += w; n -= (size_t)w;
    }
}
static void put_num(int fd, unsigned long v, int base) {
    char buf[32]; int i = sizeof buf - 1; buf[i] = 0;
    if (v == 0) buf[--i] = '0';
    while (v > 0 && i > 0) { buf[--i] = "0123456789abcdef"[v % base]; v /= base; }
    if (base == 16) { buf[--i] = 'x'; buf[--i] = '0'; }
    put(fd, buf + i);
}
static void copy_file(int out, const char *path) {
    char buf[4096]; ssize_t n;
    int in = open(path, O_RDONLY | O_CLOEXEC);
    if (in < 0) return;
    while ((n = read(in, buf, sizeof buf)) > 0) { ssize_t o = 0; while (o < n) { ssize_t w = write(out, buf + o, n - o); if (w <= 0) break; o += w; } }
    close(in);
}

static void crash_handler(int sig, siginfo_t *info, void *uctx) {
    int saved = errno;
    char path[600];
    unsigned long now = (unsigned long)time(NULL);
    // path = crash_dir/crash-<time>-<pid>.txt, built by hand (no snprintf in a signal handler)
    char num[32]; int i;
    strcpy(path, crash_dir); strcat(path, "/crash-");
    i = sizeof num - 1; num[i] = 0; { unsigned long v = now; do { num[--i] = '0' + v % 10; v /= 10; } while (v); }
    strcat(path, num + i); strcat(path, "-");
    i = sizeof num - 1; num[i] = 0; { unsigned long v = (unsigned long)getpid(); do { num[--i] = '0' + v % 10; v /= 10; } while (v); }
    strcat(path, num + i); strcat(path, ".txt");

    int fd = open(path, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0600);
    if (fd < 0) fd = 2;  // stderr (the journal) if the directory isn't writable
    put(fd, "jca-crash: signal "); put_num(fd, (unsigned long)sig, 10);
    put(fd, " ("); put(fd, sig == SIGSEGV ? "SIGSEGV" : sig == SIGBUS ? "SIGBUS" : sig == SIGILL ? "SIGILL" :
                        sig == SIGFPE ? "SIGFPE" : sig == SIGABRT ? "SIGABRT" : "SIGTRAP");
    put(fd, ") si_code ");
    if (info->si_code < 0) { put(fd, "-"); put_num(fd, (unsigned long)(-(long)info->si_code), 10); }
    else put_num(fd, (unsigned long)info->si_code, 10);
    put(fd, info->si_code > 0 ? " (fault)" : " (sent by kill/raise)");
    put(fd, " addr "); put_num(fd, (unsigned long)info->si_addr, 16);
#if defined(__x86_64__)
    if (uctx) { put(fd, " rip "); put_num(fd, (unsigned long)((ucontext_t *)uctx)->uc_mcontext.gregs[REG_RIP], 16); }
#endif
    put(fd, "\ntime "); put_num(fd, now, 10);
    put(fd, " pid "); put_num(fd, (unsigned long)getpid(), 10);
    put(fd, " tid "); put_num(fd, (unsigned long)gettid(), 10);
    put(fd, "\n\nbacktrace (innermost first; the frame after the signal trampoline is where it crashed):\n");
    void *frames[128];
    int n = backtrace(frames, 128);
    backtrace_symbols_fd(frames, n, fd);
    put(fd, "\n/proc/self/maps:\n");
    copy_file(fd, "/proc/self/maps");
    if (fd != 2) { put(2, "jca-crash: wrote "); put(2, path); put(2, "\n"); close(fd); }
    else put(2, "jca-crash: couldn't write to the crash directory\n");

    // default action from here: the kernel writes a core into crash_dir (core_pattern is "core", relative)
    if (chdir(crash_dir) != 0) { /* core goes to the old cwd instead */ }
    struct sigaction dfl; memset(&dfl, 0, sizeof dfl); dfl.sa_handler = SIG_DFL; sigemptyset(&dfl.sa_mask);
    real_sigaction(sig, &dfl, NULL);
    errno = saved;
    // A fault from an instruction (si_code > 0) happens again on return and now kills the process. A signal
    // sent by kill/raise/abort (si_code <= 0) doesn't, so send it again.
    if (info->si_code <= 0) raise(sig);
}

__attribute__((constructor)) static void jca_crash_init(void) {
    real_sigaction = (int (*)(int, const struct sigaction *, struct sigaction *))dlsym(RTLD_NEXT, "sigaction");
    if (!real_sigaction) return;
    const char *d = getenv("JCA_CRASH_DIR");
    if (!d || !*d || strlen(d) >= sizeof crash_dir) return;  // not configured: do nothing at all
    strcpy(crash_dir, d);

    // backtrace() loads libgcc_s on first use, which isn't safe inside a signal handler: do it now
    void *warm[2]; backtrace(warm, 2);

    // an alternate stack, so a stack overflow can still be reported
    static char altstack[64 * 1024];
    stack_t ss; ss.ss_sp = altstack; ss.ss_size = sizeof altstack; ss.ss_flags = 0;
    sigaltstack(&ss, NULL);

    struct sigaction sa; memset(&sa, 0, sizeof sa);
    sa.sa_sigaction = crash_handler; sa.sa_flags = SA_SIGINFO | SA_ONSTACK; sigemptyset(&sa.sa_mask);
    int sigs[] = { SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGABRT, SIGTRAP };
    for (unsigned k = 0; k < sizeof sigs / sizeof sigs[0]; k++) real_sigaction(sigs[k], &sa, NULL);
    installed = 1;
}

// The engine's InitSig: keep our handler for the fatal signals, pass everything else through.
int sigaction(int sig, const struct sigaction *act, struct sigaction *old) {
    if (!real_sigaction) real_sigaction = (int (*)(int, const struct sigaction *, struct sigaction *))dlsym(RTLD_NEXT, "sigaction");
    if (installed && act && is_fatal(sig)) return real_sigaction(sig, NULL, old);
    return real_sigaction(sig, act, old);
}

sighandler_t signal(int sig, sighandler_t handler) {
    struct sigaction sa, old; memset(&sa, 0, sizeof sa);
    sa.sa_handler = handler; sa.sa_flags = SA_RESTART; sigemptyset(&sa.sa_mask);
    if (sigaction(sig, &sa, &old) != 0) return SIG_ERR;
    return old.sa_handler;
}
