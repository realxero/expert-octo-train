// lfr_lamps.asi: what a script cannot do for Leonida First Responder. GPL-3.0, see NOTICE.md.
//   the turn signals on the light bar (lamps.hpp)
//   the list of doors and gates around you (doors.hpp)
//   a guard for one crash of the game, see guard() below
//
// The script asks with the VISE event "lfr:lamps":  "hello"  or  "<side 0-3> <alone 0/1> <the car's handle, 32 hex digits>"
// The answer is the event "lfr:lamps.answer":       "ready", "yes", "no" or "lost"
// "lfr:doors" (any payload) is answered by "lfr:doors.answer" with the text of doors().
//
// Finding a car's light component follows VIbrant 0.15.5 by Proper (GPL-3.0): two functions of the game, checked byte by
// byte first. On another version of the game nothing matches and the plugin says "off".
#include "doors.hpp"

#include <vise.h>

#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#define NOMINMAX
#include <windows.h>

#include <atomic>

namespace {

using lfr::Car;

constexpr uint32_t GAME_STAMP = 0x6AF783D4; // 1.0.2.1
constexpr uint64_t DOES_ENTITY_EXIST = 0xD1F0E9882BD42914ULL;
constexpr uint64_t GET_LIGHTS_STATE = 0x67AB7A0838693A63ULL;
constexpr uint64_t SET_LIGHTS_STATE = 0x322DBCF7D628E999ULL;

constexpr uint32_t ENTITY_OF_HANDLE = 0x00C51680, LIGHTS_OF_ENTITY = 0x04E9DBE0;
constexpr uint8_t ENTITY_CODE[] = {0x56, 0x48, 0x83, 0xec, 0x20, 0xe8, 0x46, 0x5c, 0x7e, 0xff, 0x48, 0x85, 0xc0, 0x74, 0x1e, 0x48, 0x89,
    0xc6, 0x48, 0x8b, 0x00, 0xba, 0xdb, 0xcd, 0x23, 0x94, 0x48, 0x89, 0xf1, 0xff, 0x50, 0x08, 0x84, 0xc0, 0x74, 0x09, 0x48, 0x89, 0xf0,
    0x48, 0x83, 0xc4, 0x20, 0x5e, 0xc3, 0x31, 0xf6, 0xeb, 0xf3};
constexpr uint8_t LIGHTS_CODE[] = {0x89, 0xc8, 0x25, 0x00, 0x00, 0x3e, 0x00, 0x3d, 0x00, 0x00, 0x04, 0x00, 0x75, 0x3a, 0x81, 0xe1, 0xff,
    0xff, 0x01, 0x00, 0x0f, 0xaf, 0x0d, 0xe9, 0x03, 0xd2, 0x05, 0x48, 0x8b, 0x05, 0xee, 0x03, 0xd2, 0x05, 0x83, 0xc1, 0x1c, 0x0f, 0xb7,
    0x04, 0x48, 0x48, 0x3d, 0xff, 0xff, 0x00, 0x00, 0x74, 0x17, 0x48, 0x8b, 0x0d, 0xe8, 0x03, 0xd2, 0x05, 0x48, 0x0f, 0xaf, 0x81, 0xc8,
    0x01, 0x00, 0x00, 0x48, 0x03, 0x81, 0xc0, 0x01, 0x00, 0x00, 0xc3, 0x31, 0xc0, 0xc3};
// the game's own code that walks the list of patterns and looks one up: proof that the fields are where we expect them
constexpr uint32_t LIST_LOOP = 0x0006CCB3, LIST_LOOKUP = 0x0006BD30;
constexpr uint8_t LOOP_CODE[] = {0x8b, 0x47, 0x6c, 0x48, 0x85, 0xc0, 0x0f, 0x84, 0x3b, 0x01, 0x00, 0x00, 0x4c, 0x8b, 0x67, 0x70};
constexpr uint8_t LOOKUP_CODE[] = {0x85, 0xc9, 0x74, 0x21, 0x89, 0xc9, 0x48, 0x89, 0xd0, 0x48, 0xc1, 0xe1, 0x03, 0x48, 0x8d, 0x0c, 0x89,
    0x48, 0x8b, 0x50, 0x08, 0x44, 0x39, 0x42, 0x10};

// people's settings, 0 when somebody has none, and the game's own way from an object to its handle
constexpr uint32_t FLAGS_OF_PERSON = 0x04EF6280, HANDLE_OF_OBJECT = 0x01FBBAC0, MAY_JOIN = 0x00625430;
constexpr uint8_t FLAGS_CODE[] = {0x89, 0xc8, 0x25, 0x00, 0x00, 0x3e, 0x00, 0x3d, 0x00, 0x00, 0x06, 0x00};
constexpr uint8_t HANDLE_CODE[] = {0x56, 0x57, 0x53, 0x48, 0x83, 0xec, 0x20, 0xc5, 0xf8, 0x57, 0xc0};
constexpr uint8_t JOIN_CODE[] = {0x41, 0x56, 0x56, 0x57, 0x55, 0x53, 0x48, 0x83, 0xec, 0x20, 0x48, 0x85, 0xd2};

const vise_host_api_v1 *g_host = nullptr;
uint64_t g_base = 0;  // 0 = not checked yet, or not our version of the game
bool g_off = false;   // checked, and it is not
uint64_t g_look = 0;  // when to check again
uint32_t g_looks = 0;

vise_str_view_t view(const char *s) { return {s, std::strlen(s)}; }

void log_line(vise_log_level_t level, const char *text)
{
    char line[600];
    std::snprintf(line, sizeof(line), "[lfr lamps] %s", text);
    g_host->log(g_host->ctx, level, view(line));
}

void answer(const char *word)
{
    char json[32];
    std::snprintf(json, sizeof(json), "\"%s\"", word);
    g_host->emit_event(g_host->ctx, view("lfr:lamps.answer"), view(json), VISE_EVENT_EMIT_DEFERRED | VISE_EVENT_EMIT_EXCLUDE_SELF);
}

bool region(uint64_t address, uint32_t bytes, MEMORY_BASIC_INFORMATION &m)
{
    if (address < 0x10000 || address + bytes < address ||
        VirtualQuery(reinterpret_cast<const void *>(address), &m, sizeof(m)) == 0 || m.State != MEM_COMMIT)
        return false;
    return address + bytes <= reinterpret_cast<uint64_t>(m.BaseAddress) + m.RegionSize;
}

// Reading through Windows instead of directly: a bad address gives false and never a crash, and it costs a fraction of
// asking about the page each time (that made the game stutter for 17 ms, seen in game 2026-12-24).
bool load(uint64_t address, void *to, uint32_t bytes)
{
    SIZE_T done = 0;
    return address >= 0x10000 && ReadProcessMemory(GetCurrentProcess(), reinterpret_cast<const void *>(address), to, bytes, &done) != 0 &&
           done == bytes;
}

bool code_is(uint32_t offset, const uint8_t *bytes, uint32_t n)
{
    MEMORY_BASIC_INFORMATION m{};
    return region(g_base + offset, n, m) && (m.Protect & PAGE_GUARD) == 0 &&
           (m.Protect & (PAGE_EXECUTE_READ | PAGE_EXECUTE_READWRITE | PAGE_EXECUTE_WRITECOPY)) != 0 &&
           std::memcmp(reinterpret_cast<const void *>(g_base + offset), bytes, n) == 0;
}

uint64_t native(uint64_t hash, Car car, uint32_t group, uint64_t on, uint32_t count)
{
    vise_native_ctx_v1 call{};
    call.size = sizeof(call);
    call.arg_count = count;
    call.args[0] = car.lo;
    call.args[1] = car.hi;
    call.args[2] = group;
    call.args[3] = on;
    return g_host->invoke_native(g_host->ctx, hash, &call) == VISE_OK ? call.returns[0] : 0;
}

struct Game {
    MEMORY_BASIC_INFORMATION page{}; // the last one asked about: a table's numbers lie together

