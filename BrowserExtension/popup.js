const extensionAPI = globalThis.browser ?? chrome;
const $ = (id) => document.getElementById(id);
let tab, origin, native, configuration, page = { enabled: false, pageUnderlines: true }, pending;
let connectionState = "connecting", connectionDetail = "Connecting to the TextWarden app on this Mac…";
const locale = globalThis.textWardenLocale;
const t = (key, ...args) => locale.text(key, ...args);
function applyLanguage(code) {
  if (code) locale.select(code);
  document.documentElement.lang = locale.language;
  document.documentElement.dir = locale.direction;
  for (const element of document.querySelectorAll("[data-label]")) element.textContent = t(element.dataset.label);
  for (const element of document.querySelectorAll("[data-aria]")) element.setAttribute("aria-label", t(element.dataset.aria));
  for (const element of document.querySelectorAll("[data-title]")) element.title = t(element.dataset.title);
}
applyLanguage(globalThis.localStorage?.getItem("displayLanguage"));
const session = crypto.randomUUID();

function render() {
  const supported = Boolean(origin), connected = Boolean(configuration);
  if (!supported) $("site").textContent = t("Unavailable on this page");
  const pageEnabled = configuration?.pageEnabled ?? page.enabled;
  $("enabled").disabled = !supported || !connected || configuration?.siteEnabled === false;
  $("enabled").checked = pageEnabled;
  $("underlines").disabled = !supported || !connected || !pageEnabled;
  $("underlines").checked = page.pageUnderlines;
  const sitePaused = configuration?.siteEnabled === false, siteInherited = Boolean(configuration?.siteInherited);
  $("websiteLabel").textContent = sitePaused ? t("Website paused") : t("Pause this website");
  $("website").hidden = !sitePaused || siteInherited;
  $("website").disabled = !supported || !connected || siteInherited;
  $("sitePauseMenu").hidden = !supported || !connected || sitePaused || siteInherited;
  for (const button of document.querySelectorAll("[data-pause]")) button.disabled = $("sitePauseMenu").hidden;
  $("siteScope").textContent = sitePaused && configuration.sitePausedUntil
    ? t("Paused until $1", new Date(configuration.sitePausedUntil * 1000).toLocaleString(locale.formattingLanguage, { weekday: "short", hour: "numeric", minute: "2-digit" }))
    : sitePaused ? t("Paused until resumed")
    : origin ? t("All pages on $1", new URL(origin).host) : t("All pages on this website");
  $("siteScope").title = $("siteScope").textContent;
  $("websiteRules").hidden = !configuration?.siteInherited;
  $("settings").disabled = !connected;
  const browserName = ({ "com.google.Chrome": "Google Chrome", "com.brave.Browser": "Brave", "org.mozilla.firefox": "Firefox", "app.zen-browser.zen": "Zen", "com.apple.Safari": "Safari" })[configuration?.browserBundleID] ?? t("this browser");
  const paused = configuration?.appPaused || configuration?.globalPaused;
  $("pauseNotice").hidden = !paused;
  $("pauseText").textContent = configuration?.globalPaused ? t("Grammar checking is paused for all applications.") : t("TextWarden is paused in $1.", browserName);
  $("resume").textContent = configuration?.globalPaused ? t("Open TextWarden settings…") : t("Resume in $1", browserName);
  $("connection").dataset.state = connected ? "connected" : connectionState;
  $("connection").textContent = connected ? t("Connected to Mac app") : connectionState === "connecting" ? t("Connecting to Mac app…") : t("Mac app unavailable");
  $("reconnect").hidden = connected || connectionState === "connecting" || !native;
  $("status").textContent = !connected ? t(connectionDetail)
    : !supported ? t("This page does not allow TextWarden. Open a regular web page to use writing tools.")
    : !configuration.siteEnabled ? t("Checking is paused for this website.")
    : paused ? ""
    : !pageEnabled ? t("Checking is paused for this page.")
    : "";
  $("status").hidden = !$("status").textContent;
  document.documentElement.dataset.theme = configuration?.theme ?? "System";
}

function fail(message) { $("error").textContent = t(message); $("error").hidden = false; }
function unavailable(detail) {
  clearTimeout(pending);
  pending = null; configuration = null; connectionState = "disconnected"; connectionDetail = detail;
  render();
}
async function pageCommand(action, extra = {}) {
  return extensionAPI.tabs.sendMessage(tab.id, { target: "textwarden-page", action, ...extra }, { frameId: 0 });
}
function configure(action, pause) {
  if (!native) return;
  if (action === "connect") { connectionState = "connecting"; connectionDetail = "Connecting to the TextWarden app on this Mac…"; render(); }
  // Bound configuration requests even if the helper connects but the app stalls.
  if (!pending) pending = setTimeout(() => unavailable("TextWarden is not responding. Writing tools are unavailable. Open the app and try again."), 8000);
  try { native.postMessage({ version: 1, kind: "configuration", session, action, ...(pause ? { pause } : {}), tabID: tab.id, ...(origin ? { origin } : {}) }); }
  catch { unavailable("The extension was updated. Close and reopen this menu."); }
}

extensionAPI.runtime.onMessage.addListener((message, sender) => {
  if (sender.id !== extensionAPI.runtime.id || sender.tab?.id !== tab?.id || sender.frameId !== 0 || message.target !== "textwarden-popup") return;
  if (!message.page || typeof message.page !== "object") return;
  page = message.page; render();
});

