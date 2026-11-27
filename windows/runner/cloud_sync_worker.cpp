// Isolates CloudRedirect's pinned DLL and Steam IPC from Flutter.
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <tlhelp32.h>

#include <cstdint>
#include <cstdio>
#include <cstring>
#include <cwchar>
#include <filesystem>
#include <fcntl.h>
#include <io.h>
#include <string>
#include <vector>

namespace {

constexpr uint32_t kMaxRequestBytes = 4 * 1024 * 1024;
constexpr uint32_t kMaxResultBytes = 64 * 1024 * 1024;
constexpr int32_t kPending = 0;
constexpr int32_t kReady = 1;
constexpr int32_t kBufferTooSmall = -4;

using CliMain = int (*)(int, char**);
using ApiVersion = uint32_t (*)();
using Start760 = int32_t (*)(const char*, const char*, const char*, uint32_t,
                            uint64_t*);
using Poll760 = int32_t (*)(uint64_t, char*, uint32_t, uint32_t*);
using Release760 = bool (*)(uint64_t);

// -1 means process enumeration failed, 0 stopped, 1 running.
int SteamState() {
  HANDLE snapshot = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
  if (snapshot == INVALID_HANDLE_VALUE) return -1;
  PROCESSENTRY32W entry{};
  entry.dwSize = sizeof(entry);
  int state = 0;
  if (Process32FirstW(snapshot, &entry)) {
    do {
      if (_wcsicmp(entry.szExeFile, L"steam.exe") == 0) {
        state = 1;
        break;
      }
    } while (Process32NextW(snapshot, &entry));
  } else {
    state = -1;
  }
  CloseHandle(snapshot);
  return state;
}

std::string Utf8(const wchar_t* text) {
  const int count = WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, text, -1,
                                       nullptr, 0, nullptr, nullptr);
  if (count <= 0) return {};
  std::string value(static_cast<size_t>(count), '\0');
  WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, text, -1, value.data(), count,
                      nullptr, nullptr);
  value.pop_back();
  return value;
}

bool Absolute(const wchar_t* path) {
  return std::filesystem::path(path).is_absolute();
}

