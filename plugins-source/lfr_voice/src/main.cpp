// lfr_voice.asi: starts the helper that makes speech (helper.cpp) and carries the words between it and the script. It touches
// nothing of the game. GPL-3.0, see NOTICE.md.
//
// The script sends the VISE event "lfr:voice":  "start"  "stop"  "drop"  "cancel <id>" or  "say <id> <voice> <pace in percent> <text>"
// and gets "lfr:voice.answer":  "ready", optional "assigned <digits>", "off <why>", or an answer to "say".
//
// Next to this file:  lfr_voice/lfr_voice.exe, words.txt and model/ (get-voices.cmd). The sounds go to scripts/lfr/voices/made.
#include "wire.hpp"

#include <vise.h>

#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>

#include <atomic>
#include <cstdio>
#include <cstring>
#include <filesystem>
#include <mutex>
#include <thread>
#include <utility>
#include <vector>

namespace {

constexpr const char *ASK = "lfr:voice", *ANSWER = "lfr:voice.answer";
constexpr int MAX_STARTS = 3; // a helper that keeps ending is left alone

const vise_host_api_v1 *g_host = nullptr;
vise_handle_t g_tick{}, g_event{};

vise_str_view_t view(const char *s) { return {s, std::strlen(s)}; }

void log_line(vise_log_level_t level, const std::string &text)
{
    const std::string line = "[lfr voice] " + text;
    g_host->log(g_host->ctx, level, {line.data(), line.size()});
}
void answer(const std::string &line)
{
    const std::string json = "\"" + line + "\"";
    g_host->emit_event(g_host->ctx, view(ANSWER), {json.data(), json.size()}, VISE_EVENT_EMIT_DEFERRED | VISE_EVENT_EMIT_EXCLUDE_SELF);
}

// The folder "plugins" this file is in. VISE may have loaded a copy from a folder below it.
std::filesystem::path plugins_folder()
{
    HMODULE self = nullptr;
    wchar_t name[2048];
    if (!GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
            reinterpret_cast<const wchar_t *>(&plugins_folder), &self))
        return {};
    const DWORD n = GetModuleFileNameW(self, name, 2048);
    if (n == 0 || n >= 2048)
        return {};
    std::filesystem::path at = std::filesystem::path(name).parent_path();
    for (int i = 0; i < 3 && !at.empty(); ++i, at = at.parent_path()) {
        std::error_code ec;
        if (std::filesystem::exists(at / "lfr_voice" / "lfr_voice.exe", ec))
            return at;
    }
    return {};
}

// Startup takes ownership of several Windows handles. On any failed
// intermediate step, release just the resources allocated by that attempt.
struct LocalHandle {
    HANDLE value = nullptr;
    LocalHandle() = default;
    LocalHandle(const LocalHandle &) = delete;
    LocalHandle &operator=(const LocalHandle &) = delete;
    ~LocalHandle()
    {
        if (value && value != INVALID_HANDLE_VALUE)
            CloseHandle(value);
    }
    HANDLE release() { return std::exchange(value, nullptr); }
};

class Helper {
public:
    // Windows takes up to 0.1 s to start a program, and the game stood still for it (88 ms in Nate's log of 2026-12-30). So a
    // thread of its own does it, and the ticks ask started() how it went. nullptr: it is on its way.
    const char *start()
    {
        if (runs() || starting())
            return nullptr;
        if (starts_ >= MAX_STARTS)
            return "it ended three times, see vise.log";
        launched_ = false;
        try {
            launcher_ = std::thread([this] {
                try {
                    why_ = launch();
                } catch (...) {
                    why_ = "lfr_voice.exe could not be started";
                }
                launched_ = true;
            });
        } catch (...) {
            return "no thread to start lfr_voice.exe";
        }
        return nullptr;
    }

    bool starting() const { return launcher_.joinable(); }

    // Once, when the start is over: true, and why it failed or nullptr.
    bool started(const char *&why)
    {
        if (!starting() || !launched_)
            return false;
        launcher_.join();
        why = why_;
        return true;
    }

    void stop()
    {
        if (starting()) // right after the start: what it made has to be complete before it can be taken back
            launcher_.join();
        if (process_ == nullptr)
            return;
        CloseHandle(write_);
        CloseHandle(job_); // ends it at once, which closes its side of the pipe
        if (reader_.joinable())
            reader_.join();
        CloseHandle(read_);
        CloseHandle(process_);
        process_ = write_ = read_ = job_ = nullptr;
        ready = false;
        assigned.clear();
        lines_.clear();
    }