$("version").textContent = `v${extensionAPI.runtime.getManifest().version_name ?? extensionAPI.runtime.getManifest().version}`;
$("reconnect").addEventListener("click", () => { $("error").hidden = true; configure("connect"); });
$("enabled").addEventListener("change", () => configure($("enabled").checked ? "resumePage" : "pausePageRule"));
$("underlines").addEventListener("change", async () => {
  try { page = await pageCommand("underlines", { value: $("underlines").checked }); }
  catch { fail("Reload this page to reconnect TextWarden."); }
  render();
});
$("website").addEventListener("click", () => configure("resumeSite"));
for (const button of document.querySelectorAll("[data-pause]")) button.addEventListener("click", () => {
  $("sitePauseMenu").hidden = true;
  configure("pauseSite", button.dataset.pause);
});
$("websiteRules").addEventListener("click", () => configure("websites"));
$("resume").addEventListener("click", () => configure(configuration?.globalPaused ? "settings" : "resumeBrowser"));
$("settings").addEventListener("click", () => configure("settings"));
(async () => {
  [tab] = await extensionAPI.tabs.query({ active: true, currentWindow: true });
  try {
    const url = new URL(tab?.url);
    if (!tab.incognito && ["http:", "https:"].includes(url.protocol)) origin = url.origin;
  } catch {}
  $("site").textContent = origin ? new URL(origin).host : t("Unavailable on this page");
  $("pagePath").hidden = !origin;
  $("pagePath").textContent = origin ? new URL(tab.url).pathname : "";
  $("site").title = $("site").textContent;
  $("pagePath").title = $("pagePath").textContent;
  $("siteScope").textContent = origin ? t("All pages on $1", new URL(origin).host) : t("All pages on this website");
  if (origin) page = (await pageCommand("status").catch(() => null)) ?? page;
  render();
  native = extensionAPI.runtime.connect({ name: "textwarden-popup" });
  native.onMessage.addListener((message) => {
    if (message.version !== 1) return;
    if (message.action === "displayLanguageChanged" && message.displayLanguage) {
      applyLanguage(message.displayLanguage);
      globalThis.localStorage?.setItem("displayLanguage", locale.language);
      render();
      return;
    }
    if (message.kind === "connection") {
      if (message.status !== "connected") {
        unavailable(message.detail);
        connectionState = message.status === "connecting" ? "connecting" : "disconnected";
        render();
      }
      return;
    }
    if (message.kind !== "configuration" || message.session !== session) return;
    clearTimeout(pending); pending = null;
    if (message.displayLanguage) {
      applyLanguage(message.displayLanguage);
      globalThis.localStorage?.setItem("displayLanguage", locale.language);
    }
    if ($("pairFeedback").dataset.waiting === "yes") {
      $("pairFeedback").textContent = "Paired with TextWarden.";
      $("pairFeedback").dataset.waiting = "";
      $("pairing").open = false;
    }
    configuration = message; connectionState = "connected"; $("error").hidden = true; render();
    const manifest = extensionAPI.runtime.getManifest();
    const version = manifest.version_name ?? manifest.version;
    const matches = message.appVersion && message.appBuild
      && manifest.version === `${message.appVersion.split("-")[0]}.${message.appBuild}`
      && (!manifest.version_name || message.appVersion === version);
    if (matches) $("version").textContent = `v${message.appVersion}`;
    else if (message.appVersion) fail(t("Extension $1 · Mac app $2 (build $3). Install both from the same release.", manifest.version, message.appVersion, message.appBuild ?? "unknown"));
  });
  native.onDisconnect.addListener(() => {
    void extensionAPI.runtime.lastError;
    native = null;
    unavailable("The extension was updated. Close and reopen this menu.");
    $("reconnect").hidden = true;
  });
  configure("connect");
})().catch(() => unavailable("The extension could not connect. Close and reopen this menu on a regular web page."));

async function setupPairing() {
  if (!extensionAPI.storage?.local || extensionAPI.runtime.getURL("").startsWith("safari-web-extension:")) return;
  const panel = $("pairing");
  const { pairedApp } = await extensionAPI.storage.local.get("pairedApp");
  panel.hidden = false;
  panel.open = !pairedApp;
  $("forgetPair").hidden = !pairedApp;
  $("pairingTitle").textContent = pairedApp ? "Paired Mac" : "Pair with this Mac";
  $("pairForm").addEventListener("submit", async event => {
    event.preventDefault();
    const code = $("pairCode").value.trim();
    try {
      if (!/^TW1-[A-Za-z0-9+/]{87}=$/.test(code)) throw Error();
      const raw = Uint8Array.from(atob(code.slice(4)), ch => ch.charCodeAt(0));
      await crypto.subtle.importKey("raw", raw, { name: "ECDH", namedCurve: "P-256" }, false, []);
      await extensionAPI.storage.local.set({ pairedApp: code.slice(4) });
      $("pairCode").value = "";
      $("pairFeedback").dataset.waiting = "yes";
      $("pairFeedback").textContent = "Code saved. Connecting to TextWarden…";
      $("forgetPair").hidden = false;
      $("pairingTitle").textContent = "Paired Mac";
      configure("connect");
    } catch {
      $("pairFeedback").textContent = "Copy the complete pairing code from TextWarden and try again.";
      $("pairCode").focus();
    }
  });
  $("forgetPair").addEventListener("click", async () => {
    await extensionAPI.storage.local.remove("pairedApp");
    $("pairingTitle").textContent = "Pair with this Mac";
    $("forgetPair").hidden = true;
    $("pairFeedback").dataset.waiting = "";
    $("pairFeedback").textContent = "Pairing removed.";
    $("pairCode").focus();
  });
}
setupPairing().catch(() => fail("Could not read the pairing settings. Reopen this menu and try again."));
