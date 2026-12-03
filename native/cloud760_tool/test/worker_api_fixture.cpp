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
