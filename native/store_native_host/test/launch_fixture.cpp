#include <windows.h>

#include <string>

int wmain(int argc, wchar_t** argv) {
  if (argc != 2) return 2;
  wchar_t marker[MAX_PATH]{};
  const DWORD length = GetEnvironmentVariableW(
      L"FLSTEAMLUA_NATIVE_HOST_TEST_MARKER", marker, ARRAYSIZE(marker));
  if (length == 0 || length >= ARRAYSIZE(marker)) return 3;

  HANDLE file = CreateFileW(marker, GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS,
                            FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) return 4;
  const DWORD bytes = static_cast<DWORD>(std::char_traits<wchar_t>::length(argv[1]) *
                                         sizeof(wchar_t));
  DWORD written = 0;
  const BOOL saved = WriteFile(file, argv[1], bytes, &written, nullptr);
  CloseHandle(file);
  return saved && written == bytes ? 0 : 5;
}
