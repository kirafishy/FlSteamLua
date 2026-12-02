#include "../../../windows/runner/store_activation.h"

#include <cstdio>
#include <cstdlib>
#include <string>
#include <vector>

void Expect(bool condition, const char* message) {
  if (!condition) {
    fprintf(stderr, "FAIL: %s\n", message);
    std::exit(1);
  }
}

int main() {
  Expect(ParseStoreAppId("4459990") == 4459990, "decimal AppID");
  Expect(ParseStoreAppId("0") == 0, "zero AppID rejected");
  Expect(ParseStoreAppId("01") == 1, "leading zero remains numeric");
  Expect(ParseStoreAppId("4294967296") == 0, "uint32 overflow rejected");
  Expect(StoreActivationAppId("flsteamlua://import/5282710") == 5282710,
         "URI AppID");
  Expect(StoreActivationAppId("flsteamlua://import/0") == 0,
         "zero URI AppID rejected");
  Expect(StoreActivationAppId("flsteamlua://import/4459990/extra") == 0,
         "URI suffix rejected");
  Expect(StoreActivationAppId(std::vector<std::string>{
             "--store-import=4459990"}) == 4459990,
         "equals CLI form");
  Expect(StoreActivationAppId(std::vector<std::string>{
             "flsteamlua://import/620"}) == 620,
         "URI CLI form");
  Expect(StoreActivationAppId(std::vector<std::string>{
             "--store-import", "620"}) == 0,
         "split CLI form rejected");
  return 0;
}
