// Test hooks for tools/check_game.py. The runner compiles this into a
// temporary library and loads it into the unmodified engine with
// DYLD_INSERT_LIBRARIES on macOS or LD_PRELOAD on Linux. Each feature is
// off unless its environment variable is set.
//
// SRB32X_SPEED=F lets the engine run up to F times faster than real time.
// SDL reads mach_absolute_time on macOS and clock_gettime on Linux for
// SDL_GetPerformanceCounter and SDL_GetTicks, which SRB2 uses to count
// tics and cap frames. SDL_Delay sleeps with nanosleep, and SRB2's Linux
// frame cap with clock_nanosleep. Only calls from the engine and SDL
// change: system libraries such as CoreFoundation turn the same clock into
// kernel deadlines, and a fast clock there would make them wait.
// Wall-clock time, time() and gettimeofday, is left alone.
//
// The engine sees a clock that advances by what its main thread sleeps
// and only a twentieth of real time while it works. SRB2 caps frames at
// 35 per second, so every frame then lasts exactly one tic, however long
// it really takes. SRB2 never runs two tics in one frame, which would
// build both from one sample of input, or drops a late frame to a single
// tic, as it would under CPU load at real speed. The library makes the
// sleeps really last 1/F of their length, as far as the work allows, so
// the game runs at F times real speed or as fast as the CPU can. A main
// thread that reads the clock 100 times without sleeping is waiting for
// it, so each further read moves the clock on by 20 microseconds. Other threads,
// such as the dummy audio driver, which paces itself with SDL_Delay, sleep
// until the engine's clock has advanced as far, but never longer than
// real time, so music and sound effects keep up with the game.
//
// SRB32X_SEED=N serves a fixed byte stream for /dev/urandom and
// /dev/random. SRB2's I_GetRandomBytes reads that file with fopen and
// fread to seed M_Random, which seeds P_Random for each new game, so a
// session's random numbers repeat for the same seed.
//
// On macOS, SRB2's I_Error shows a modal message box through SDL, which
// would wait on screen for a click. The library always replaces
// -[NSAlert runModal] so the text goes to the log and the engine exits,
// and says so at startup. The thumbnail capture (srb32x/thumbnails.py)
// loads it for this alone.
//
// SRB32X_KEYS=PATH types menu keys. A test script asks for keys by
// writing a line such as "enter right enter end" to PATH with
// io.openlocal. A background thread removes the file and types each key
// through the engine's own SDL_PushEvent, so the presses take the same
// path as a real keyboard. A number waits that many milliseconds of game
// time. The dummy video driver has no focus, and SRB2 posts SDL key
// events without checking it.
//
// SRB32X_OPENGL=1, on macOS with SDL's Cocoa video driver, runs SRB2's
// OpenGL renderer with no window on screen and draws into a framebuffer
// object (see "OpenGL without a window on screen" below).
//
// SRB32X_POLYGONS=PATH dumps the floor polygons SRB2's OpenGL renderer
// built for the current map whenever a script writes "MAPX1 end" to PATH
// (see "OpenGL floor polygons" below).
#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#ifdef __APPLE__
#include <mach-o/dyld.h>
#include <mach-o/getsect.h>
#include <mach/mach_time.h>
#include <objc/message.h>
#include <objc/runtime.h>
#else
#include <link.h>
#endif

// ---- Configuration ----------------------------------------------------

static uint64_t speed = 1000; // clock factor in thousandths
static int seeded;
static uint64_t seed;
// Clock units per nanosecond: mach_absolute_time ticks on macOS.
static uint64_t numer = 1, denom = 1;

#ifdef __APPLE__
static struct code_range { uintptr_t low, high; } executable, sdl;

static void find_engine_code(void)
{
    // Official builds link SDL statically. Also accept a linked SDL2 dylib.
    for (uint32_t i = 0; i < _dyld_image_count(); ++i) {
        const struct mach_header_64 *image = (const void *)_dyld_get_image_header(i);
        const char *path = _dyld_get_image_name(i);
        if (!image || !path)
            continue;
        const char *name = strrchr(path, '/');
        name = name ? name + 1 : path;
        struct code_range *range;
        if (image->filetype == MH_EXECUTE)
            range = &executable;
        else if (!strcmp(name, "SDL2") || !strncmp(name, "libSDL2.", 8)
                 || !strncmp(name, "libSDL2-", 8))
            range = &sdl;
        else
            continue;
        unsigned long size = 0;
        uint8_t *text = getsectiondata(image, "__TEXT", "__text", &size);
        range->low = (uintptr_t)text;
        range->high = range->low + size;
    }
}
#endif

