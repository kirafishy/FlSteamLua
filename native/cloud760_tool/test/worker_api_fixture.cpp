// Offline DLL fixture for the process boundary used by Flutter.
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include "json.h"

#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>

#define EXPORT extern "C" __declspec(dllexport)

EXPORT int CloudRedirect_CliMain(int argc, char** argv) {
  if (argc < 3) return 2;
  std::fputs("CLI diagnostics remain on stderr\n", stderr);
  if (std::strcmp(argv[2], "migrate") == 0) {
    std::puts("{\"event\":\"progress\",\"copied\":1}");
    std::puts("{\"event\":\"complete\",\"success\":true}");
    return 0;
  }
  const std::string value = "{\"success\":true,\"command\":" +
      Json::Stringify(Json::String(argv[2])) + ",\"argument\":" +
      Json::Stringify(Json::String(argc > 3 ? argv[3] : "")) + "}";
  std::puts(value.c_str());
  return 0;
}

BOOL WINAPI DllMain(HINSTANCE, DWORD reason, LPVOID) {
  if (reason == DLL_PROCESS_ATTACH) {
    HMODULE pinned = nullptr;
    GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_PIN |
                       GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS,
                       reinterpret_cast<LPCWSTR>(&CloudRedirect_CliMain), &pinned);
  }
  return TRUE;
}

#if defined(FIXTURE_incomplete) || defined(FIXTURE_complete)
EXPORT uint32_t CR_Steam760GetApiVersion() { return 2; }
#endif

#if defined(FIXTURE_incomplete) || defined(FIXTURE_complete)
std::string result;
int polls = 0;
EXPORT int32_t CR_Steam760Start(const char* steamPath, const char* helperPath,
                               const char* request, uint32_t length,
                               uint64_t* operation) {
  *operation = 42;
  polls = 0;
  std::puts("Steam diagnostic on stdout must not contaminate the result file");
  result = "{\"ok\":false,\"app_id\":760,\"accepted\":2,\"failed\":1,"
           "\"steam_path\":" + Json::Stringify(Json::String(steamPath)) +
           ",\"helper_path\":" + Json::Stringify(Json::String(helperPath)) +
           ",\"request\":" +
           Json::Stringify(Json::String(std::string(request, length))) + "}";
  return 0;
}
EXPORT int32_t CR_Steam760Poll(uint64_t operation, char* buffer,
                              uint32_t capacity, uint32_t* required) {
  if (operation != 42) return -2;
  if (polls++ == 0) {
    *required = 0;
    return 0;
  }
  *required = static_cast<uint32_t>(result.size() + 1);
  if (capacity < *required) return -4;
  std::memcpy(buffer, result.c_str(), *required);
  return 1;
}
#endif

#if defined(FIXTURE_complete)
EXPORT bool CR_Steam760Release(uint64_t operation) {
  const DWORD length = GetEnvironmentVariableW(L"FL_CLOUD760_RELEASE_TRACE", nullptr, 0);
  if (length) {
    std::wstring trace(length, L'\0');
    GetEnvironmentVariableW(L"FL_CLOUD760_RELEASE_TRACE", trace.data(), length);
    HANDLE file = CreateFileW(trace.c_str(), GENERIC_WRITE, FILE_SHARE_READ, nullptr,
                              CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (file != INVALID_HANDLE_VALUE) {
      DWORD written = 0;
      WriteFile(file, "released", 8, &written, nullptr);
      CloseHandle(file);
    }
  }
  return operation == 42;
}
#endif
