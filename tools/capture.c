// Optional v0.2a route sampler. Link against the PicoDrive libretro core.
// Run with a .32x path and an empty destination directory. The game plays
// its own demos in attract mode while the controller remains untouched.
#include <stdio.h>
#include <stdint.h>
#include "libretro.h"

static const uint16_t *ram;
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
    if (cmd == RETRO_ENVIRONMENT_GET_SYSTEM_DIRECTORY ||
        cmd == RETRO_ENVIRONMENT_GET_SAVE_DIRECTORY) {
        *(const char **)data = ".";
        return true;
    }
    return cmd == RETRO_ENVIRONMENT_SET_PIXEL_FORMAT;
}

static void poll(void) {}
static int16_t pad(unsigned port, unsigned device, unsigned index, unsigned id) { return 0; }
static size_t sound(const int16_t *samples, size_t n) { return n; }
static void audio(int16_t left, int16_t right) {}
static void video(const void *data, unsigned width, unsigned height, size_t pitch) {}

static int rounded(unsigned offset)
{
    int32_t value = (uint32_t)ram[offset/2] << 16 | ram[offset/2+1];
    return (int)(value / 65536.0 + (value < 0 ? -0.5 : 0.5));
}

int main(int argc, char **argv)
{
    if (argc != 3) return 1;
    retro_set_environment(environment);
    retro_set_video_refresh(video);
    retro_set_audio_sample(audio);
    retro_set_audio_sample_batch(sound);
    retro_set_input_poll(poll);
    retro_set_input_state(pad);
    retro_init();
    struct retro_game_info info = {.path = argv[1]};
    if (!retro_load_game(&info)) return 1;
    FILE *out = NULL;
    int current = 0, last = -1;
    for (int frame = 0; frame < 11900; ++frame) {
        retro_run();
        // Big endian SH-2 fields in PicoDrive's native-word SDRAM.
        if (!ram || ram[0x23370/2] != 0x4944 || ram[0x23372/2] != 0x4d4f) continue;
        int map = ram[0x23374/2] & 255; // IDMO map number
        int tick = ram[0x8392/2] - ram[0x8db6/2] - 1; // leveltime - rec_start_time
        unsigned pos = ((ram[0x8134/2] & 3) << 16) + ram[0x8136/2] + 20; // player.mo->x
        if (tick < 0 || tick >= 900 || pos >= 0x3ff00 || pos == 0x23cbc) continue;
        if (map != current) {
            if (tick != 0 || (map != 1 && map != 4 && map != 61)) continue;
            char path[1024];
            snprintf(path, sizeof path, "%s/MAP%02d.csv", argv[2], map);
            if (out) fclose(out);
            out = fopen(path, "wx");
            if (!out) return 1;
            current = map;
            last = -1;
        }
        if (tick <= last) continue;
        last = tick;
        fprintf(out, "%d", tick);
        for (int i = 0; i < 4; ++i) fprintf(out, ",%d", rounded(pos + i*4));
        for (int i = 0; i < 5; ++i) fprintf(out, ",%d", rounded(0x88c0 + i*4)); // view
        fprintf(out, ",%d\n", ram[(pos+28)/2]); // sprite state
    }
    if (out) fclose(out);
    retro_unload_game();
    retro_deinit();
    return current == 61 && last >= 897 ? 0 : 1;
}
