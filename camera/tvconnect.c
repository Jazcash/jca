/*
 * LD_PRELOAD shim for the livestream camera client (scripts/camera.sh builds and loads it).
 *
 * The live server build (82128e31) drops every client that hasn't passed Steam auth, except
 * WarforkTV relays, which say so with bit 1 of the last field of their connect packet:
 *   \xff\xff\xff\xff connect <protocol> <port> <challenge> "<userinfo>" <tvflag>[ <ticket>]\n
 * (sv_oob.c SVC_DirectConnect, sv_client.c SV_Begin_f). The camera has no Steam, so this rewrites
 * the flag from 0 to 1 in the one connect packet the client sends. The server then treats it as a
 * TV spectator: no Steam auth, left out of the browser's player count, ignored by callvotes, no
 * movement; chasecam still works, which is all the camera needs. Newer engine source skips Steam
 * auth for loopback clients anyway; once the server runs such a build this shim isn't needed.
 */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/types.h>

typedef ssize_t (*sendto_fn)(int, const void *, size_t, int, const struct sockaddr *, socklen_t);

static const char PREFIX[] = "\xff\xff\xff\xff" "connect ";

ssize_t sendto(int fd, const void *buf, size_t len, int flags, const struct sockaddr *to, socklen_t tolen)
{
    static sendto_fn real;
    if (!real) {
        real = (sendto_fn)dlsym(RTLD_NEXT, "sendto");
    }
    size_t plen = sizeof(PREFIX) - 1;
    if (len > plen + 2 && len < 4096 && memcmp(buf, PREFIX, plen) == 0) {
        char copy[4096];
        memcpy(copy, buf, len);
        /* the tv flag is the first field after the quoted userinfo's closing quote */
        char *q = memrchr(copy, '"', len);
        if (q && q + 2 < copy + len && q[1] == ' ' && q[2] == '0') {
            q[2] = '1';
            return real(fd, copy, len, flags, to, tolen);
        }
    }
    return real(fd, buf, len, flags, to, tolen);
}
