// Local, single-client worker. No model, audio or transcript data is written to disk.
// A fresh online stream is required even when the recognizer is reused.
#include "../NativeCore/include/NativeBridge.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <poll.h>
#include <unistd.h>
#include <errno.h>

extern void UMEndLiveStream(void *);
extern int UMRestartLiveSpeech(void *);
static int reply(int32_t endpoint, const char *text) {
    size_t length = text ? strlen(text) : 0;
    if (length > 8 * 1024 * 1024) return 0;
    int32_t header[] = {endpoint, (int32_t)length};
    return fwrite(header, sizeof(header), 1, stdout) == 1 &&
           (!length || fwrite(text, 1, length, stdout) == length) && fflush(stdout) == 0;
}
int main(int argc, char **argv) {
    if (argc != 3 && argc != 5) return 1;
    void *session = argc == 3 ? UMCreateTOneStream(argv[1],argv[2])
                             : UMCreateGigaAMV4Stream(argv[1],argv[2],argv[3],argv[4]);
    if (!session || !reply(0,NULL)) return 2;
    int idle = 0;
    for (;;) {
        if (idle) {
            struct pollfd fd = {STDIN_FILENO,POLLIN,0};
            int status;
            do { status = poll(&fd,1,20000); } while (status < 0 && errno == EINTR);
            if (status <= 0 || !(fd.revents & POLLIN)) break;
        }
        int32_t packet[3];
        if (fread(packet,sizeof(packet),1,stdin) != 1) break;
        int32_t count = packet[0], rate = packet[1], finished = packet[2];
        if (idle) {
            if (count != -1 || !UMRestartLiveSpeech(session) || !reply(0,NULL)) break;
            idle = 0;
            continue;
        }
        if (count < 0 || count > 1048576 || rate <= 0 || rate > 768000) break;
        float *samples = count ? malloc(sizeof(float)*count) : NULL;
        if (count && (!samples || fread(samples,sizeof(float),count,stdin) != (size_t)count)) {
            free(samples);
            break;
        }
        int32_t endpoint = 0;
        char *text = UMDecodeLiveSpeech(session,samples,count,rate,finished,&endpoint);
        free(samples);
        int ok = reply(endpoint,text);
        UMFree(text);
        if (!ok) break;
        if (finished) UMEndLiveStream(session);
        idle = finished;
    }
    UMDestroyLiveSpeech(session);
    return 0;
}