static void read_settings(void)
{
    const char *text = getenv("SRB32X_SPEED");
    if (text && *text) {
        double factor = strtod(text, NULL);
        if (factor >= 1 && factor <= 1000)
            speed = (uint64_t)(factor * 1000 + 0.5);
    }
    text = getenv("SRB32X_SEED");
    if (text && *text) {
        seeded = 1;
        seed = strtoull(text, NULL, 0);
    }
#ifdef __APPLE__
    find_engine_code();
    mach_timebase_info_data_t base;
    if (mach_timebase_info(&base) == KERN_SUCCESS && base.numer && base.denom) {
        numer = base.numer;
        denom = base.denom;
    }
#endif
}

static void configure(void)
{
    static pthread_once_t once = PTHREAD_ONCE_INIT;
    pthread_once(&once, read_settings);
}

static uint64_t scale(uint64_t value, uint64_t times, uint64_t over)
{
    return (uint64_t)((unsigned __int128)value * times / over);
}

static struct timespec to_timespec(uint64_t ns)
{
    struct timespec ts = {(time_t)(ns / 1000000000), (long)(ns % 1000000000)};
    return ts;
}

static uint64_t to_ns(const struct timespec *ts)
{
    return (uint64_t)ts->tv_sec * 1000000000 + (uint64_t)ts->tv_nsec;
}

// ---- Real functions -----------------------------------------------------
// dyld does not interpose calls made from the interposing library, so on
// macOS these are the system functions. LD_PRELOAD does, so Linux looks
// up the next definition.

