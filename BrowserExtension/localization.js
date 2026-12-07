// The package builder combines browser and app-selected locale resources.
(() => {
  const translations = globalThis.textWardenMessages ?? {};
  const api = globalThis.browser ?? globalThis.chrome;
  function match(code) {
    if (typeof code !== "string" || !code) return "en";
    const normalized = code.replaceAll("_", "-").toLowerCase();
    const available = Object.keys(translations);
    return available.find(key => key.toLowerCase() === normalized)
      ?? available.find(key => key.split("-")[0] === normalized.split("-")[0])
      ?? "en";
  }
  let language = match(api?.i18n?.getUILanguage());
  globalThis.textWardenLocale = {
    get language() { return language; },
    get formattingLanguage() { return language === "arz" ? "ar-EG" : language; },
    get direction() { return ["ar", "arz", "fa", "ur"].includes(language) ? "rtl" : "ltr"; },
    select(code) { language = match(code); },
    text(key, ...args) {
      if (typeof key !== "string") return "";
      const table = translations[language];
      const value = table && Object.hasOwn(table, key) ? table[key] : key;
      return value.replace(/\$(\d+)/g, (token, i) => args[Number(i) - 1] ?? token);
    },
  };
})();
