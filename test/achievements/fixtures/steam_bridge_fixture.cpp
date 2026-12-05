// Deterministic implementation of the public bridge ABI. It never loads Steam.
#include "steam_bridge.h"

#include <array>
#include <cstring>
#include <string>

namespace {
constexpr uint32_t kAppId = 0xf1234567u;
constexpr uint64_t kSteamId = 76561198012345678ull;
constexpr uint64_t kTicketCall = 0x0123456789abcdefull;
constexpr uint32_t kOriginalUnlockTime = 1700000000u;
constexpr uint32_t kNewUnlockTime = 1700000123u;
constexpr const wchar_t* kDirectoryName = L"Steam_测试_🚀";
constexpr const char* kFirstAchievement = u8"ach_初次🌟";
constexpr const char* kSecondAchievement = "ach_hidden";
constexpr const char* kIntegerStat = u8"score_计分";
constexpr const char* kFloatingStat = u8"ratio_倍率";
constexpr std::array<uint8_t, 6> kAppTicket{0x00, 0x41, 0x80, 0xff, 0x10, 0x00};
constexpr std::array<uint8_t, 8> kEncryptedTicket{
    0xde, 0xad, 0x00, 0xbe, 0xef, 0x80, 0xff, 0x00};

struct Values {
  std::array<uint8_t, 2> achieved{0, 1};
  std::array<uint32_t, 2> unlockTime{0, kOriginalUnlockTime};
  int32_t score = -123456789;
  float ratio = -3.25f;
};

struct Session {
  Values committed;
  Values staged;
  int statsPumps = 0;
  int storePumps = 0;
  int ticketPumps = 0;
  bool statsRequested = false;
  bool storeRequested = false;
  bool ticketRequested = false;
};

Session* current = nullptr;
std::string error;

int fail(const char* message) {
  error = message;
  return 0;
}

Session* get(void* raw) {
  if (raw == nullptr || raw != current) {
    fail("Fixture session is closed or invalid");
    return nullptr;
  }
  return current;
}

int achievementIndex(const char* id) {
  if (std::strcmp(id, kFirstAchievement) == 0) return 0;
  if (std::strcmp(id, kSecondAchievement) == 0) return 1;
  return -1;
}
}  // namespace

void* sb_open(const wchar_t* steam_path, uint32_t app_id) {
  if (app_id != kAppId) {
    fail("Fixture received an incorrect unsigned app id");
    return nullptr;
  }
  const std::wstring path = steam_path == nullptr ? L"" : steam_path;
  const auto separator = path.find_last_of(L"\\/");
  const auto directory = path.substr(separator == std::wstring::npos ? 0 : separator + 1);
  if (directory != kDirectoryName) {
    fail("Fixture received an incorrect UTF-16 Steam path");
    return nullptr;
  }
  if (current != nullptr) {
    fail("Fixture session is already open");
    return nullptr;
  }
  error.clear();
  current = new Session();
  return current;
}

void sb_close(void* session) {
  if (get(session) == nullptr) return;
  delete current;
  current = nullptr;
}

const char* sb_error(void*) { return error.c_str(); }

int sb_request_stats(void* session) {
  auto* state = get(session);
  if (state == nullptr) return 0;
  state->statsRequested = true;
  state->statsPumps = 2;
  state->staged = state->committed;
  return 1;
}

int sb_stats_ready(void* session) {
  auto* state = get(session);
  if (state == nullptr) return -1;
  return state->statsRequested && state->statsPumps == 0 ? 1 : 0;
}

void sb_pump(void* session) {
  auto* state = get(session);
  if (state == nullptr) return;
  if (state->statsPumps > 0) --state->statsPumps;
  if (state->ticketPumps > 0) --state->ticketPumps;
  if (state->storePumps > 0 && --state->storePumps == 0) {
    state->committed = state->staged;
  }
}

uint32_t sb_achievement_count(void* session) { return get(session) == nullptr ? 0u : 2u; }

const char* sb_achievement_name(void* session, uint32_t index) {
  if (get(session) == nullptr) return nullptr;
  switch (index) {
    case 0: return kFirstAchievement;
    case 1: return kSecondAchievement;
    default:
      fail("Fixture received an incorrect achievement index");
      return nullptr;
  }
}