#ifdef __APPLE__
#define REAL(name) name
#else
static int (*real_clock_gettime)(clockid_t, struct timespec *);
static int (*real_nanosleep)(const struct timespec *, struct timespec *);
static int (*real_clock_nanosleep)(clockid_t, int, const struct timespec *, struct timespec *);
static FILE *(*real_fopen)(const char *, const char *);
static FILE *(*real_fopen64)(const char *, const char *);
#define REAL(name) (real_##name ? real_##name : \
    (real_##name = (__typeof__(real_##name))dlsym(RTLD_NEXT, #name)))
#endif

static void real_sleep(uint64_t ns)
{
    struct timespec ts = to_timespec(ns);
    while (REAL(nanosleep)(&ts, &ts) && errno == EINTR)
        ;
}

// ---- Callers ------------------------------------------------------------

#ifdef __APPLE__
// read_settings publishes both code ranges through pthread_once.
static int from_engine(const void *caller)
{
    uintptr_t address = (uintptr_t)caller;
    return (address >= executable.low && address < executable.high)
        || (address >= sdl.low && address < sdl.high);
}
#else
// Accept the executable and a shared SDL 2.
typedef struct { uintptr_t address; int index, engine; } lookup;

static int find_object(struct dl_phdr_info *info, size_t size, void *data)
{
    lookup *l = data;
    (void)size;
    for (int i = 0; i < info->dlpi_phnum; ++i) {
        const ElfW(Phdr) *ph = &info->dlpi_phdr[i];
        uintptr_t start = info->dlpi_addr + ph->p_vaddr;
        if (ph->p_type == PT_LOAD && l->address >= start && l->address < start + ph->p_memsz) {
            l->engine = l->index == 0 || strstr(info->dlpi_name, "libSDL2");
            return 1;
        }
    }
    ++l->index;
    return 0;
}

static int from_engine(const void *caller)
{
    // Calls come from a handful of places, so remember each answer.
    static struct { uintptr_t address; int engine; } seen[64];
    static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
    uintptr_t address = (uintptr_t)caller;
    unsigned slot = (unsigned)(address >> 2) % 64;
    pthread_mutex_lock(&lock);
    int known = seen[slot].address == address, engine = seen[slot].engine;
    pthread_mutex_unlock(&lock);
    if (known)
        return engine;
    lookup l = {address, 0, 0};
    dl_iterate_phdr(find_object, &l);
    pthread_mutex_lock(&lock);
    seen[slot].address = address;
    seen[slot].engine = l.engine;
    pthread_mutex_unlock(&lock);
    return l.engine;
}
#endif

// ---- Clock ------------------------------------------------------------
// Times are in clock units: mach_absolute_time ticks on macOS and
// CLOCK_MONOTONIC_RAW nanoseconds on Linux.

#define CRAWL 50       // thousandths of real time while the engine works
#define SPIN_READS 100 // main thread reads that make a wait
#define SPIN_STEP 20   // microseconds added by each further read

static pthread_mutex_t clock_lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_t main_thread;
static int started, asleep;
static uint64_t last_real; // real time of the last update
static uint64_t game;      // the engine's time
static uint64_t carry;     // part of a unit left over, in thousandths
static uint64_t due;       // when the engine's time is due at full speed
static uint64_t reads;     // main thread reads since it last slept

#ifdef __APPLE__
static uint64_t real_now(void)
{
    return mach_absolute_time();
}
#else
static uint64_t real_now(void)
{
    struct timespec ts;
    REAL(clock_gettime)(CLOCK_MONOTONIC_RAW, &ts);
    return to_ns(&ts);
}
#endif

static int in_main_thread(void)
{
    return pthread_equal(pthread_self(), main_thread);
}

// Bring the engine's time up to date. Call with the lock held.
static void update(uint64_t now)
{
    if (!started) {
        started = 1;
        last_real = game = due = now;
    }
    if (now <= last_real)
        return;
    uint64_t elapsed = now - last_real;
    last_real = now;
    if (asleep) // the main thread's sleep has already been counted
        return;
    unsigned __int128 gained = (unsigned __int128)elapsed * CRAWL + carry;
    game += (uint64_t)(gained / 1000);
    due += scale((uint64_t)(gained / 1000), 1000, speed);
    carry = (uint64_t)(gained % 1000);
}

static uint64_t engine_now(void)
{
    uint64_t now = real_now();
    pthread_mutex_lock(&clock_lock);
    update(now);
    if (in_main_thread() && ++reads > SPIN_READS) {
        // The main thread is waiting for the clock without sleeping.
        uint64_t step = scale(SPIN_STEP * 1000, denom, numer);
        game += step;
        due += scale(step, 1000, speed);
    }
    uint64_t result = game;
    pthread_mutex_unlock(&clock_lock);
    return result;
}

// Sleep for `span` units of engine time.
static void engine_sleep(uint64_t span)
{
    uint64_t now = real_now();
    pthread_mutex_lock(&clock_lock);
    update(now);
    if (in_main_thread()) {
        // Count the sleep at once and wait until it is due at full speed.
        // Up to a tic of lost real time, such as late wakeups, is made up.
        uint64_t credit = scale(scale(1000000000 / 35, denom, numer), 1000, speed);
        game += span;
        reads = 0;
        if (due + credit < now)
            due = now - credit;
        due += scale(span, 1000, speed);
        // Never sleep longer than the engine asked for.
        uint64_t wait = due > now ? due - now : 0;
        if (wait > span)
            wait = span;
        asleep = 1;
        pthread_mutex_unlock(&clock_lock);
        real_sleep(scale(wait, numer, denom));
        pthread_mutex_lock(&clock_lock);
        asleep = 0;
        last_real = real_now();
        pthread_mutex_unlock(&clock_lock);
        return;
    }
    // Other threads wait for the engine's time, or for real time.
    uint64_t until = game + span, limit = now + span;
    pthread_mutex_unlock(&clock_lock);
    for (;;) {
        now = real_now();
        pthread_mutex_lock(&clock_lock);
        update(now);
        uint64_t left = game < until ? until - game : 0;
        pthread_mutex_unlock(&clock_lock);
        if (!left || now >= limit)
            return;
        uint64_t step = scale(left, 1000, speed);
        if (step > limit - now)
            step = limit - now;
        real_sleep(scale(step, numer, denom) + 100000);
    }
}

// Sleep for a span of game time.
static void pause_ms(double ms)
{
    configure();
    uint64_t ns = (uint64_t)(ms * 1e6);
    if (speed == 1000)
        real_sleep(ns);
    else
        engine_sleep(scale(ns, denom, numer));
}

static int fast_nanosleep(const struct timespec *request, struct timespec *remain,
                          const void *caller)
{
    configure();
    if (speed == 1000 || !request || !from_engine(caller))
        return REAL(nanosleep)(request, remain);
    engine_sleep(scale(to_ns(request), denom, numer));
    if (remain)
        *remain = to_timespec(0);
    return 0;
}

#ifdef __APPLE__
static uint64_t fast_mach_absolute_time(void)
{
    configure();
    if (speed == 1000 || !from_engine(__builtin_return_address(0)))
        return mach_absolute_time();
    return engine_now();
}

static int mac_nanosleep(const struct timespec *request, struct timespec *remain)
{
    return fast_nanosleep(request, remain, __builtin_return_address(0));
}
#else
// SDL reads CLOCK_MONOTONIC_RAW and SRB2 sleeps on CLOCK_MONOTONIC. Every
// monotonic clock follows the engine's time from its own starting value.
static int64_t offsets[16];
static int offset_known[16];

static int is_monotonic(clockid_t clock)
{
    return clock == CLOCK_MONOTONIC || clock == CLOCK_MONOTONIC_RAW ||
        clock == CLOCK_MONOTONIC_COARSE || clock == CLOCK_BOOTTIME;
}

// The engine's time as read on a monotonic clock that now reads `real`.
static uint64_t engine_time(clockid_t clock, uint64_t real)
{
    uint64_t now = engine_now();
    unsigned slot = (unsigned)clock % 16;
    pthread_mutex_lock(&clock_lock);
    if (!offset_known[slot]) {
        offsets[slot] = (int64_t)(real - now);
        offset_known[slot] = 1;
    }
    int64_t offset = offsets[slot];
    pthread_mutex_unlock(&clock_lock);
    return now + (uint64_t)offset;
}

int clock_gettime(clockid_t clock, struct timespec *ts)
{
    int result = REAL(clock_gettime)(clock, ts);
    configure();
    if (result || speed == 1000 || !is_monotonic(clock) ||
        !from_engine(__builtin_return_address(0)))
        return result;
    *ts = to_timespec(engine_time(clock, to_ns(ts)));
    return 0;
}

int nanosleep(const struct timespec *request, struct timespec *remain)
{
    return fast_nanosleep(request, remain, __builtin_return_address(0));
}

int usleep(useconds_t us)
{
    struct timespec ts = to_timespec((uint64_t)us * 1000);
    return fast_nanosleep(&ts, NULL, __builtin_return_address(0));
}

// SRB2's I_SleepDuration sleeps with a relative CLOCK_MONOTONIC request.
int clock_nanosleep(clockid_t clock, int flags, const struct timespec *request,
                    struct timespec *remain)
{
    configure();
    if (speed == 1000 || !request || !is_monotonic(clock) ||
        !from_engine(__builtin_return_address(0)))
        return REAL(clock_nanosleep)(clock, flags, request, remain);
    uint64_t span = to_ns(request);
    if (flags & TIMER_ABSTIME) {
        struct timespec real;
        REAL(clock_gettime)(clock, &real);
        uint64_t now = engine_time(clock, to_ns(&real));
        span = span > now ? span - now : 0;
    }
    engine_sleep(span);
    if (remain && !(flags & TIMER_ABSTIME))
        *remain = to_timespec(0);
    return 0;
}
#endif

// ---- Random bytes -----------------------------------------------------

typedef struct { uint64_t state; } stream;

// SplitMix64: a fixed, well-mixed sequence for each seed and file open.
static uint64_t next(stream *s)
{
    uint64_t z = (s->state += 0x9e3779b97f4a7c15u);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9u;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebu;
    return z ^ (z >> 31);
}

static size_t fill(stream *s, char *buffer, size_t size)
{
    for (size_t i = 0; i < size; i += 8) {
        uint64_t word = next(s);
        memcpy(buffer + i, &word, size - i < 8 ? size - i : 8);
    }
    return size;
}

static int close_stream(void *cookie)
{
    free(cookie);
    return 0;
}

#ifdef __APPLE__
static int read_stream(void *cookie, char *buffer, int size)
{
    return (int)fill(cookie, buffer, (size_t)size);
}
#else
static ssize_t read_stream(void *cookie, char *buffer, size_t size)
{
    return (ssize_t)fill(cookie, buffer, size);
}
#endif

static FILE *random_file(const char *path, const char *mode)
{
    static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
    static uint64_t opened;
    configure();
    if (!seeded || !path || !mode || *mode != 'r' ||
        (strcmp(path, "/dev/urandom") && strcmp(path, "/dev/random")))
        return NULL;
    stream *s = malloc(sizeof *s);
    if (!s)
        return NULL;
    pthread_mutex_lock(&lock);
    s->state = seed;
    // Give each open of the file its own part of the sequence.
    for (uint64_t i = 0; i <= opened; ++i)
        s->state = next(s);
    ++opened;
    pthread_mutex_unlock(&lock);
#ifdef __APPLE__
    FILE *file = funopen(s, read_stream, NULL, NULL, close_stream);
#else
    cookie_io_functions_t io = {read_stream, NULL, NULL, close_stream};
    FILE *file = fopencookie(s, "r", io);
#endif
    if (!file)
        free(s);
    return file;
}

static FILE *seeded_fopen(const char *path, const char *mode)
{
    FILE *file = random_file(path, mode);
    return file ? file : REAL(fopen)(path, mode);
}

#ifdef __APPLE__
#define INTERPOSE(replacement, original) \
    __attribute__((used)) static const struct { const void *with, *what; } \
    interpose_##original __attribute__((section("__DATA,__interpose"))) = \
        {(const void *)replacement, (const void *)original};
INTERPOSE(fast_mach_absolute_time, mach_absolute_time)
INTERPOSE(mac_nanosleep, nanosleep)
INTERPOSE(seeded_fopen, fopen)
#else
FILE *fopen(const char *path, const char *mode)
{
    return seeded_fopen(path, mode);
}

FILE *fopen64(const char *path, const char *mode)
{
    FILE *file = random_file(path, mode);
    return file ? file : REAL(fopen64)(path, mode);
}
#endif

// ---- Menu keys ----------------------------------------------------------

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
        pause_ms(80);
    }
}