    void send(const std::string &line)
    {
        // The helper reads all the time, so the pipe never fills up while it is well.
        const std::string all = line + "\n";
        DWORD n = 0;
        if (process_ != nullptr)
            WriteFile(write_, all.data(), static_cast<DWORD>(all.size()), &n, nullptr);
    }

    std::vector<std::string> heard()
    {
        const std::lock_guard hold(lock_);
        return std::exchange(lines_, {});
    }
    bool runs() const { return !starting() && process_ != nullptr; }
    // It closed its side of the pipe, and all it said is in heard(). The process alone can be gone before its last words are read.
    bool ended() const { return process_ != nullptr && silent_; }
    void forgive() { starts_ = 0; }

    bool ready = false;
    std::string assigned; // capabilities only, no sample paths or actor information

private:
    // On the launcher's thread. Until it is joined nobody else touches what this sets.
    const char *launch()
    {
        const auto plugins = plugins_folder();
        if (plugins.empty())
            return "lfr_voice.exe is missing";
        const auto home = plugins / "lfr_voice", out = plugins.parent_path() / "scripts" / "lfr" / "voices" / "made";
        const auto executable = home / "lfr_voice.exe";
        std::wstring line = L"\"" + executable.wstring() + L"\" --out \"" + out.wstring() + L"\"";
        SECURITY_ATTRIBUTES pass{sizeof(pass), nullptr, TRUE};
        LocalHandle its_in, write_pipe, read_pipe, its_out, nowhere, job;
        if (!CreatePipe(&its_in.value, &write_pipe.value, &pass, 1 << 16) ||
            !CreatePipe(&read_pipe.value, &its_out.value, &pass, 1 << 16) ||
            !SetHandleInformation(write_pipe.value, HANDLE_FLAG_INHERIT, 0) ||
            !SetHandleInformation(read_pipe.value, HANDLE_FLAG_INHERIT, 0))
            return "no pipe";
        nowhere.value = CreateFileW(L"NUL", GENERIC_WRITE, FILE_SHARE_WRITE, &pass, OPEN_EXISTING, 0, nullptr);
        if (nowhere.value == INVALID_HANDLE_VALUE)
            return "no error stream";

        // The reader depends on the job closing the child end of the pipe.
        // Never run a model unless Windows can end this helper on shutdown.
        job.value = CreateJobObjectW(nullptr, nullptr);
        JOBOBJECT_EXTENDED_LIMIT_INFORMATION limit{};
        limit.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
        if (!job.value || !SetInformationJobObject(job.value, JobObjectExtendedLimitInformation, &limit, sizeof(limit)))
            return "cannot manage the voice helper";

        // Pass only the three standard handles to the helper.
        HANDLE given[] = {its_in.value, its_out.value, nowhere.value};
        SIZE_T size = 0;
        InitializeProcThreadAttributeList(nullptr, 1, 0, &size);
        std::vector<char> room(size);
        STARTUPINFOEXW si{};
        si.StartupInfo.cb = sizeof(si);
        si.StartupInfo.dwFlags = STARTF_USESTDHANDLES;
        si.StartupInfo.hStdInput = its_in.value;
        si.StartupInfo.hStdOutput = its_out.value;
        si.StartupInfo.hStdError = nowhere.value;
        si.lpAttributeList = reinterpret_cast<LPPROC_THREAD_ATTRIBUTE_LIST>(room.data());
        if (!size || !InitializeProcThreadAttributeList(si.lpAttributeList, 1, 0, &size))
            return "cannot prepare the voice helper";
        PROCESS_INFORMATION pi{};
        const bool ok = UpdateProcThreadAttribute(si.lpAttributeList, 0, PROC_THREAD_ATTRIBUTE_HANDLE_LIST, given, sizeof(given), nullptr, nullptr) &&
            CreateProcessW(executable.c_str(), line.data(), nullptr, nullptr, TRUE,
                CREATE_NO_WINDOW | CREATE_SUSPENDED | BELOW_NORMAL_PRIORITY_CLASS | EXTENDED_STARTUPINFO_PRESENT, nullptr, home.c_str(),
                &si.StartupInfo, &pi);
        DeleteProcThreadAttributeList(si.lpAttributeList);
        ++starts_;
        if (!ok)
            return "lfr_voice.exe does not start";
        if (!AssignProcessToJobObject(job.value, pi.hProcess) || ResumeThread(pi.hThread) == static_cast<DWORD>(-1)) {
            // Only the new, still suspended child belongs to this startup attempt.
            TerminateProcess(pi.hProcess, 1);
            CloseHandle(pi.hThread);
            CloseHandle(pi.hProcess);
            return "cannot start the managed voice helper";
        }
        CloseHandle(pi.hThread);
        process_ = pi.hProcess;
        job_ = job.release();
        write_ = write_pipe.release();
        read_ = read_pipe.release();
        silent_ = false;
        reader_ = std::thread([this] { listen(); });
        return nullptr;
    }

