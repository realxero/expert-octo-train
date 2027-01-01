// lfr_voice.exe: makes speech while you play. GPL-3.0, see NOTICE.md.
//
// The plugin next to it starts it and writes one request per line, this answers one line per piece of speech:
//     say <id> <voice> <pace in percent> <text>   ->   <id> <piece> <of how many> <file> <milliseconds>,  or  <id> failed
//     cancel <id>                                 ->   forget this queued or active line
//     drop                                        ->   forget all queued and active lines
// First of all it says "ready", optionally "assigned <digits>", or "off <why>" and ends. It also ends when its input closes.
//
//     lfr_voice --out <folder for the sounds> [--home <folder with words.txt and model>]
//
// The voices: s0 to s9 of Supertonic 3 (0 to 4 women, 5 to 9 men), k0 (woman) and k1 (man) of Kokoro, over the radio.
// pN requires a specific permitted civilian sample, kept separate from the ordinary sN and kN choices.
#include "sherpa_tts.h"
#include "sound.hpp"
#include "words.hpp"
#include "reference.hpp"

#include <atomic>
#include <condition_variable>
#include <deque>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <memory>
#include <mutex>
#include <thread>
#include <utility>

#ifdef _WIN32
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#else
#include <dlfcn.h>
#endif

namespace fs = std::filesystem;
using namespace lfr;

namespace {

constexpr int THREADS = 2; // the game needs the others
constexpr int STEPS = 8;   // of Supertonic: more sounds a little better and takes longer
constexpr uint64_t KEEP_BYTES = 150u << 20;
constexpr const char *VERSION = "2.0.4", *MAKE = "1"; // MAKE: count up when the same words come out differently

struct Library {
    SherpaGetVersion version = nullptr;
    SherpaCreate create = nullptr;
    SherpaDestroy destroy = nullptr;
    SherpaGenerate generate = nullptr;
    SherpaDestroyAudio destroy_audio = nullptr;

    bool open(const fs::path &folder)
    {
#ifdef _WIN32
        // its own onnxruntime.dll stands next to it: Windows has another one
        const HMODULE lib = LoadLibraryExW((folder / "sherpa-onnx-c-api.dll").c_str(), nullptr, LOAD_WITH_ALTERED_SEARCH_PATH);
        const auto get = [lib](const char *name) { return reinterpret_cast<void *>(GetProcAddress(lib, name)); };
#else
        void *lib = dlopen((folder / "libsherpa-onnx-c-api.so").c_str(), RTLD_NOW);
        const auto get = [lib](const char *name) { return dlsym(lib, name); };
#endif
        if (lib == nullptr)
            return false;
        version = reinterpret_cast<SherpaGetVersion>(get("SherpaOnnxGetVersionStr"));
        create = reinterpret_cast<SherpaCreate>(get("SherpaOnnxCreateOfflineTts"));
        destroy = reinterpret_cast<SherpaDestroy>(get("SherpaOnnxDestroyOfflineTts"));
        generate = reinterpret_cast<SherpaGenerate>(get("SherpaOnnxOfflineTtsGenerateWithConfig"));
        destroy_audio = reinterpret_cast<SherpaDestroyAudio>(get("SherpaOnnxDestroyOfflineTtsGeneratedAudio"));
        return version != nullptr && create != nullptr && destroy != nullptr && generate != nullptr && destroy_audio != nullptr &&
               std::string(version()) == VERSION;
    }
};

void tell(const std::string &line)
{
    std::cout << line << '\n' << std::flush;
}

template<class Backend = Library>
class Studio {
public:
    explicit Studio(fs::path out) : out_(std::move(out)) {}

