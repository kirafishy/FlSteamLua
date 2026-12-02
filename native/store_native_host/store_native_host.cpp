#include <windows.h>

#include <charconv>
#include <cstdint>
#include <cstdio>
#include <fcntl.h>
#include <limits>
#include <io.h>
#include <string>
#include <string_view>

namespace {

bool ReadExact(void* target, size_t size) {
  auto* bytes = static_cast<unsigned char*>(target);
  while (size != 0) {
    const size_t read = fread(bytes, 1, size, stdin);
    if (read == 0) return false;
    bytes += read;
    size -= read;
  }
  return true;
}

bool WriteExact(const void* source, size_t size) {
  return fwrite(source, 1, size, stdout) == size && fflush(stdout) == 0;
}

bool ParseAppId(std::string_view message, uint32_t* app_id) {
  size_t position = 0;
  const auto skip_whitespace = [&]() {
    while (position < message.size() &&
           (message[position] == ' ' || message[position] == '\t' ||
            message[position] == '\r' || message[position] == '\n')) {
      ++position;
    }
  };

  skip_whitespace();
  if (position == message.size() || message[position++] != '{') return false;
  skip_whitespace();
  constexpr std::string_view key = "\"appId\"";
  if (message.substr(position, key.size()) != key) return false;
  position += key.size();
  skip_whitespace();
  if (position == message.size() || message[position++] != ':') return false;
  skip_whitespace();

  const size_t value_start = position;
  while (position < message.size() && message[position] >= '0' &&
         message[position] <= '9') {
    ++position;
  }
  if (value_start == position ||
      (position - value_start > 1 && message[value_start] == '0')) {
    return false;
  }
  uint32_t value = 0;
  const char* begin = message.data() + value_start;
  const char* end = message.data() + position;
  const auto parsed = std::from_chars(begin, end, value);
  if (parsed.ec != std::errc{} || parsed.ptr != end || value == 0) return false;

  skip_whitespace();
  if (position == message.size() || message[position++] != '}') return false;
  skip_whitespace();
  if (position != message.size()) return false;
  *app_id = value;
  return true;
}

std::wstring ApplicationPath() {
  wchar_t buffer[32768] = {};
  const DWORD length = GetModuleFileNameW(nullptr, buffer, ARRAYSIZE(buffer));
  if (length == 0 || length >= ARRAYSIZE(buffer)) return {};
  std::wstring path(buffer, length);
  const size_t separator = path.find_last_of(L"\\/");
  if (separator == std::wstring::npos) return {};
  path.resize(separator + 1);
  path += L"fl_steam_lua.exe";
  return path;
}

bool StartApplication(uint32_t app_id) {
  const std::wstring application = ApplicationPath();
  if (application.empty()) return false;
  std::wstring command_line = L"\"" + application + L"\" --store-import=" +
                              std::to_wstring(app_id);
  std::wstring working_directory = application.substr(
      0, application.find_last_of(L"\\/"));
  STARTUPINFOW startup = {};
  startup.cb = sizeof(startup);
  PROCESS_INFORMATION process = {};
  const BOOL started = CreateProcessW(
      application.c_str(), command_line.data(), nullptr, nullptr, FALSE,
      DETACHED_PROCESS, nullptr, working_directory.c_str(),
      &startup, &process);
  if (!started) return false;
  CloseHandle(process.hThread);
  CloseHandle(process.hProcess);
  return true;
}

bool WriteResponse(bool ok) {
  const std::string response = ok ? "{\"ok\":true}" : "{\"ok\":false}";
  const uint32_t length = static_cast<uint32_t>(response.size());
  const unsigned char header[] = {
      static_cast<unsigned char>(length & 0xff),
      static_cast<unsigned char>((length >> 8) & 0xff),
      static_cast<unsigned char>((length >> 16) & 0xff),
      static_cast<unsigned char>((length >> 24) & 0xff),
  };
  return WriteExact(header, sizeof(header)) &&
         WriteExact(response.data(), response.size());
}

}  // namespace

int main() {
  _setmode(_fileno(stdin), _O_BINARY);
  _setmode(_fileno(stdout), _O_BINARY);
  unsigned char header[4]{};
  if (!ReadExact(header, sizeof(header))) {
    return 1;
  }
  const uint32_t length = static_cast<uint32_t>(header[0]) |
                          (static_cast<uint32_t>(header[1]) << 8) |
                          (static_cast<uint32_t>(header[2]) << 16) |
                          (static_cast<uint32_t>(header[3]) << 24);
  if (length == 0 || length > 1024 * 1024) return 1;
  std::string message(length, '\0');
  if (!ReadExact(message.data(), message.size())) {
    WriteResponse(false);
    return 1;
  }
  uint32_t app_id = 0;
  const bool parsed = ParseAppId(message, &app_id);
  const bool started = parsed && StartApplication(app_id);
  return WriteResponse(started) ? (started ? 0 : 1) : 1;
}