    void listen()
    {
        std::string line;
        char some[512];
        for (DWORD n = 0; ReadFile(read_, some, sizeof(some), &n, nullptr) && n > 0;) {
            for (DWORD i = 0; i < n; ++i) {
                if (some[i] != '\n') {
                    if (some[i] != '\r' && line.size() < 1000)
                        line += some[i];
                    continue;
                }
                const std::lock_guard hold(lock_);
                if (lines_.size() < 1000)
                    lines_.push_back(line);
                line.clear();
            }
        }
        silent_ = true;
    }

    HANDLE process_ = nullptr, write_ = nullptr, read_ = nullptr, job_ = nullptr;
    int starts_ = 0;
    std::thread launcher_;
    std::atomic<bool> launched_{false}, silent_{false};
    const char *why_ = nullptr;
    std::thread reader_;
    std::mutex lock_;
    std::vector<std::string> lines_;
};

Helper g_helper;

void off(const std::string &why)
{
    g_helper.stop();
    log_line(VISE_LOG_WARN, "off: " + why);
    answer("off " + why);
}

void VISE_CALL on_event(void *, vise_str_view_t, vise_str_view_t json)
{
    if (json.data == nullptr)
        return;
    const std::string line = lfr::text_of({json.data, json.len});
    if (line == "start") {
        if (g_helper.runs()) {
            if (g_helper.ready) {
                answer("ready");
                if (!g_helper.assigned.empty())
                    answer(g_helper.assigned);
            }
            return;
        }
        if (const char *why = g_helper.start(); why != nullptr)
            off(why);
    } else if (line == "stop") {
        g_helper.stop();
        g_helper.forgive();
    } else if (g_helper.ready && (line == "drop" || !lfr::cancel_id(line).empty() || line.starts_with("say "))) {
        g_helper.send(line);
    }
}

void VISE_CALL on_tick(void *, double)
{
    if (const char *why = nullptr; g_helper.started(why)) {
        if (why != nullptr)
            return off(why);
        log_line(VISE_LOG_INFO, "the helper starts");
    }
    if (!g_helper.runs())
        return;
    const bool ended = g_helper.ended(); // asked first, so that its last words are not lost
    for (const std::string &line : g_helper.heard()) {
        if (!lfr::plain_line(line))
            continue;
        if (line.starts_with("off "))
            return off(line.substr(4));
        if (line == "ready") {
            g_helper.ready = true;
            g_helper.assigned.clear();
            log_line(VISE_LOG_INFO, "ready to speak");
        } else if (line.starts_with("assigned ")) {
            // Only a sorted list of civilian slot digits is a capability.
            // In particular "assigned failed" is not an advertisement.
            if (!g_helper.ready || !lfr::assigned_slots(std::string_view(line).substr(9)))
                continue;
            g_helper.assigned = line;
        }
        answer(line);
    }
    if (ended)
        off("the helper ended");
}

} // namespace

VISE_PLUGIN_ENTRY(const vise_host_api_v1 *host, vise_plugin_info_v1 *info)
{
    if (!vise_host_compatible(host))
        return VISE_ERR_ABI_MISMATCH;
    if (info == nullptr || !host->log || !host->register_tick || !host->subscribe_event || !host->emit_event)
        return VISE_ERR_INVALID_ARG;
    if (g_host != nullptr)
        return VISE_ERR_ALREADY_REGISTERED;
    g_host = host;
    vise_status_t st = host->subscribe_event(host->ctx, view(ASK), on_event, nullptr, &g_event);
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
    info->name = view("lfr-voice");
    info->version = view(LFR_VOICE_VERSION);
    info->author = view("realxero");
    log_line(VISE_LOG_INFO, "loaded");
    return VISE_OK;
}

VISE_PLUGIN_SHUTDOWN(const vise_host_api_v1 *host)
{
    if (g_host == nullptr || host != g_host)
        return;
    host->unregister_tick(host->ctx, g_tick);
    host->unsubscribe_event(host->ctx, g_event);
    g_helper.stop();
    g_host = nullptr;
}