static void type(char *line)
{
    // strtok_r: the engine's main thread calls strtok, which keeps one
    // position for the whole process.
    char *save;
    for (char *word = strtok_r(line, " \t\r\n", &save); word; word = strtok_r(NULL, " \t\r\n", &save)) {
        if (!strcmp(word, "end"))
            return;
        char *rest;
        long wait = strtol(word, &rest, 10);
        if (*word && !*rest) {
            pause_ms((double)wait);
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
        pause_ms(170); // let menu transitions finish between presses
    }
}

static void *watch(void *path)
{
    char line[512];
    for (;; pause_ms(50)) {
        FILE *file = REAL(fopen)(path, "r");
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

// ---- OpenGL without a window on screen ----------------------------------

#ifdef __APPLE__
// SRB32X_OPENGL=1, with SDL's Cocoa video driver, lets SRB2's OpenGL
// renderer run with nothing on screen. SDL is linked into the engine, so
// its own calls cannot be interposed, but its Cocoa calls go through the
// Objective-C runtime. The window is never ordered on screen and the app
// never activates, so it takes no focus and never grabs the mouse. A
// window that was never shown has no drawable, so each GL context draws
// into its own framebuffer object, bound whenever SDL makes the context
// current. SRB2 2.2.15 never binds a framebuffer itself, so everything,
// including its screen textures and the glReadPixels behind its
// screenshots, uses that one. A buffer swap only flushes.
enum { GL_FB = 0x8D40, GL_RB = 0x8D41, GL_COLOR0 = 0x8CE0, GL_DEPTH = 0x8D00, GL_STENCIL = 0x8D20,
       GL_RGBA8_ = 0x8058, GL_DEPTH24_STENCIL8_ = 0x88F0, GL_FB_COMPLETE = 0x8CD5 };
enum { FB_WIDTH = 1920, FB_HEIGHT = 1200 };

static struct {
    void (*gen_fb)(int, unsigned *), (*bind_fb)(unsigned, unsigned);
    void (*gen_rb)(int, unsigned *), (*bind_rb)(unsigned, unsigned);
    void (*storage)(unsigned, unsigned, int, int);
    void (*attach)(unsigned, unsigned, unsigned, unsigned);
    unsigned (*status)(unsigned);
    void (*flush)(void);
    void *(*current)(void);
} gl;

static struct { void *context; unsigned fb; } targets[8];

static void bind_target(void)
{
    void *context = gl.current();
    if (!context)
        return;
    size_t i = 0;
    while (i < sizeof targets / sizeof *targets && targets[i].context && targets[i].context != context)
        ++i;
    if (i == sizeof targets / sizeof *targets)
        return;
    if (!targets[i].context) {
        unsigned rb[2];
        targets[i].context = context;
        gl.gen_fb(1, &targets[i].fb);
        gl.bind_fb(GL_FB, targets[i].fb);
        gl.gen_rb(2, rb);
        gl.bind_rb(GL_RB, rb[0]);
        gl.storage(GL_RB, GL_RGBA8_, FB_WIDTH, FB_HEIGHT);
        gl.attach(GL_FB, GL_COLOR0, GL_RB, rb[0]);
        gl.bind_rb(GL_RB, rb[1]);
        gl.storage(GL_RB, GL_DEPTH24_STENCIL8_, FB_WIDTH, FB_HEIGHT);
        gl.attach(GL_FB, GL_DEPTH, GL_RB, rb[1]);
        gl.attach(GL_FB, GL_STENCIL, GL_RB, rb[1]);
        unsigned status = gl.status(GL_FB);
        fprintf(stderr, "preload: OpenGL draws offscreen at %dx%d%s\n", FB_WIDTH, FB_HEIGHT,
                status == GL_FB_COMPLETE ? "" : " (framebuffer incomplete)");
    }
    gl.bind_fb(GL_FB, targets[i].fb);
}

static IMP real_make_current;
static void offscreen_make_current(id self, SEL selector)
{
    ((void (*)(id, SEL))real_make_current)(self, selector);
    bind_target();
}

static void offscreen_flush(id self, SEL selector)
{
    (void)self, (void)selector;
    gl.flush();
}

static void stay_hidden(id self, SEL selector, id arg) { (void)self, (void)selector, (void)arg; }
static void stay_hidden0(id self, SEL selector) { (void)self, (void)selector; }
static void stay_hidden2(id self, SEL selector, long a, long b) { (void)self, (void)selector, (void)a, (void)b; }
static void stay_inactive(id self, SEL selector, signed char arg) { (void)self, (void)selector, (void)arg; }

static IMP replace(const char *class, const char *name, IMP with)
{
    Class c = objc_getClass(class);
    Method m = c ? class_getInstanceMethod(c, sel_registerName(name)) : NULL;
    if (!m) {
        fprintf(stderr, "preload: -[%s %s] not found\n", class, name);
        return NULL;
    }
    return method_setImplementation(m, with);
}

static void offscreen_opengl(void)
{
    void *lib = dlopen("/System/Library/Frameworks/OpenGL.framework/OpenGL", RTLD_LAZY);
#define GL_LOAD(field, name) (gl.field = (__typeof__(gl.field))(lib ? dlsym(lib, name) : NULL))
    if (!GL_LOAD(gen_fb, "glGenFramebuffersEXT") || !GL_LOAD(bind_fb, "glBindFramebufferEXT")
        || !GL_LOAD(gen_rb, "glGenRenderbuffersEXT") || !GL_LOAD(bind_rb, "glBindRenderbufferEXT")
        || !GL_LOAD(storage, "glRenderbufferStorageEXT") || !GL_LOAD(attach, "glFramebufferRenderbufferEXT")
        || !GL_LOAD(status, "glCheckFramebufferStatusEXT") || !GL_LOAD(flush, "glFlush")
        || !GL_LOAD(current, "CGLGetCurrentContext")) {
        fprintf(stderr, "preload: OpenGL framework functions not found, OpenGL not offscreen\n");
        return;
    }
#undef GL_LOAD
    // AppKit is loaded by now: the engine links Cocoa.
    replace("NSWindow", "makeKeyAndOrderFront:", (IMP)stay_hidden);
    replace("NSWindow", "orderFront:", (IMP)stay_hidden);
    replace("NSWindow", "orderFrontRegardless", (IMP)stay_hidden0);
    replace("NSWindow", "makeKeyWindow", (IMP)stay_hidden0);
    replace("NSWindow", "makeMainWindow", (IMP)stay_hidden0);
    replace("NSWindow", "orderWindow:relativeTo:", (IMP)stay_hidden2);
    replace("NSWindow", "toggleFullScreen:", (IMP)stay_hidden);
    replace("NSApplication", "activateIgnoringOtherApps:", (IMP)stay_inactive);
    replace("NSApplication", "activate", (IMP)stay_hidden0);
    real_make_current = replace("NSOpenGLContext", "makeCurrentContext", (IMP)offscreen_make_current);
    replace("NSOpenGLContext", "flushBuffer", (IMP)offscreen_flush);
    if (real_make_current)
        fprintf(stderr, "preload: OpenGL windows stay off screen\n");
}
#endif

// ---- OpenGL floor polygons -----------------------------------------------

// SRB32X_POLYGONS=PATH dumps the floor and ceiling polygons SRB2's OpenGL
// renderer built for the current map (hw_bsp.c HWR_CreatePlanePolygons).
// A test script writes "MAPX1 end" to PATH with io.openlocal. A background
// thread removes the file and writes polygons-MAPX1.txt beside it: one line
// per subsector with its number and its points, or NULL, then "end". The
// engine exports extrasubsectors and addsubsector, and the polygons stay
// unchanged until the next map loads.
typedef struct { float x, y, z; } poly_point;
typedef struct { int32_t count; poly_point points[]; } plane_poly;

static void dump_polygons(const char *request, const char *map)
{
    plane_poly ***extra = dlsym(RTLD_DEFAULT, "extrasubsectors");
    size_t *count = dlsym(RTLD_DEFAULT, "addsubsector");
    char path[1024];
    const char *slash = strrchr(request, '/');
    snprintf(path, sizeof path, "%.*spolygons-%s.txt", slash ? (int)(slash - request + 1) : 0, request, map);
    FILE *out = REAL(fopen)(path, "w");
    if (!out)
        return;
    if (!extra || !count || !*extra) {
        fprintf(out, "missing\n");
    } else {
        for (size_t i = 0; i < *count; ++i) {
            plane_poly *p = (*extra)[i];
            fprintf(out, "%zu", i);
            if (!p)
                fprintf(out, " NULL");
            else
                for (int32_t k = 0; k < p->count; ++k)
                    fprintf(out, " %.4f,%.4f", p->points[k].x, p->points[k].y);
            fprintf(out, "\n");
        }
    }
    fprintf(out, "end\n");
    fclose(out);
}

static void *watch_polygons(void *request)
{
    char line[64];
    for (;; pause_ms(50)) {
        FILE *file = REAL(fopen)(request, "r");
        if (!file)
            continue;
        size_t size = fread(line, 1, sizeof line - 1, file);
        fclose(file);
        line[size] = '\0';
        char map[16];
        if (!strstr(line, " end") || sscanf(line, "%15s", map) != 1)
            continue;
        remove(request);
        dump_polygons(request, map);
    }
    return NULL;
}

// ---- Message boxes ------------------------------------------------------

#ifdef __APPLE__
static const char *text_of(id object, const char *getter)
{
    id text = ((id (*)(id, SEL))objc_msgSend)(object, sel_registerName(getter));
    const char *utf8 = text ? ((const char *(*)(id, SEL))objc_msgSend)(text, sel_registerName("UTF8String")) : NULL;
    return utf8 ? utf8 : "";
}

static long quiet_run_modal(id alert, SEL selector)
{
    (void)selector;
    fprintf(stderr, "preload: message box not shown: %s: %s\n",
            text_of(alert, "messageText"), text_of(alert, "informativeText"));
    return 1000; // NSAlertFirstButtonReturn
}

static void quiet_alerts(void)
{
    Class alert = objc_getClass("NSAlert");
    Method run = alert ? class_getInstanceMethod(alert, sel_registerName("runModal")) : NULL;
    if (run) {
        method_setImplementation(run, (IMP)quiet_run_modal);
        // The runner and the thumbnail capture look for this line.
        fprintf(stderr, "preload: message boxes stay off screen\n");
    } else {
        fprintf(stderr, "preload: NSAlert not found, message boxes not hidden\n");
    }
}
#endif

__attribute__((constructor)) static void begin(void)
{
    main_thread = pthread_self();
    configure();
    fprintf(stderr, "preload: speed %.3f seed %s\n", speed / 1000.0,
            seeded ? getenv("SRB32X_SEED") : "none");
#ifdef __APPLE__
    quiet_alerts();
    if (getenv("SRB32X_OPENGL"))
        offscreen_opengl();
#endif
    const char *polygons = getenv("SRB32X_POLYGONS");
    if (polygons) {
        pthread_t thread;
        pthread_create(&thread, NULL, watch_polygons, strdup(polygons));
        pthread_detach(thread);
    }
    const char *path = getenv("SRB32X_KEYS");
    if (!path)
        return;
    push = (int (*)(sdl_event *))dlsym(RTLD_DEFAULT, "SDL_PushEvent");
    if (!push) {
        fprintf(stderr, "keys: SDL_PushEvent not found\n");
        return;
    }
    pthread_t thread;
    pthread_create(&thread, NULL, watch, strdup(path));
    pthread_detach(thread);
}