const char* sb_achievement_attribute(void* session, const char* id, const char* key) {
  if (get(session) == nullptr) return nullptr;
  const auto index = achievementIndex(id);
  if (index < 0) {
    fail("Fixture received an unknown UTF-8 achievement name");
    return nullptr;
  }
  if (std::strcmp(key, "name") == 0) {
    return index == 0 ? u8"初次通关 ✓" : u8"隐藏成就";
  }
  if (std::strcmp(key, "desc") == 0) {
    return index == 0 ? u8"完成关卡 — café 🎮" : "Hidden fixture achievement";
  }
  if (std::strcmp(key, "hidden") == 0) return index == 1 ? "1" : "0";
  return "";
}

int sb_achievement_state(void* session, const char* id, uint8_t* achieved,
                         uint32_t* unlock_time) {
  auto* state = get(session);
  if (state == nullptr) return 0;
  const auto index = achievementIndex(id);
  if (index < 0) return fail("Fixture received an unknown achievement");
  *achieved = state->committed.achieved[index];
  *unlock_time = state->committed.unlockTime[index];
  return 1;
}

int sb_set_achievement(void* session, const char* id, int achieved) {
  auto* state = get(session);
  if (state == nullptr) return 0;
  const auto index = achievementIndex(id);
  if (index < 0 || (achieved != 0 && achieved != 1)) {
    return fail("Fixture received an invalid achievement change");
  }
  state->staged.achieved[index] = static_cast<uint8_t>(achieved);
  state->staged.unlockTime[index] = achieved == 0 ? 0u : kNewUnlockTime;
  return 1;
}

int sb_get_stat_int(void* session, const char* id, int32_t* value) {
  auto* state = get(session);
  if (state == nullptr) return 0;
  if (std::strcmp(id, kIntegerStat) != 0) return fail("Fixture received an unknown INT statistic");
  *value = state->committed.score;
  return 1;
}

int sb_get_stat_float(void* session, const char* id, float* value) {
  auto* state = get(session);
  if (state == nullptr) return 0;
  if (std::strcmp(id, kFloatingStat) != 0) return fail("Fixture received an unknown FLOAT statistic");
  *value = state->committed.ratio;
  return 1;
}

int sb_set_stat_int(void* session, const char* id, int32_t value) {
  auto* state = get(session);
  if (state == nullptr) return 0;
  if (std::strcmp(id, kIntegerStat) != 0) return fail("Fixture received an unknown INT statistic");
  state->staged.score = value;
  return 1;
}

int sb_set_stat_float(void* session, const char* id, float value) {
  auto* state = get(session);
  if (state == nullptr) return 0;
  if (std::strcmp(id, kFloatingStat) != 0) return fail("Fixture received an unknown FLOAT statistic");
  state->staged.ratio = value;
  return 1;
}

int sb_store_stats(void* session) {
  auto* state = get(session);
  if (state == nullptr) return 0;
  state->storeRequested = true;
  state->storePumps = 2;
  return 1;
}

int sb_store_result(void* session) {
  auto* state = get(session);
  if (state == nullptr) return -1;
  if (!state->storeRequested) return -1;
  return state->storePumps == 0 ? 1 : 0;
}

int sb_app_ticket(void* session, uint8_t* output, uint32_t capacity, uint64_t* steam_id) {
  if (get(session) == nullptr) return -1;
  if (capacity < kAppTicket.size()) {
    fail("Fixture app ticket output is too small");
    return -1;
  }
  std::memcpy(output, kAppTicket.data(), kAppTicket.size());
  if (steam_id != nullptr) *steam_id = kSteamId;
  return static_cast<int>(kAppTicket.size());
}

uint64_t sb_request_encrypted_ticket(void* session) {
  auto* state = get(session);
  if (state == nullptr) return 0;
  state->ticketRequested = true;
  state->ticketPumps = 2;
  return kTicketCall;
}

int sb_encrypted_ticket(void* session, uint64_t call, uint8_t* output, uint32_t capacity) {
  auto* state = get(session);
  if (state == nullptr) return -1;
  if (!state->ticketRequested || call != kTicketCall || capacity < kEncryptedTicket.size()) {
    fail("Fixture received an invalid 64-bit ticket call or output capacity");
    return -1;
  }
  if (state->ticketPumps != 0) return 0;
  std::memcpy(output, kEncryptedTicket.data(), kEncryptedTicket.size());
  return static_cast<int>(kEncryptedTicket.size());
}
