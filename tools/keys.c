// Offscreen menu input for tools/check_game.py. The runner compiles this
// into a temporary library and loads it into the unmodified engine with
// DYLD_INSERT_LIBRARIES (LD_PRELOAD elsewhere). A test script asks for
// keys by writing a line such as "enter right enter end" to the file
// named by SRB32X_KEYS with io.openlocal. A background thread removes
// the file and types each key through the engine's own SDL_PushEvent, so
// the presses take the same path as a real keyboard. A number waits that
// many milliseconds. The dummy video driver has no focus, and SRB2 posts
// SDL key events without checking it.
#include <dlfcn.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

typedef struct {
    uint32_t type, timestamp, window;
    uint8_t state, repeat, padding[2];
    int32_t scancode, sym;
    uint16_t mod;
    uint32_t unused;
} key_event;

typedef union {
    key_event key;
    uint8_t size[56]; // sizeof(SDL_Event) in SDL 2
} sdl_event;

static const struct { const char *name; int32_t scancode; } keys[] = {
    {"enter", 40}, {"escape", 41}, {"right", 79}, {"left", 80},
    {"down", 81}, {"up", 82}, {"n", 17}, {"y", 28},
};

static int (*push)(sdl_event *);

static void press(int32_t scancode)
{
    sdl_event event;
    for (int down = 1; down >= 0; --down) {
        memset(&event, 0, sizeof event);
        event.key.type = down ? 0x300 : 0x301; // SDL_KEYDOWN, SDL_KEYUP
        event.key.state = (uint8_t)down;
        event.key.scancode = scancode;
        if (push(&event) < 0)
            fprintf(stderr, "keys: SDL_PushEvent failed\n");
        usleep(80000);
    }
}

static void type(char *line)
{
    for (char *word = strtok(line, " \t\r\n"); word; word = strtok(NULL, " \t\r\n")) {
        if (!strcmp(word, "end"))
            return;
        char *rest;
        long wait = strtol(word, &rest, 10);
        if (*word && !*rest) {
            usleep((useconds_t)wait * 1000);
            continue;
        }
        size_t i = 0;
        while (i < sizeof keys / sizeof *keys && strcmp(word, keys[i].name))
            ++i;
        if (i == sizeof keys / sizeof *keys) {
            fprintf(stderr, "keys: unknown key %s\n", word);
            continue;
        }
        fprintf(stderr, "keys: %s\n", word);
        press(keys[i].scancode);
        usleep(170000); // let menu transitions finish between presses
    }
}

static void *watch(void *path)
{
    char line[512];
    for (;; usleep(50000)) {
        FILE *file = fopen(path, "r");
        if (!file)
            continue;
        size_t size = fread(line, 1, sizeof line - 1, file);
        fclose(file);
        line[size] = '\0';
        // Lua may still be writing; it ends every request with "end".
        if (!strstr(line, " end"))
            continue;
        remove(path);
        type(line);
    }
    return NULL;
}

__attribute__((constructor)) static void start(void)
{
    const char *path = getenv("SRB32X_KEYS");
    push = (int (*)(sdl_event *))dlsym(RTLD_DEFAULT, "SDL_PushEvent");
    if (!path)
        return;
    if (!push) {
        fprintf(stderr, "keys: SDL_PushEvent not found\n");
        return;
    }
    pthread_t thread;
    pthread_create(&thread, NULL, watch, strdup(path));
    pthread_detach(thread);
}
