(() => {
  const match = /^\/app\/([1-9]\d{0,9})(?:\/[^/]+)?\/?$/.exec(location.pathname);
  if (!match || Number(match[1]) > 0xffffffff || document.getElementById("flsteamlua-import")) return;

  const link = document.createElement("a");
  link.id = "flsteamlua-import";
  link.className = "btnv6_blue_hoverfade btn_medium";
  link.href = "#";
  const label = document.createElement("span");
  label.textContent = chrome.i18n.getMessage("addToFlSteamLua");
  link.append(label);
  const status = document.createElement("span");
  status.hidden = true;
  status.setAttribute("role", "status");
  status.style.cssText = "display:block;margin:4px 0 8px;color:#c33";
  link.addEventListener("click", (event) => {
    event.preventDefault();
    event.stopPropagation();
    chrome.runtime.sendMessage(
      { type: "import", appId: Number(match[1]) },
      (response) => {
        if (chrome.runtime.lastError || !response?.ok) {
          status.textContent = chrome.i18n.getMessage("nativeHostUnavailable");
          status.hidden = false;
          console.warn("FlSteamLua native host unavailable", chrome.runtime.lastError?.message || response?.error);
        } else {
          status.textContent = "";
          status.hidden = true;
        }
      },
    );
  });
  const purchase = document.getElementById("game_area_purchase");
  if (purchase) {
    link.style.marginBottom = "8px";
    purchase.before(link);
    link.after(status);
  } else {
    const container = document.querySelector(".apphub_OtherSiteInfo");
    container?.prepend(status);
    container?.prepend(link, " ");
  }
})();