bool WriteResult(const wchar_t* path, const std::string& value) {
  HANDLE output = CreateFileW(path, GENERIC_WRITE, FILE_SHARE_READ, nullptr,
                              CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (output == INVALID_HANDLE_VALUE) return false;
  const DWORD length = static_cast<DWORD>(value.size());
  DWORD written = 0;
  const bool ok = WriteFile(output, value.data(), length, &written, nullptr) &&
                  written == length && FlushFileBuffers(output);
  CloseHandle(output);
  return ok;
}

int Fail(const wchar_t* path, const char* code, int exitCode) {
  std::fprintf(stderr, "cloud_sync_worker: %s\n", code);
  const std::string json = std::string("{\"ok\":false,\"error\":\"") +
                           code + "\"}";
  return WriteResult(path, json) ? exitCode : 5;
}

bool ReadRequest(const wchar_t* path, std::string& value) {
  HANDLE input = CreateFileW(path, GENERIC_READ,
                             FILE_SHARE_READ | FILE_SHARE_DELETE, nullptr,
                             OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (input == INVALID_HANDLE_VALUE) return false;
  LARGE_INTEGER size{};
  bool ok = GetFileSizeEx(input, &size) && size.QuadPart > 0 &&
            size.QuadPart <= kMaxRequestBytes;
  if (ok) {
    value.resize(static_cast<size_t>(size.QuadPart));
    DWORD read = 0;
    ok = ReadFile(input, value.data(), static_cast<DWORD>(value.size()), &read,
                   nullptr) && read == value.size();
  }
  CloseHandle(input);
  return ok;
}

HMODULE LoadPlugin(const wchar_t* path) {
  SetDefaultDllDirectories(LOAD_LIBRARY_SEARCH_DEFAULT_DIRS);
  return LoadLibraryExW(path, nullptr, LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR |
                                        LOAD_LIBRARY_SEARCH_DEFAULT_DIRS);
}

struct Capabilities {
  uint32_t version = 0;
  CliMain cli = nullptr;
  Start760 start = nullptr;
  Poll760 poll = nullptr;
  Release760 release = nullptr;

  bool Supports760() const {
    return version == 2 && start && poll && release;
  }
};

Capabilities Inspect(HMODULE module) {
  Capabilities capabilities;
  const auto version = reinterpret_cast<ApiVersion>(
      GetProcAddress(module, "CR_Steam760GetApiVersion"));
  capabilities.cli = reinterpret_cast<CliMain>(
      GetProcAddress(module, "CloudRedirect_CliMain"));
  capabilities.start = reinterpret_cast<Start760>(
      GetProcAddress(module, "CR_Steam760Start"));
  capabilities.poll = reinterpret_cast<Poll760>(
      GetProcAddress(module, "CR_Steam760Poll"));
  capabilities.release = reinterpret_cast<Release760>(
      GetProcAddress(module, "CR_Steam760Release"));
  if (version) capabilities.version = version();
  return capabilities;
}

int Probe(const wchar_t* library, const wchar_t* resultFile) {
  if (!Absolute(library) || !Absolute(resultFile)) return 2;
  const auto module = LoadPlugin(library);
  if (!module) return Fail(resultFile, "plugin_load_failed", 3);
  const auto capabilities = Inspect(module);
  const std::string result =
      "{\"ok\":true,\"api_version\":" +
      std::to_string(capabilities.version) + ",\"steam760\":" +
      (capabilities.Supports760() ? "true" : "false") + ",\"cli\":" +
      (capabilities.cli ? "true" : "false") + "}";
  // CloudRedirect pins itself on load; process exit releases the module.
  return WriteResult(resultFile, result) ? 0 : 5;
}

struct Operation {
  const Capabilities& capabilities;
  uint64_t id = 0;
  ~Operation() {
    if (id) capabilities.release(id);
  }
};

int Manage760(wchar_t** argv) {
  const wchar_t* library = argv[2];
  const wchar_t* steamPath = argv[3];
  const wchar_t* helperPath = argv[4];
  const wchar_t* requestFile = argv[5];
  const wchar_t* resultFile = argv[6];
  if (!Absolute(library) || !Absolute(steamPath) || !Absolute(helperPath) ||
      !Absolute(requestFile) || !Absolute(resultFile) ||
      _wcsicmp(requestFile, resultFile) == 0) return 2;

  std::string request;
  if (!ReadRequest(requestFile, request))
    return Fail(resultFile, "invalid_request_file", 2);
  const int steamState = SteamState();
  if (steamState != 1)
    return Fail(resultFile, steamState < 0 ? "steam_process_query_failed" :
                                              "steam_not_running", 6);
  const auto module = LoadPlugin(library);
  if (!module) return Fail(resultFile, "plugin_load_failed", 3);
  const auto capabilities = Inspect(module);
  if (!capabilities.Supports760())
    return Fail(resultFile, "steam760_unsupported", 4);

  Operation operation{capabilities};
  const std::string steam = Utf8(steamPath);
  const std::string helper = Utf8(helperPath);
  const auto started = capabilities.start(
      steam.c_str(), helper.c_str(), request.data(),
      static_cast<uint32_t>(request.size()), &operation.id);
  if (started != kPending || !operation.id)
    return Fail(resultFile, "steam760_start_failed", 7);

  std::vector<char> buffer;
  const ULONGLONG deadline = GetTickCount64() + 125000;
  while (GetTickCount64() < deadline) {
    uint32_t required = 0;
    const auto status = capabilities.poll(
        operation.id, buffer.empty() ? nullptr : buffer.data(),
        static_cast<uint32_t>(buffer.size()), &required);
    if (status == kBufferTooSmall) {
      if (!required || required > kMaxResultBytes)
        return Fail(resultFile, "steam760_invalid_result_size", 8);
      buffer.resize(required);
      continue;
    }
    if (status == kReady) {
      if (!required || required > buffer.size() ||
          buffer[required - 1] != '\0' ||
          std::memchr(buffer.data(), '\0', required - 1))
        return Fail(resultFile, "steam760_invalid_result", 8);
      return WriteResult(resultFile,
                         std::string(buffer.data(), required - 1)) ? 0 : 5;
    }
    if (status != kPending)
      return Fail(resultFile, "steam760_poll_failed", 8);
    Sleep(50);
  }
  return Fail(resultFile, "steam760_timeout", 9);
}

int Sync(int argc, wchar_t** argv) {
  if (argc != 6 || SteamState() != 0) return 2;
  for (int i : {3, 4}) {
    wchar_t* end = nullptr;
    const unsigned long long value = _wcstoui64(argv[i], &end, 10);
    if (end == argv[i] || *end != L'\0' || value == 0 ||
        value > 0xffffffffULL) return 2;
  }
  if (!Absolute(argv[1])) return 2;
  const auto module = LoadPlugin(argv[1]);
  if (!module) return 3;
  const auto run = reinterpret_cast<CliMain>(
      GetProcAddress(module, "CloudRedirect_CliMain"));
  if (!run) return 4;
  std::vector<std::string> args{"cloud_sync_worker", "--cli", "sync-remote-app",
                              Utf8(argv[2]), Utf8(argv[3]), Utf8(argv[4]),
                              Utf8(argv[5])};
  std::vector<char*> pointers;
  for (auto& value : args) pointers.push_back(value.data());
  return run(static_cast<int>(pointers.size()), pointers.data());
}

bool ReadOnlyCommand(const wchar_t* command) {
  for (const wchar_t* name : {L"auth-status", L"list-remote-apps",
                             L"list-remote-app-ids", L"list-remote-app-files",
                             L"list-blobs", L"download-blob", L"list-all-stats",
                             L"scan-all"}) {
    if (std::wcscmp(command, name) == 0) return true;
  }
  return false;
}

bool ProviderSessionCommand(const wchar_t* command) {
  // The selected provider validates its own session requirements. File access
  // through this generic bridge can require Steam to be running.
  return std::wcscmp(command, L"provider-info") == 0 ||
         std::wcscmp(command, L"provider-files") == 0;
}

int RunCli(int argc, wchar_t** argv) {
  const wchar_t* library = argv[2];
  const wchar_t* resultFile = argv[3];
  if (!Absolute(library) || !Absolute(resultFile)) return 2;
  if (!ReadOnlyCommand(argv[4]) && !ProviderSessionCommand(argv[4]) &&
      SteamState() != 0)
    return Fail(resultFile, "steam_must_be_closed", 6);
  const auto module = LoadPlugin(library);
  if (!module) return Fail(resultFile, "plugin_load_failed", 3);
  const auto run = reinterpret_cast<CliMain>(
      GetProcAddress(module, "CloudRedirect_CliMain"));
  if (!run) return Fail(resultFile, "plugin_cli_unavailable", 4);

  // Redirect the process's OS stdout and CRT stdout before entering the DLL.
  // Native CLI commands own this stream: one JSON object or migrate JSONL.
  // stderr remains the diagnostics channel consumed by Flutter.
  HANDLE output = CreateFileW(resultFile, GENERIC_WRITE, FILE_SHARE_READ, nullptr,
                              CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (output == INVALID_HANDLE_VALUE) return 5;
  const int descriptor = _open_osfhandle(reinterpret_cast<intptr_t>(output),
                                        _O_WRONLY | _O_BINARY);
  if (descriptor == -1) {
    CloseHandle(output);
    return 5;
  }
  if (!SetStdHandle(STD_OUTPUT_HANDLE, output) ||
      _dup2(descriptor, _fileno(stdout)) != 0) {
    _close(descriptor);
    return 5;
  }
  _close(descriptor);
  // _dup2 owns a duplicate handle; retain it as the process standard handle.
  SetStdHandle(STD_OUTPUT_HANDLE,
                reinterpret_cast<HANDLE>(_get_osfhandle(_fileno(stdout))));
  std::vector<std::string> args{"cloud_sync_worker", "--cli"};
  for (int index = 4; index < argc; ++index) args.push_back(Utf8(argv[index]));
  std::vector<char*> pointers;
  for (auto& value : args) pointers.push_back(value.data());
  const int status = run(static_cast<int>(pointers.size()), pointers.data());
  std::fflush(stdout);
  return status;
}

}  // namespace

int wmain(int argc, wchar_t** argv) {
  SetErrorMode(SEM_FAILCRITICALERRORS | SEM_NOGPFAULTERRORBOX |
               SEM_NOOPENFILEERRORBOX);
  if (argc == 4 && std::wcscmp(argv[1], L"--probe") == 0)
    return Probe(argv[2], argv[3]);
  if (argc == 7 && std::wcscmp(argv[1], L"--steam760") == 0)
    return Manage760(argv);
  if (argc >= 5 && std::wcscmp(argv[1], L"--cli") == 0)
    return RunCli(argc, argv);
  return Sync(argc, argv);
}
