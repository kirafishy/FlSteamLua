// Offline fixture: creates no Steam connection and performs no save operations.
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include "json.h"

#include <cstdio>
#include <cwchar>
#include <filesystem>
#include <fstream>
#include <string>

int wmain(int argc, wchar_t** argv) {
  if (argc == 7 && std::wcscmp(argv[1], L"--steam-path") == 0) {
    wchar_t mode[64]{};
    if (GetEnvironmentVariableW(L"FL_CLOUD760_HELPER_MODE", mode, 64)) {
      if (std::wcscmp(mode, L"exit-failure") == 0) return 23;
      if (std::wcscmp(mode, L"no-result") == 0) return 0;
      std::ofstream output(std::filesystem::path(argv[6]), std::ios::binary);
      if (std::wcscmp(mode, L"nul-result") == 0) {
        output.write("{}\0", 3);
      } else if (std::wcscmp(mode, L"bad-utf8") == 0) {
        output.put(static_cast<char>(0xff));
      } else {
        std::ifstream request(std::filesystem::path(argv[4]), std::ios::binary);
        const std::string bytes{std::istreambuf_iterator<char>(request), {}};
        const auto path = std::filesystem::path(argv[2]).u8string();
        output << "{\"ok\":false,\"accepted\":2,\"failed\":1,\"steam_path\":"
               << Json::Stringify(Json::String(std::string(path.begin(), path.end())))
               << ",\"request\":" << Json::Stringify(Json::String(bytes)) << "}";
        std::puts("Helper diagnostics must not contaminate its JSON result");
      }
      return output ? 0 : 3;
    }
  }
  wchar_t path[32768];
  DWORD length = GetEnvironmentVariableW(
      L"FL_CLOUD760_HELPER_PID_FILE", path,
      static_cast<DWORD>(sizeof(path) / sizeof(path[0])));
  if (!length) {
    length = GetEnvironmentVariableW(
        L"CLOUDREDIRECT_CONFIG_DIR", path,
        static_cast<DWORD>(sizeof(path) / sizeof(path[0])));
    if (!length || length >= sizeof(path) / sizeof(path[0])) return 2;
    const std::wstring trace = std::wstring(path) + L"\\started.pid";
    if (trace.size() >= sizeof(path) / sizeof(path[0])) return 2;
    wcscpy_s(path, trace.c_str());
  }
  if (!length || length >= sizeof(path) / sizeof(path[0])) return 2;
  FILE* output = nullptr;
  if (_wfopen_s(&output, path, L"wb") || !output) return 3;
  const int written = std::fprintf(output, "%lu", GetCurrentProcessId());
  const int closed = std::fclose(output);
  if (written <= 0 || closed != 0) return 4;
  if (argc == 9 && std::wcscmp(argv[1], L"--cli") == 0 &&
      std::wcscmp(argv[4], L"sync-remote-app") == 0 &&
      std::wcscmp(argv[2], L"fixture-hold") != 0) {
    if (_wfopen_s(&output, argv[3], L"wb") || !output) return 5;
    const bool valid = std::wcscmp(argv[2], L"fixture-valid") == 0;
    const char* result = valid
        ? "{\"success\":true,\"drained\":true,\"local_cn\":2,\"local_file_count\":1,\"had_newer\":true}"
        : "{\"success\":true,\"drained\":true,\"local_cn\":\"2\",\"local_file_count\":1,\"had_newer\":true}";
    const int count = std::fputs(result, output);
    return std::fclose(output) == 0 && count >= 0 ? 0 : 6;
  }
  Sleep(INFINITE);
  return 0;
}