    // nullptr when all is well. Paths are relative to the model folder: the library takes no other letters than ASCII.
    const char *open(const fs::path &home)
    {
        std::ifstream words(home / "words.txt", std::ios::binary);
        if (!words)
            return "words.txt is missing";
        words_.read(words);
        std::error_code ec;
        fs::create_directories(out_, ec);
        fs::current_path(home / "model", ec);
        if (ec)
            return "the voices are not downloaded, start get-voices.cmd";
        for (const char *f : {"supertonic/voice.bin", "supertonic/vector_estimator.onnx", "kokoro/model.onnx", "kokoro/voices.bin"})
            if (!fs::exists(f))
                return "the voices are not downloaded, start get-voices.cmd";
        if (!lib_.open(fs::current_path()))
            return "the speech library does not load";
        SherpaOnnxOfflineTtsConfig people{};
        people.model.num_threads = THREADS;
        people.model.provider = "cpu";
        people.model.supertonic = {"supertonic/duration_predictor.onnx", "supertonic/text_encoder.onnx", "supertonic/vector_estimator.onnx",
            "supertonic/vocoder.onnx", "supertonic/tts.json", "supertonic/unicode_indexer.bin", "supertonic/voice.bin"};
        people_ = lib_.create(&people);
        SherpaOnnxOfflineTtsConfig dispatch{};
        dispatch.model.num_threads = THREADS;
        dispatch.model.provider = "cpu";
        dispatch.model.kokoro.model = "kokoro/model.onnx";
        dispatch.model.kokoro.voices = "kokoro/voices.bin";
        dispatch.model.kokoro.tokens = "kokoro/tokens.txt";
        dispatch.model.kokoro.length_scale = 1;
        dispatch_ = lib_.create(&dispatch);
        if (people_ == nullptr || dispatch_ == nullptr)
            return "a voice model does not load";
        if (has_pocket(".")) {
            bool enabled = false;
            for (int i = 0; i < 10; ++i) {
                profiles_[i] = local_reference("reference", i);
                assigned_[i] = local_reference("reference", i, 'p');
                enabled = enabled || !profiles_[i].samples.empty() || !assigned_[i].samples.empty();
            }
            if (enabled) {
                // Additional CPU model, separate from both the radio and the officer.
                SherpaOnnxOfflineTtsConfig config{};
                config.model.provider = "cpu";
                config.model.num_threads = THREADS;
                config.model.pocket = {POCKET[0], POCKET[1], POCKET[2], POCKET[3], POCKET[4], POCKET[5], POCKET[6], 8};
                pocket_ = lib_.create(&config);
            }
        }
        clean();
        return nullptr;
    }

    ~Studio()
    {
        if (pocket_) lib_.destroy(pocket_);
        if (dispatch_) lib_.destroy(dispatch_);
        if (people_) lib_.destroy(people_);
    }

    void ready() const
    {
        tell("ready");
        if (!pocket_)
            return;
        std::string slots;
        for (int i = 0; i < 10; ++i)
            if (!assigned_[i].samples.empty())
                slots += std::to_string(i);
        if (!slots.empty())
            tell("assigned " + slots);
    }

    void say(const Ask &ask, std::atomic_bool &cancelled)
    {
        if (cancelled) return;
        if (ask.voice.size() != 2 || !digit(ask.voice[1]))
            return tell(ask.id + " failed");
        const bool radio = ask.voice[0] == 'k', assigned = ask.voice[0] == 'p';
        const int number = ask.voice[1] - '0';
        if (radio ? number >= 2 : (!assigned && ask.voice[0] != 's'))
            return tell(ask.id + " failed");
        const auto &profile = assigned ? assigned_[number] : profiles_[number];
        // Revoking a sample must also disable cached replies. A replacement needs a fresh start.
        const bool eligible = !radio && civilian_id(ask.id) && civilian_slot(number) && pocket_ && !profile.samples.empty();
        const auto current = [&] { return local_reference("reference", number, ask.voice[0]).samples == profile.samples; };
        if (assigned && !eligible)
            return tell(ask.id + " failed");
        const auto parts = pieces(ask.text);
        std::vector<std::string> pending;
        for (size_t i = 0; i < parts.size(); ++i) {
            if (cancelled) return;
            const bool first = i == 0, last = i + 1 == parts.size();
            const auto key = std::string(MAKE) + "|" + ask.voice + "|" + std::to_string(ask.pace) + "|" +
                             (radio && first ? "<" : "") + (radio && last ? ">" : "") + "|" + parts[i];
            const float pace = static_cast<float>(ask.pace) / 100;
            std::string name;
            uint32_t ms = 0;
            if (eligible && current()) {
                name = file_name(profile.key + key);
                ms = known(name);
                if (ms == 0)
                    ms = make(name, parts[i], false, number, pace, first, last, cancelled, &profile, ask.voice[0]);
                if (ms && !current())
                    ms = 0;
            }
            if (cancelled) return;
            if (ms == 0 && !assigned) {
                // Never save a fallback under a reference-voice key or reuse a previous profile.
                name = file_name(key);
                ms = known(name);
                if (ms == 0)
                    ms = make(name, parts[i], radio, number, pace, first, last, cancelled, nullptr);
            }
            if (cancelled) return;
            if (ms == 0)
                return tell(ask.id + " failed");
            std::string result = ask.id + " " + std::to_string(i + 1) + " " + std::to_string(parts.size()) + " " + name + " " + std::to_string(ms);
            // Older scripts use hex ids and keep the original five fields.
            if (!radio && ask.id.starts_with("face-")) {
                const auto spans = speech_marks(read_small(out_ / name, 4 * 1024 * 1024));
                if (!spans.empty() && result.size() + 1 + spans.size() <= 200)
                    result += " " + spans;
            }
            if (cancelled) return;
            // Never release a partial assigned line if a later piece cannot be generated.
            if (assigned)
                pending.push_back(std::move(result));
            else
                tell(result);
        }
        for (const auto &result : pending) {
            if (cancelled) return;
            tell(result);
        }
    }

private:
    uint32_t known(const std::string &name)
    {
        std::ifstream f(out_ / name, std::ios::binary);
        std::string head(WAV_HEAD, '\0');
        if (!f || !f.read(head.data(), static_cast<std::streamsize>(head.size())))
            return 0;
        std::error_code ec;
        const uint64_t size = fs::file_size(out_ / name, ec);
        const uint32_t ms = ec ? 0 : wav_ms(head, size);
        if (ms != 0) // so that clean() takes the ones nobody said for long
            fs::last_write_time(out_ / name, fs::file_time_type::clock::now(), ec);
        return ms;
    }