    bool load(uint64_t address, void *to, uint32_t bytes) { return ::load(address, to, bytes); }
    bool store(uint64_t address, uint32_t value)
    {
        SIZE_T done = 0;
        return WriteProcessMemory(GetCurrentProcess(), reinterpret_cast<void *>(address), &value, 4, &done) != 0 && done == 4;
    }
    bool writable(uint64_t address, uint32_t bytes)
    {
        const uint64_t start = reinterpret_cast<uint64_t>(page.BaseAddress);
        if ((address < start || address + bytes > start + page.RegionSize) && !region(address, bytes, page))
            return false;
        return page.State == MEM_COMMIT && page.Protect == PAGE_READWRITE && page.Type == MEM_PRIVATE;
    }
    Car handle_of(uint64_t object)
    {
        alignas(16) Car out;
        reinterpret_cast<void (*)(uint64_t, Car *, uint32_t)>(g_base + HANDLE_OF_OBJECT)(object, &out, 2);
        return out;
    }
    bool exists(Car car) { return static_cast<uint32_t>(native(DOES_ENTITY_EXIST, car, 0, 0, 2)) != 0; }
    uint64_t lights(Car car)
    {
        if (!exists(car))
            return 0;
        alignas(16) const Car handle = car;
        const uint64_t entity = reinterpret_cast<uint64_t (*)(const Car *)>(g_base + ENTITY_OF_HANDLE)(&handle);
        uint32_t id = 0;
        if (entity == 0 || !load(entity + 0x9C, &id, 4))
            return 0;
        if ((id & 0x003E0000u) != 0x00040000u) // not a vehicle
            return 0;
        return reinterpret_cast<uint64_t (*)(uint32_t)>(g_base + LIGHTS_OF_ENTITY)(id);
    }
    bool group_on(Car car, uint32_t group) { return static_cast<uint32_t>(native(GET_LIGHTS_STATE, car, group, 0, 3)) != 0; }
    void set_group(Car car, uint32_t group, bool on) { native(SET_LIGHTS_STATE, car, group, on ? 1 : 0, 6); }
    void say(const char *text) { log_line(VISE_LOG_INFO, text); }
    void answer(const char *word) { ::answer(word); }
};

Game g_game;
lfr::Lamps<Game> g_lamps(g_game);
vise_handle_t g_tick{}, g_event{}, g_door_event{}, g_hook{};

// The game crashed once while people around a shot looked at each other (2026-12-24, reading 0x15 at 0x62569D). The
// function asks whether one person would join in with another. It takes the settings of the first one and reads them
// without looking whether there are any, and one of them had none. That one joins in with nobody now.
using MayJoin = bool (*)(const uint8_t *, const uint8_t *);
MayJoin g_may_join = nullptr;
std::atomic<uint32_t> g_saves{0};
uint32_t g_told = 0;

bool guard(const uint8_t *mind, const uint8_t *other)
{
    if (mind != nullptr && other != nullptr) {
        const uint64_t person = lfr::get<uint64_t>(mind, 8) & ~15ULL;
        if (person != 0) {
            const uint32_t id = lfr::get<uint32_t>(reinterpret_cast<const uint8_t *>(person), 0x9C);
            if (reinterpret_cast<const void *(*)(uint32_t)>(g_base + FLAGS_OF_PERSON)(id) == nullptr) {
                ++g_saves;
                return false;
            }
        }
    }
    return g_may_join(mind, other);
}

void VISE_CALL on_doors(void *, vise_str_view_t, vise_str_view_t)
{
    if (g_base == 0)
        return;
    const std::string json = "\"" + lfr::doors(g_game, g_base) + "\"";
    g_host->emit_event(g_host->ctx, view("lfr:doors.answer"), {json.data(), json.size()}, VISE_EVENT_EMIT_DEFERRED | VISE_EVENT_EMIT_EXCLUDE_SELF);
}

int digit(char c)
{
    return c >= '0' && c <= '9' ? c - '0' : c >= 'a' && c <= 'f' ? c - 'a' + 10 : -1;
}

bool has(const vise_host_api_v1 *host, const char *capability)
{
    int32_t present = 0;
    return host->query_capability(host->ctx, view(capability), &present) == VISE_OK && present != 0;
}

void put_guard()
{
    if (!has(g_host, "hooks") || g_host->register_hook == nullptr)
        return;
    vise_hook_desc_v1 d{};
    d.size = sizeof(d);
    d.target_rva = MAY_JOIN;
    d.detour = reinterpret_cast<void *>(&guard);
    d.original = reinterpret_cast<void **>(&g_may_join);
    d.expected = JOIN_CODE;
    d.expected_len = sizeof(JOIN_CODE);
    const vise_status_t st = g_host->register_hook(g_host->ctx, &d, &g_hook);
    log_line(st == VISE_OK ? VISE_LOG_INFO : VISE_LOG_WARN, st == VISE_OK ? "crash guard in place" : "no crash guard: VISE refused it");
}

// The plugin loads before the game is ready, so this is tried again for a while.
void look_at_game(uint64_t now)
{
    if (g_off || now < g_look)
        return;
    g_look = now + 1000;
    const char *why = nullptr;
    vise_target_image_info_v1 image{};
    image.size = sizeof(image);
    if (!has(g_host, "natives") || g_host->target_image(g_host->ctx, &image) != VISE_OK)
        why = "off: no game here";
    else if (image.coff_timestamp != GAME_STAMP) {
        why = "off: made for game version 1.0.2.1, this is another one";
        g_looks = 60;
    } else {
        g_base = image.base_address;
        if (code_is(ENTITY_OF_HANDLE, ENTITY_CODE, sizeof(ENTITY_CODE)) && code_is(LIGHTS_OF_ENTITY, LIGHTS_CODE, sizeof(LIGHTS_CODE)) &&
            code_is(LIST_LOOP, LOOP_CODE, sizeof(LOOP_CODE)) && code_is(LIST_LOOKUP, LOOKUP_CODE, sizeof(LOOKUP_CODE)) &&
            code_is(HANDLE_OF_OBJECT, HANDLE_CODE, sizeof(HANDLE_CODE)) && code_is(FLAGS_OF_PERSON, FLAGS_CODE, sizeof(FLAGS_CODE))) {
            put_guard();
            log_line(VISE_LOG_INFO, "ready");
            return answer("ready");
        }
        g_base = 0;
        why = "off: the game's code is not the expected one";
    }
    if (++g_looks >= 60) {
        g_off = true;
        log_line(VISE_LOG_WARN, why);
        answer("off");
    }
}

void VISE_CALL on_event(void *, vise_str_view_t, vise_str_view_t json)
{
    const auto is = [&](const char *s) { return json.len == std::strlen(s) && std::memcmp(json.data, s, json.len) == 0; };
    if (is("\"hello\""))
        return g_base != 0 ? answer("ready") : g_off ? answer("off") : void();
    // "S A HHHHHHHHHHHHHHHHHHHHHHHHHHHHHHHH" with its quotes
    if (g_base == 0 || json.len != 38 || json.data[0] != '"' || json.data[2] != ' ' || json.data[4] != ' ')
        return;
    const int side = json.data[1] - '0', alone = json.data[3] - '0';
    uint8_t bytes[16];
    for (int i = 0; i < 16; ++i) {
        const int a = digit(json.data[5 + 2 * i]), b = digit(json.data[6 + 2 * i]);
        if (a < 0 || b < 0)
            return;
        bytes[i] = static_cast<uint8_t>(a << 4 | b);
    }
    if (side < 0 || side > 3 || alone < 0 || alone > 1)
        return;
    Car car;
    std::memcpy(&car.lo, bytes, 8);
    std::memcpy(&car.hi, bytes + 8, 8);
    g_lamps.show(car, static_cast<lfr::Side>(side), alone == 1, GetTickCount64());
}

void VISE_CALL on_tick(void *, double)
{
    const uint64_t now = GetTickCount64();
    const uint32_t saves = g_saves;
    if (saves != g_told) {
        char line[96];
        std::snprintf(line, sizeof(line), "crash guard: somebody without settings, %u times now", saves);
        if (g_told == 0 || saves / 100 != g_told / 100)
            log_line(VISE_LOG_INFO, line);
        g_told = saves;
    }
    if (g_base != 0)
        g_lamps.tick(now);
    else
        look_at_game(now);
}

} // namespace

