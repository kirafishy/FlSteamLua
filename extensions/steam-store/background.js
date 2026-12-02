const NATIVE_HOST = "com.flsteamlua.store";

chrome.runtime.onMessage.addListener((message, sender, sendResponse) => {
  const trustedStorePage =
    sender?.origin === "https://store.steampowered.com" ||
    sender?.url?.startsWith("https://store.steampowered.com/app/");
  if (
    !trustedStorePage ||
    !message ||
    message.type !== "import" ||
    !Number.isInteger(message.appId) ||
    message.appId < 1 ||
    message.appId > 0xffffffff
  ) {
    return false;
  }
  chrome.runtime.sendNativeMessage(
    NATIVE_HOST,
    { appId: message.appId },
    (response) => {
      if (chrome.runtime.lastError) {
        sendResponse({ ok: false, error: chrome.runtime.lastError.message });
        return;
      }
      sendResponse(response || { ok: false });
    },
  );
  return true;
});