    // The sherpa-onnx progress callback returns zero to stop. Some
    // models return the audio already made. Never cache that partial file.
    static int32_t progress(const float *, int32_t, float, void *arg)
    {
        return static_cast<std::atomic_bool *>(arg)->load() ? 0 : 1;
    }

    uint32_t make(const std::string &name, const std::string &text, bool radio, int number, float pace, bool first, bool last,
                  std::atomic_bool &cancelled, const Reference *profile, char bank = 's')
    {
        SherpaOnnxGenerationConfig how{};
        how.sid = number;
        how.speed = pace;
        how.silence_scale = 0.2f;
        std::vector<int32_t> sounds;
        int32_t count = 0;
        if (radio) {
            sounds = codepoints(words_.sentence(text));
            if (!words_.unknown.empty())
                std::cerr << "not in words.txt: " << words_.unknown << '\n';
            count = static_cast<int32_t>(sounds.size());
            if (count == 0)
                return 0;
            how.phoneme_codepoints = sounds.data();
            how.phoneme_codepoints_lens = &count;
            how.phoneme_codepoints_num_sentences = 1;
        } else if (profile != nullptr) {
            how.sid = 0;
            how.speed = 1;
            how.reference_audio = profile->samples.data();
            how.reference_audio_len = static_cast<int32_t>(profile->samples.size());
            how.reference_sample_rate = REFERENCE_RATE;
            how.num_steps = 2;
            how.extra = "{\"max_reference_audio_len\":10.0,\"seed\":42}";
        } else {
            how.num_steps = STEPS;
            how.extra = "{\"lang\": \"en\"}";
        }
        if (cancelled) return 0;
        const SherpaOnnxGeneratedAudio *made = lib_.generate(radio ? dispatch_ : (profile ? pocket_ : people_),
                                                            radio ? "" : text.c_str(), &how, progress, &cancelled);
        if (made == nullptr)
            return 0;
        if (cancelled || !made->samples || made->n <= 0 || made->n > 48000 * 120 || made->sample_rate > 96000) {
            lib_.destroy_audio(made);
            return 0;
        }
        Sound a(made->samples, made->samples + made->n);
        const int rate = made->sample_rate;
        lib_.destroy_audio(made);
        if (rate < 8000 || !std::all_of(a.begin(), a.end(), [](float x) { return std::isfinite(x); }) || !trim(a, rate))
            return 0;
        if (radio)
            lfr::radio(a, rate, first, last);
        // A voice can be withdrawn or replaced while generation is in progress.
        if (cancelled || (profile && local_reference("reference", number, bank).samples != profile->samples))
            return 0;
        const std::string bytes = wav(a, rate);
        // under another name first: nobody plays half a file
        const fs::path part = out_ / "part.tmp";
        {
            std::ofstream f(part, std::ios::binary | std::ios::trunc);
            if (!f.write(bytes.data(), static_cast<std::streamsize>(bytes.size())))
                return 0;
        }
        std::error_code ec;
        fs::rename(part, out_ / name, ec);
        if (ec)
            return 0;
        written_ += bytes.size();
        if (written_ > KEEP_BYTES / 4)
            clean();
        return wav_ms(bytes.substr(0, WAV_HEAD), bytes.size());
    }

