// Optional v0.2a credits timer. Link against the PicoDrive libretro core
// like tools/capture.c and run with a raw .32x path. The script enters the
// title cheat (Up, Down, Down, Down, Up) during the logo, opens About and
// presses Mode+C, which m_main.c answers with the credits. It prints the
// 60 Hz frames between F_Ticker's first count on each card and the next.
#include <stdio.h>
#include <string.h>
#include <stdint.h>
#include "libretro.h"

static const uint16_t *ram;
static unsigned held;
static bool environment(unsigned cmd, void *data)
{
    if (cmd == RETRO_ENVIRONMENT_SET_MEMORY_MAPS) {
        const struct retro_memory_map *map = data;
        for (unsigned i = 0; i < map->num_descriptors; ++i) {
            const struct retro_memory_descriptor *d = &map->descriptors[i];
            if (d->start == 0x6000000 && d->len >= 0x40000)
                ram = d->ptr;
        }
        return true;
    }
    if (cmd == RETRO_ENVIRONMENT_GET_VARIABLE) {
        struct retro_variable *v = data;
        if (strcmp(v->key, "picodrive_input1"))
            return false;
        v->value = "6 button pad"; // for Mode
        return true;
    }
    if (cmd == RETRO_ENVIRONMENT_GET_SYSTEM_DIRECTORY ||
        cmd == RETRO_ENVIRONMENT_GET_SAVE_DIRECTORY) {
        *(const char **)data = ".";
        return true;
    }
    return cmd == RETRO_ENVIRONMENT_SET_PIXEL_FORMAT;
}

static void poll(void) {}
static int16_t pad(unsigned port, unsigned device, unsigned index, unsigned id)
{
    return !port && device == RETRO_DEVICE_JOYPAD && (held >> id & 1);
}
static size_t sound(const int16_t *samples, size_t n) { return n; }
static void audio(int16_t left, int16_t right) {}
static void video(const void *data, unsigned width, unsigned height, size_t pitch) {}

static unsigned buttons(int frame)
{
    const unsigned up = 1 << RETRO_DEVICE_ID_JOYPAD_UP, down = 1 << RETRO_DEVICE_ID_JOYPAD_DOWN;
    const unsigned cheat[] = {up, down, down, down, up};
    if (frame >= 990 && frame < 1320) // the logo fades in around here
        return frame % 6 < 3 ? cheat[frame / 6 % 5] : 0;
    if (frame >= 1840 && frame < 1846) // the cheat leaves the cursor on About
        return 1 << RETRO_DEVICE_ID_JOYPAD_B;
    if (frame >= 1900 && frame < 1906) // Mode and C (PicoDrive maps C to A)
        return 1 << RETRO_DEVICE_ID_JOYPAD_SELECT | 1 << RETRO_DEVICE_ID_JOYPAD_A;
    return 0;
}

int main(int argc, char **argv)
{
    if (argc != 2) return 1;
    retro_set_environment(environment);
    retro_set_video_refresh(video);
    retro_set_audio_sample(audio);
    retro_set_audio_sample_batch(sound);
    retro_set_input_poll(poll);
    retro_set_input_state(pad);
    retro_init();
    struct retro_game_info info = {.path = argv[1]};
    if (!retro_load_game(&info)) return 1;
    retro_set_controller_port_device(0, RETRO_DEVICE_JOYPAD);
    int card = -1, start = 0, last = 0;
    for (int frame = 0; frame < 9000; ++frame) {
        held = buttons(frame);
        retro_run();
        if (frame < 1900 || !ram) continue;
        // v0.2a f_main.c statics: cardTimer, then curCard.
        int timer = (int16_t)ram[0x87e4/2], current = (int16_t)ram[0x87e6/2];
        if (current == card + 1 && timer == (card < 0 ? 239 : 240)) {
            if (card >= 0) printf("card %d: %d frames\n", card + 1, frame - start);
            card = current;
            start = frame;
        } else if (current == card + 1 && timer == -1 && card == 7) {
            printf("card 8: %d frames\n", frame - start);
            last = frame;
            break;
        }
    }
    retro_unload_game();
    retro_deinit();
    return last ? 0 : 1;
}
