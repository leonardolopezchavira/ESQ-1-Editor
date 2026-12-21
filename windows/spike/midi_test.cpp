// ESQ-1 Editor for Windows, phase 1 spike: MIDI test.
//
// Checks the three things the Windows port depends on, against a real ESQ-1:
//   1. Short SysEx round trip: Current Program Request (09) -> Single Program Dump (01).
//   2. Long SysEx in: All Program Request (0A) -> All Program Dump (02), 40 programs.
//   3. Port sharing: the same ESQ-1 input and output opened a second time.
//   4. (optional) Long SysEx out: the bank just read is sent back unchanged and read again.
//
// Everything read-only unless test 4 is confirmed. Results go to the console and to
// esq1-midi-test-report.txt in the current folder.
//
// Usage: esq1-midi-test [--in N] [--out N] [--channel C] [--yes-write-back]

#include "RtMidi.h"

#include <chrono>
#include <condition_variable>
#include <cstdio>
#include <cctype>
#include <cstring>
#include <deque>
#include <fstream>
#include <iostream>
#include <memory>
#include <mutex>
#include <sstream>
#include <string>
#include <thread>
#include <vector>

#ifdef _WIN32
#include <windows.h>
#endif

using Bytes = std::vector<unsigned char>;
using Clock = std::chrono::steady_clock;

static std::ostringstream report;

static void say(const std::string& line)
{
    std::cout << line << std::endl;
    report << line << "\n";
}

static std::string hexPrefix(const Bytes& b, size_t n = 8)
{
    std::string s;
    char buf[4];
    for (size_t i = 0; i < b.size() && i < n; ++i) { std::snprintf(buf, sizeof buf, "%02X ", b[i]); s += buf; }
    if (b.size() > n) s += "...";
    return s;
}

// ---------------------------------------------------------------- ESQ-1 protocol

namespace esq {
constexpr int programSize = 102;
constexpr int bankPrograms = 40;
constexpr size_t singleDumpSize = 5 + programSize * 2 + 1;               // 210
constexpr size_t bankDumpSize = 5 + bankPrograms * programSize * 2 + 1;  // 8166

Bytes message(unsigned char code, int channel)
{
    return { 0xF0, 0x0F, 0x02, static_cast<unsigned char>((channel - 1) & 0x0F), code, 0xF7 };
}

bool isESQ(const Bytes& m, unsigned char code)
{
    return m.size() >= 6 && m[0] == 0xF0 && m[1] == 0x0F && m[2] == 0x02 && m[4] == code && m.back() == 0xF7;
}

Bytes denybblize(const Bytes& m)
{
    Bytes out;
    for (size_t i = 5; i + 1 < m.size() - 1; i += 2)
        out.push_back(static_cast<unsigned char>((m[i] & 0x0F) | ((m[i + 1] & 0x0F) << 4)));
    return out;
}

std::string name(const Bytes& data, size_t program)
{
    std::string s;
    for (size_t i = 0; i < 6; ++i) {
        size_t at = program * programSize + i;
        unsigned char c = at < data.size() ? data[at] : ' ';
        s += (c >= 32 && c <= 126) ? static_cast<char>(c) : ' ';
    }
    return s;
}
} // namespace esq

// ---------------------------------------------------------------- MIDI input queue

struct Inbox {
    std::mutex lock;
    std::condition_variable wake;
    std::deque<Bytes> messages;

    static void callback(double, std::vector<unsigned char>* msg, void* user)
    {
        auto* self = static_cast<Inbox*>(user);
        if (msg == nullptr || msg->empty() || (*msg)[0] != 0xF0) return;  // only SysEx matters here
        std::lock_guard<std::mutex> g(self->lock);
        self->messages.push_back(*msg);
        self->wake.notify_all();
    }

    void clear()
    {
        std::lock_guard<std::mutex> g(lock);
        messages.clear();
    }

    // Wait for an ESQ-1 message with this code. Other SysEx is skipped.
    bool waitFor(unsigned char code, double seconds, Bytes& out)
    {
        auto until = Clock::now() + std::chrono::milliseconds(static_cast<int>(seconds * 1000));
        std::unique_lock<std::mutex> g(lock);
        for (;;) {
            while (!messages.empty()) {
                Bytes m = std::move(messages.front());
                messages.pop_front();
                if (esq::isESQ(m, code)) { out = std::move(m); return true; }
                say("  (skipped other SysEx: " + std::to_string(m.size()) + " bytes, " + hexPrefix(m) + ")");
            }
            if (wake.wait_until(g, until) == std::cv_status::timeout && messages.empty()) return false;
        }
    }
};

// ---------------------------------------------------------------- helpers