    // Deletes the oldest sounds beyond KEEP_BYTES. Only files with names that file_name() gives.
    void clean()
    {
        written_ = 0;
        struct File { fs::file_time_type at; uint64_t size; fs::path path; };
        std::vector<File> files;
        uint64_t sum = 0;
        std::error_code ec;
        for (fs::directory_iterator it(out_, ec), end; !ec && it != end; it.increment(ec)) {
            std::error_code e;
            if (!it->is_regular_file(e) || !our_file(it->path().filename().string()))
                continue;
            files.push_back({it->last_write_time(e), it->file_size(e), it->path()});
            sum += files.back().size;
        }
        std::sort(files.begin(), files.end(), [](const File &a, const File &b) { return a.at < b.at; });
        for (const File &f : files) {
            if (sum <= KEEP_BYTES)
                break;
            std::error_code e;
            if (fs::remove(f.path, e))
                sum -= f.size;
        }
    }

    fs::path out_;
    Backend lib_;
    Words words_;
    std::array<Reference, 10> profiles_, assigned_;
    const SherpaOnnxOfflineTts *people_ = nullptr, *dispatch_ = nullptr, *pocket_ = nullptr;
    uint64_t written_ = 0;
};

// Only the worker resets the signal, under the same lock that assigns
// the next line. A late cancel cannot spill into a different request.
class SpeechQueue {
public:
    void submit(std::string_view line)
    {
        const auto id = cancel_id(line);
        Ask request;
        if (line != "drop" && id.empty() && !parse_ask(line, request))
            return;
        const std::lock_guard guard(mutex_);
        if (line == "drop") {
            waiting_.clear();
            cancelled = true;
        } else if (!id.empty()) {
            if (id == active_)
                cancelled = true;
            std::erase_if(waiting_, [id](const Ask &a) { return a.id == id; });
        } else {
            waiting_.push_back(std::move(request));
            news_.notify_one();
        }
    }

    bool next(Ask &ask)
    {
        std::unique_lock hold(mutex_);
        active_.clear();
        news_.wait(hold, [&] { return closed_ || !waiting_.empty(); });
        if (waiting_.empty())
            return false;
        ask = std::move(waiting_.front());
        waiting_.pop_front();
        active_ = ask.id;
        cancelled = false;
        return true;
    }

    void close()
    {
        const std::lock_guard hold(mutex_);
        closed_ = true;
        news_.notify_one();
    }

    std::atomic_bool cancelled{false};

private:
    std::mutex mutex_;
    std::condition_variable news_;
    std::deque<Ask> waiting_;
    std::string active_;
    bool closed_ = false;
};

template<class Backend = Library>
int run(const fs::path &home, const fs::path &out)
{
    Studio<Backend> studio(fs::absolute(out));
    if (const char *why = studio.open(fs::absolute(home)); why != nullptr) {
        tell(std::string("off ") + why);
        return 1;
    }
    studio.ready();
    SpeechQueue queue;
    std::thread maker([&] {
        Ask request;
        while (queue.next(request))
            studio.say(request, queue.cancelled);
    });
    for (std::string line; std::getline(std::cin, line);) {
        if (!line.empty() && line.back() == '\r')
            line.pop_back();
        queue.submit(line);
    }
    queue.close();
    maker.join();
    return 0;
}

} // namespace

#ifndef LFR_VOICE_TEST
#ifdef _WIN32
int wmain(int argc, wchar_t **argv)
#else
int main(int argc, char **argv)
#endif
{
    fs::path home = fs::absolute(argv[0]).parent_path(), out;
    for (int i = 1; i + 1 < argc; i += 2) {
        const std::string what = fs::path(argv[i]).string();
        if (what == "--out")
            out = argv[i + 1];
        else if (what == "--home")
            home = argv[i + 1];
    }
    if (out.empty()) {
        std::cerr << "lfr_voice --out <folder> [--home <folder>], see helper.cpp\n";
        return 2;
    }
#ifdef _WIN32
    SetPriorityClass(GetCurrentProcess(), BELOW_NORMAL_PRIORITY_CLASS);
#endif
    return run(home, out);
}
#endif