VISE_PLUGIN_ENTRY(const vise_host_api_v1 *host, vise_plugin_info_v1 *info)
{
    if (!vise_host_compatible(host))
        return VISE_ERR_ABI_MISMATCH;
    if (info == nullptr || !host->log || !host->register_tick || !host->query_capability || !host->invoke_native ||
        !host->target_image || !host->subscribe_event || !host->emit_event)
        return VISE_ERR_INVALID_ARG;
    if (g_host != nullptr)
        return VISE_ERR_ALREADY_REGISTERED;
    g_host = host;

    vise_status_t st = host->subscribe_event(host->ctx, view("lfr:lamps"), on_event, nullptr, &g_event);
    if (st == VISE_OK)
        st = host->subscribe_event(host->ctx, view("lfr:doors"), on_doors, nullptr, &g_door_event);
    if (st == VISE_OK) {
        st = host->register_tick(host->ctx, on_tick, nullptr, &g_tick);
        if (st != VISE_OK)
            host->unsubscribe_event(host->ctx, g_event);
    }
    if (st != VISE_OK) {
        g_host = nullptr;
        return st;
    }
    info->size = sizeof(*info);
    info->abi_major = VISE_ABI_MAJOR;
    info->abi_minor = VISE_ABI_MINOR;
    info->name = view("lfr-lamps");
    info->version = view(LFR_LAMPS_VERSION);
    info->author = view("realxero");
    log_line(VISE_LOG_INFO, "loaded, waiting for the game");
    return VISE_OK;
}

VISE_PLUGIN_SHUTDOWN(const vise_host_api_v1 *host)
{
    if (g_host == nullptr || host != g_host)
        return;
    if (g_base != 0)
        g_lamps.clear();
    host->unregister_tick(host->ctx, g_tick);
    host->unsubscribe_event(host->ctx, g_event);
    host->unsubscribe_event(host->ctx, g_door_event);
    if (vise_handle_valid(g_hook))
        host->unregister_hook(host->ctx, g_hook);
    g_hook = {};
    g_host = nullptr;
    g_base = 0;
    g_off = false;
    g_looks = 0;
    g_look = 0;
}
