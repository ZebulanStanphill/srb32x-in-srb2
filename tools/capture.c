// Optional v0.2a route sampler. Link against the PicoDrive libretro core.
// Run with a .32x path and an empty destination directory. The game plays
// its own demos in attract mode while the controller remains untouched.
#include <stdio.h>
#include <stdint.h>
#include <string.h>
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

// Big endian SH-2 fields in PicoDrive's native-word SDRAM.
static int byte(unsigned offset) { return ((const uint8_t *)ram)[offset^1]; }
static int word(unsigned offset) { return (int16_t)ram[offset/2]; }
static int32_t dword(unsigned offset) { return (uint32_t)ram[offset/2] << 16 | ram[offset/2+1]; }
static unsigned pointer(unsigned offset) { return dword(offset) & 0x3ffff; }

// doomdef.h player_t and mobj_t (VINT is a short on the 32X).
enum { PLAYER = 0x83f4, SCORE = 40, HOMING = 114, HEALTH = 44, STATE = 48, FLAGS2 = 50 };
enum { RINGLIST = 0x80cc, RINGS = 0x80d0, MF_SPECIAL = 1, MF2_SHOOTABLE = 512, MF2_ENEMY = 8192 };
static uint8_t special[4096], type[0x20000];
static int16_t health[0x20000], flags2[0x20000], robot[0x20000];
static struct { int tick, x, y, z, angle; bool written; } pose[4096];
static int robots;

// Each robot's path, with the first and last tick of every pause, so that
// interpolation holds it still in between. It ends where it is destroyed.
static void track(FILE *out, int tick, unsigned node, unsigned key)
{
    if (robot[key] < 0) robot[key] = robots++;
    int id = robot[key];
    if (id >= 4096) return;
    int x = rounded(node+20), y = rounded(node+24), z = rounded(node+28);
    int angle = (uint32_t)dword(node+32) >> 16;
    bool moved = pose[id].tick < 0 || x != pose[id].x || y != pose[id].y || z != pose[id].z || angle != pose[id].angle;
    if (moved && pose[id].tick >= 0 && !pose[id].written)
        fprintf(out, "%d,%d,%d,%d,%d,%d,%d\n", pose[id].tick, id, byte(node), pose[id].x, pose[id].y, pose[id].z, pose[id].angle);
    if (moved)
        fprintf(out, "%d,%d,%d,%d,%d,%d,%d\n", tick, id, byte(node), x, y, z, angle);
    pose[id].tick = tick, pose[id].x = x, pose[id].y = y, pose[id].z = z, pose[id].angle = angle;
    pose[id].written = moved;
}

// Pickups leave the ring list's MF_SPECIAL flag clear (p_mobj.c P_RemoveMobj).
// A shootable object whose health reaches zero has been destroyed; the score
// change in the same frame is the cartridge's award for it.
static int events(FILE *ev, FILE *robo, int tick, unsigned player, int points, bool first)
{
    unsigned list = pointer(RINGLIST);
    int count = word(RINGS), kills = 0;
    for (int i = 0; i < count && i < 4096; ++i) {
        unsigned ring = list + 20*i;
        int now = byte(ring+1) & MF_SPECIAL;
        if (!first && special[i] && !now)
            fprintf(ev, "%d,%d,%d,%d,%d,0\n", tick, byte(ring), word(ring+12), word(ring+14), word(ring+16));
        special[i] = now;
    }
    unsigned node = player;
    for (int n = 0; n < 2000; ++n) {
        node = pointer(node+16); // mobj_t next
        if (node == player || node >= 0x3ff00) break;
        unsigned key = node/2;
        int kind = byte(node), hp = byte(node+HEALTH);
        if (!first && type[key] == kind && health[key] > 0 && !hp && (flags2[key] & MF2_SHOOTABLE)) {
            fprintf(ev, "%d,%d,%d,%d,%d,%d\n", tick, kind, rounded(node+20), rounded(node+24), rounded(node+28), points);
            ++kills;
        }
        if (type[key] != kind) robot[key] = -1;
        if ((word(node+FLAGS2) & MF2_ENEMY) && hp) track(robo, tick, node, key);
        type[key] = kind;
        health[key] = hp;
        flags2[key] = word(node+FLAGS2);
    }
    return kills;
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
    FILE *out = NULL, *ev = NULL, *robo = NULL;
    int current = 0, last = -1, score = 0;
    for (int frame = 0; frame < 11900; ++frame) {
        retro_run();
        if (!ram || ram[0x23370/2] != 0x4944 || ram[0x23372/2] != 0x4d4f) continue;
        int map = ram[0x23374/2] & 255; // IDMO map number
        int tick = ram[0x8392/2] - ram[0x8db6/2] - 1; // leveltime - rec_start_time
        unsigned pos = ((ram[0x8134/2] & 3) << 16) + ram[0x8136/2] + 20; // player.mo->x
        if (tick < 0 || tick >= 900 || pos >= 0x3ff00 || pos == 0x23cbc) continue;
        bool first = map != current;
        if (first) {
            if (tick != 0 || (map != 1 && map != 4 && map != 61)) continue;
            char path[1024];
            if (out) fclose(out);
            if (ev) fclose(ev);
            if (robo) fclose(robo);
            snprintf(path, sizeof path, "%s/MAP%02d.csv", argv[2], map);
            out = fopen(path, "wx");
            snprintf(path, sizeof path, "%s/MAP%02d-events.csv", argv[2], map);
            ev = fopen(path, "wx");
            snprintf(path, sizeof path, "%s/MAP%02d-robots.csv", argv[2], map);
            robo = fopen(path, "wx");
            if (!out || !ev || !robo) return 1;
            memset(type, 255, sizeof type);
            memset(robot, 255, sizeof robot);
            for (int i = 0; i < 4096; ++i) pose[i].tick = -1;
            robots = 0;
            current = map;
            last = -1;
        }
        if (tick <= last) continue;
        last = tick;
        fprintf(out, "%d", tick);
        for (int i = 0; i < 4; ++i) fprintf(out, ",%d", rounded(pos + i*4));
        for (int i = 0; i < 5; ++i) fprintf(out, ",%d", rounded(0x88c0 + i*4)); // view
        fprintf(out, ",%d", ram[(pos+28)/2]); // sprite state
        fprintf(out, ",%d\n", word(PLAYER+HOMING) > 0); // homing afterimage
        int now = dword(PLAYER+SCORE);
        // One award per frame keeps each destroyed object's points apart.
        if (events(ev, robo, tick, pos-20, first ? 0 : now-score, first) > 1) return 1;
        score = now;
    }
    if (out) fclose(out);
    if (ev) fclose(ev);
    if (robo) fclose(robo);
    retro_unload_game();
    retro_deinit();
    return current == 61 && last >= 897 ? 0 : 1;
}
