#ifndef RUNNER_STORE_ACTIVATION_H_
#define RUNNER_STORE_ACTIVATION_H_

#include <charconv>
#include <cstdint>
#include <string>
#include <string_view>
#include <vector>

// Zero denotes an ordinary launch with no store import.
inline uint32_t ParseStoreAppId(std::string_view value) {
  if (value.empty()) return 0;
  uint32_t app_id = 0;
  const char* end = value.data() + value.size();
  const auto parsed = std::from_chars(value.data(), end, app_id);
  return parsed.ec == std::errc{} && parsed.ptr == end && app_id != 0 ? app_id
                                                                    : 0;
}

inline uint32_t StoreActivationAppId(std::string_view uri) {
  constexpr std::string_view prefix = "flsteamlua://import/";
  if (uri.substr(0, prefix.size()) != prefix) return 0;
  return ParseStoreAppId(uri.substr(prefix.size()));
}

inline uint32_t StoreActivationAppId(const std::vector<std::string>& arguments) {
  if (arguments.size() != 1) return 0;
  const std::string_view argument = arguments.front();
  constexpr std::string_view argument_prefix = "--store-import=";
  if (argument.substr(0, argument_prefix.size()) == argument_prefix) {
    return ParseStoreAppId(argument.substr(argument_prefix.size()));
  }
  return StoreActivationAppId(argument);
}

#endif  // RUNNER_STORE_ACTIVATION_H_
