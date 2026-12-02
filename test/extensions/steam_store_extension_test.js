const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const vm = require("node:vm");

const extensionDirectory = path.resolve(
  __dirname,
  "../../extensions/steam-store",
);
const readExtensionFile = (name) =>
  fs.readFileSync(path.join(extensionDirectory, name), "utf8");

function runStoreScript(pathname, nativeResponse) {
  const elements = [];
  const afterCalls = [];
  const beforeCalls = [];
  const messages = [];
  const localizationKeys = [];
  const purchase = {
    before(element) {
      beforeCalls.push(element);
    },
  };
  const document = {
    getElementById(id) {
      return id === "game_area_purchase" ? purchase : null;
    },
    createElement(tagName) {
      const element = {
        tagName,
        style: {},
        children: [],
        listeners: {},
        hidden: false,
        textContent: "",
        append(child) {
          this.children.push(child);
        },
        addEventListener(name, listener) {
          this.listeners[name] = listener;
        },
        after(sibling) {
          afterCalls.push({ element: this, sibling });
        },
        setAttribute(name, value) {
          this.attributes ??= {};
          this.attributes[name] = value;
        },
      };
      elements.push(element);
      return element;
    },
    querySelector() {
      return null;
    },
  };
  const chrome = {
    i18n: {
      getMessage(key) {
        localizationKeys.push(key);
        return key === "nativeHostUnavailable"
          ? "Could not start FlSteamLua. Check the extension and native host installation."
          : key;
      },
    },
    runtime: {
      lastError: null,
      sendMessage(message, callback) {
        messages.push(message);
        callback(nativeResponse);
      },
    },
  };
  const warnings = [];
  vm.runInNewContext(readExtensionFile("store.js"), {
    chrome,
    document,
    location: { pathname },
    console: { warn: (...args) => warnings.push(args) },
  });
  return {
    elements,
    afterCalls,
    beforeCalls,
    messages,
    localizationKeys,
    warnings,
    purchase,
  };
}

function runBackgroundScript() {
  let listener;
  const nativeCalls = [];
  const chrome = {
    runtime: {
      lastError: null,
      onMessage: {
        addListener(callback) {
          listener = callback;
        },
      },
      sendNativeMessage(host, message, callback) {
        nativeCalls.push({ host, message });
        callback({ ok: true });
      },
    },
  };
  vm.runInNewContext(readExtensionFile("background.js"), { chrome });
  return { listener, nativeCalls, chrome };
}

test("manifest enables an MV3 service worker and Native Messaging", () => {
  const manifest = JSON.parse(readExtensionFile("manifest.json"));
  assert.equal(manifest.manifest_version, 3);
  assert.deepEqual(manifest.permissions, ["nativeMessaging"]);
  assert.equal(manifest.background.service_worker, "background.js");
});

test("Steam store click cancels navigation and forwards the uint32 AppID", () => {
  const { elements, afterCalls, beforeCalls, messages, purchase } = runStoreScript(
    "/app/4294967295/sample-game/",
    { ok: true },
  );
  const link = elements.find((element) => element.tagName === "a");
  const status = elements.find((element) => element.attributes?.role === "status");

  assert.ok(link);
  assert.equal(link.href, "#");
  assert.doesNotMatch(link.href, /^flsteamlua:/i);
  assert.equal(beforeCalls.length, 1);
  assert.equal(beforeCalls[0], link);
  assert.equal(afterCalls.length, 1);
  assert.equal(afterCalls[0].element, link);
  assert.equal(afterCalls[0].sibling, status);

  let prevented = false;
  let stopped = false;
  link.listeners.click({
    preventDefault() {
      prevented = true;
    },
    stopPropagation() {
      stopped = true;
    },
  });

  assert.equal(prevented, true);
  assert.equal(stopped, true);
  assert.equal(JSON.stringify(messages), '[{"type":"import","appId":4294967295}]');
  assert.equal(status.hidden, true);
  assert.equal(status.textContent, "");
});

test("Steam store click presents a localized error when the native host fails", () => {
  const { elements, localizationKeys } = runStoreScript(
    "/app/620/portal-2/",
    { ok: false },
  );
  const link = elements.find((element) => element.tagName === "a");
  const status = elements.find((element) => element.attributes?.role === "status");

  link.listeners.click({ preventDefault() {}, stopPropagation() {} });

  assert.equal(status.hidden, false);
  assert.match(status.textContent, /Could not start FlSteamLua/);
  assert.ok(localizationKeys.includes("nativeHostUnavailable"));

  for (const locale of ["en", "zh_CN"]) {
    const messages = JSON.parse(
      readExtensionFile(`_locales/${locale}/messages.json`),
    );
    assert.ok(messages.nativeHostUnavailable.message.length > 0);
  }
});

test("service worker rejects foreign senders and invalid AppIDs", () => {
  const { listener, nativeCalls } = runBackgroundScript();
  const sendResponse = () => {};

  assert.equal(
    listener({ type: "import", appId: 620 }, { origin: "https://example.com" }, sendResponse),
    false,
  );
  assert.equal(
    listener({ type: "import", appId: 0 }, { origin: "https://store.steampowered.com" }, sendResponse),
    false,
  );
  assert.equal(
    listener({ type: "import", appId: 4294967296 }, { origin: "https://store.steampowered.com" }, sendResponse),
    false,
  );
  assert.deepEqual(nativeCalls, []);
});

test("service worker sends only the validated AppID to the native host", () => {
  const { listener, nativeCalls } = runBackgroundScript();
  let response;
  const keepChannelOpen = listener(
    { type: "import", appId: 4294967295 },
    { origin: "https://store.steampowered.com", url: "https://store.steampowered.com/app/4294967295/" },
    (value) => {
      response = value;
    },
  );

  assert.equal(keepChannelOpen, true);
  assert.equal(
    JSON.stringify(nativeCalls),
    '[{"host":"com.flsteamlua.store","message":{"appId":4294967295}}]',
  );
  assert.equal(JSON.stringify(response), '{"ok":true}');
});