static std::string windowsVersion()
{
#ifdef _WIN32
    using RtlGetVersionFn = LONG(WINAPI*)(PRTL_OSVERSIONINFOW);
    if (HMODULE ntdll = GetModuleHandleW(L"ntdll.dll")) {
        if (auto fn = reinterpret_cast<RtlGetVersionFn>(GetProcAddress(ntdll, "RtlGetVersion"))) {
            RTL_OSVERSIONINFOW v {};
            v.dwOSVersionInfoSize = sizeof v;
            if (fn(&v) == 0) {
                std::string label = v.dwBuildNumber >= 22000 ? "Windows 11" : "Windows 10 or older";
                return label + " (build " + std::to_string(v.dwBuildNumber) + ")";
            }
        }
    }
    return "Windows (version unknown)";
#elif defined(__APPLE__)
    return "macOS (development check, not Windows)";
#else
    return "not Windows";
#endif
}

static bool contains(std::string hay, std::string needle)
{
    for (auto& c : hay) c = static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
    for (auto& c : needle) c = static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
    return hay.find(needle) != std::string::npos;
}

static int askNumber(const std::string& prompt, int fallback)
{
    std::cout << prompt << " [" << fallback << "]: " << std::flush;
    std::string line;
    if (!std::getline(std::cin, line) || line.empty()) return fallback;
    try { return std::stoi(line); } catch (...) { return fallback; }
}

static bool askYes(const std::string& prompt)
{
    std::cout << prompt << " [y/N]: " << std::flush;
    std::string line;
    if (!std::getline(std::cin, line)) return false;
    return !line.empty() && (line[0] == 'y' || line[0] == 'Y');
}

// Pick the port whose name mentions the ESQ-1 or a typical interface; else ask.
static int choosePort(RtMidi& midi, const char* kind, int given)
{
    unsigned n = midi.getPortCount();
    say(std::string("MIDI ") + kind + " ports: " + std::to_string(n));
    int guess = -1;
    for (unsigned i = 0; i < n; ++i) {
        std::string nm = midi.getPortName(i);
        say("  " + std::to_string(i) + ": " + nm);
        if (guess < 0 && contains(nm, "esq")) guess = static_cast<int>(i);
    }
    if (n == 0) return -1;
    if (given >= 0) return given < static_cast<int>(n) ? given : -1;
    if (guess < 0) guess = 0;
    return askNumber(std::string("Number of the ") + kind + " port connected to the ESQ-1", guess);
}

// ---------------------------------------------------------------- main

int main(int argc, char** argv)
{
    int inIndex = -1, outIndex = -1, channel = -1;
    bool writeBack = false;
    for (int i = 1; i < argc; ++i) {
        std::string a = argv[i];
        auto next = [&](int& v) { if (i + 1 < argc) v = std::atoi(argv[++i]); };
        if (a == "--in") next(inIndex);
        else if (a == "--out") next(outIndex);
        else if (a == "--channel") next(channel);
        else if (a == "--yes-write-back") writeBack = true;
    }

    say("ESQ-1 Editor for Windows: MIDI test 0.1");
    say("System: " + windowsVersion());
    say(std::string("RtMidi: ") + RtMidi::getVersion());

    int failures = 0;
    try {
        Inbox inbox;
        RtMidiIn in;
        RtMidiOut out;
        in.setBufferSize(16384, 4);  // room for an 8166-byte bank dump in one buffer
        in.ignoreTypes(false, true, true);  // receive SysEx; ignore clock and active sensing

        int inPort = choosePort(in, "input", inIndex);
        int outPort = choosePort(out, "output", outIndex);
        if (inPort < 0 || outPort < 0) {
            say("RESULT: no usable MIDI ports. Connect the MIDI interface and run again.");
            return 2;
        }
        if (channel < 1) channel = askNumber("ESQ-1 MIDI channel (MIDI page, MIDI CHANNEL)", 1);
        channel = channel < 1 ? 1 : (channel > 16 ? 16 : channel);

        in.setCallback(&Inbox::callback, &inbox);
        in.openPort(static_cast<unsigned>(inPort), "ESQ-1 test in");
        out.openPort(static_cast<unsigned>(outPort), "ESQ-1 test out");
        say("Using input " + std::to_string(inPort) + " (" + in.getPortName(inPort) + "), output " +
            std::to_string(outPort) + " (" + out.getPortName(outPort) + "), channel " + std::to_string(channel));
        say("");

        // 1. short round trip
        say("TEST 1: current program (short SysEx round trip)");
        inbox.clear();
        Bytes req = esq::message(0x09, channel);
        out.sendMessage(&req);
        Bytes single;
        auto t0 = Clock::now();
        if (inbox.waitFor(0x01, 5, single)) {
            double ms = std::chrono::duration<double, std::milli>(Clock::now() - t0).count();
            bool sizeOK = single.size() == esq::singleDumpSize;
            say("  received " + std::to_string(single.size()) + " bytes in " + std::to_string(static_cast<int>(ms)) +
                " ms, program \"" + esq::name(esq::denybblize(single), 0) + "\"");
            say(sizeOK ? "  PASS" : "  FAIL: expected " + std::to_string(esq::singleDumpSize) + " bytes");
            if (!sizeOK) ++failures;
        } else {
            say("  FAIL: no reply in 5 s. On the ESQ-1, MIDI page: set SYSX to ENABLE, check the channel and both cables.");
            ++failures;
        }
        say("");

        // 2. long SysEx in
        say("TEST 2: all 40 programs (long SysEx in, " + std::to_string(esq::bankDumpSize) + " bytes)");
        inbox.clear();
        req = esq::message(0x0A, channel);
        out.sendMessage(&req);
        Bytes bank;
        t0 = Clock::now();
        if (inbox.waitFor(0x02, 20, bank)) {
            double s = std::chrono::duration<double>(Clock::now() - t0).count();
            bool sizeOK = bank.size() == esq::bankDumpSize;
            Bytes data = esq::denybblize(bank);
            say("  received " + std::to_string(bank.size()) + " bytes in " + std::to_string(s).substr(0, 4) + " s");
            std::string names;
            for (int p = 0; p < esq::bankPrograms; ++p) {
                names += esq::name(data, static_cast<size_t>(p)) + (p % 10 == 9 ? "\n" : " | ");
                if (p % 10 == 9) { say("  " + names.substr(0, names.size() - 1)); names.clear(); }
            }
            say(sizeOK ? "  PASS" : "  FAIL: expected " + std::to_string(esq::bankDumpSize) + " bytes (dump split or cut short)");
            if (!sizeOK) { ++failures; bank.clear(); }
        } else {
            say("  FAIL: no complete bank in 20 s.");
            ++failures;
        }
        say("");

        // 3. port sharing
        say("TEST 3: port sharing (opening the same ports a second time)");
        bool shareIn = false, shareOut = false;
        try { RtMidiIn in2; in2.openPort(static_cast<unsigned>(inPort), "ESQ-1 test in 2"); shareIn = in2.isPortOpen(); }
        catch (const RtMidiError& e) { say("  second input open failed: " + e.getMessage()); }
        try { RtMidiOut out2; out2.openPort(static_cast<unsigned>(outPort), "ESQ-1 test out 2"); shareOut = out2.isPortOpen(); }
        catch (const RtMidiError& e) { say("  second output open failed: " + e.getMessage()); }
        say(std::string("  input shared: ") + (shareIn ? "yes" : "no") + ", output shared: " + (shareOut ? "yes" : "no"));
        say(shareIn && shareOut ? "  PASS" : "  FAIL: ports are single-client. Windows MIDI Services is not active on this PC.");
        if (!(shareIn && shareOut)) ++failures;
        say("  Run this test again while Ableton Live is open with the ESQ-1 ports enabled in Live's MIDI settings.");
        say("");

        // 4. long SysEx out (optional, writes the same bank back)
        if (!bank.empty()) {
            say("TEST 4: long SysEx out (send the bank back unchanged, then read it again)");
            bool go = writeBack || askYes("  This rewrites the ESQ-1's 40 internal programs with the identical data just read. Run it?");
            if (go) {
                out.sendMessage(&bank);
                // 8166 bytes at 3125 bytes/s takes about 2.6 s on the cable; let the ESQ-1 store them.
                std::this_thread::sleep_for(std::chrono::seconds(5));
                inbox.clear();
                req = esq::message(0x0A, channel);
                out.sendMessage(&req);
                Bytes again;
                if (inbox.waitFor(0x02, 20, again)) {
                    bool same = again == bank;
                    say(same ? "  PASS: the bank read back is identical"
                             : "  FAIL: the bank read back differs (" + std::to_string(again.size()) + " bytes)");
                    if (!same) ++failures;
                } else {
                    say("  FAIL: no bank came back after the write. On the ESQ-1, check that MEMORY PROTECT is off.");
                    ++failures;
                }
            } else {
                say("  skipped");
            }
            say("");
        }
    } catch (const RtMidiError& e) {
        say("ERROR: " + e.getMessage());
        ++failures;
    }

    say(failures == 0 ? "RESULT: all tests passed" : "RESULT: " + std::to_string(failures) + " test(s) failed");
    std::ofstream("esq1-midi-test-report.txt") << report.str();
    std::cout << "\nReport saved to esq1-midi-test-report.txt. Press Enter to close." << std::flush;
    std::string dummy;
    std::getline(std::cin, dummy);
    return failures == 0 ? 0 : 1;
}
