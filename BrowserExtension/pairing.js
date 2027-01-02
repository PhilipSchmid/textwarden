// Wrap the ordered native port. Only the initial app discovery request is plaintext.
globalThis.textWardenPairedPort = function pairedPort(api) {
  const subtle = crypto.subtle, encoder = new TextEncoder(), decoder = new TextDecoder("utf-8", { fatal: true });
  const listeners = new Set(), disconnects = new Set();
  const event = set => ({ addListener(fn) { set.add(fn); } });
  let port, closed = false, client, shared, salt, outgoing, incoming;
  let received = 0, sent = 0, receiveQueue = Promise.resolve(), sendQueue = Promise.resolve();
  let proved = false, started = false, queued = 0;

  function decode(value) {
    if (typeof value !== "string" || value.length > 1048576) throw Error();
    return Uint8Array.from(atob(value), ch => ch.charCodeAt(0));
  }
  function encode(bytes) {
    let binary = "";
    for (let i = 0; i < bytes.length; i += 8192) binary += String.fromCharCode(...bytes.subarray(i, i + 8192));
    return btoa(binary);
  }
  function nonce(counter) {
    if (!Number.isSafeInteger(counter)) throw Error();
    const iv = new Uint8Array(12);
    new DataView(iv.buffer).setBigUint64(4, BigInt(counter), false);
    return iv;
  }
  function close(reason) {
    if (closed) return;
    closed = true;
    try { port?.disconnect(); } catch {}
    for (const fn of disconnects) fn(reason);
  }
  async function key(direction, usage) {
    return subtle.deriveKey({ name: "HKDF", hash: "SHA-256", salt,
      info: encoder.encode("TextWarden paired browser v1/" + direction) }, shared,
      { name: "AES-GCM", length: 256 }, false, [usage]);
  }
  async function receive(record) {
    if (closed) return;
    if (!incoming) {
      salt = decode(record.pairingSalt);
      if (salt.length !== 32) throw Error();
      incoming = await key("to-browser", "decrypt");
      outgoing = await key("to-app", "encrypt");
      return;
    }
    const data = await subtle.decrypt({ name: "AES-GCM", iv: nonce(received++) }, incoming, decode(record.data));
    const message = JSON.parse(decoder.decode(data));
    if (closed) return;
    proved = true;
    for (const fn of listeners) await fn(message);
  }
  async function start(hello) {
    const { pairedApp } = await api.storage.local.get("pairedApp");
    if (!pairedApp) { close("pairing-required"); return; }
    const peer = await subtle.importKey("raw", decode(pairedApp), { name: "ECDH", namedCurve: "P-256" }, false, []);
    client = await subtle.generateKey({ name: "ECDH", namedCurve: "P-256" }, false, ["deriveBits"]);
    const bits = await subtle.deriveBits({ name: "ECDH", public: peer }, client.privateKey, 256);
    shared = await subtle.importKey("raw", bits, "HKDF", false, ["deriveKey"]);
    const publicKey = new Uint8Array(await subtle.exportKey("raw", client.publicKey));
    if (closed) return;
    port = api.runtime.connectNative("io.textwarden.browser");
    port.onDisconnect.addListener(() => close(api.runtime.lastError?.message));
    port.onMessage.addListener(record => {
      if (++queued > 64) { close(); return; }
      receiveQueue = receiveQueue.then(() => receive(record)).catch(() => close("pairing-failed")).finally(() => queued--);
    });
    port.postMessage({ version: 1, kind: "configuration", session: hello.session,
      action: hello.action === "connect" ? "connect" : "status", pairingClientKey: encode(publicKey) });
  }
  return {
    onMessage: event(listeners), onDisconnect: event(disconnects), disconnect: () => close(),
    postMessage(message) {
      if (closed) throw Error("Mac app unavailable");
      if (!started) {
        started = true;
        if (message.kind !== "configuration" || !["connect", "status"].includes(message.action)) { close(); return; }
        start(message).catch(() => close("pairing-failed"));
        return;
      }
      if (!proved || ++queued > 64) { close(); return; }
      sendQueue = sendQueue.then(async () => {
        if (closed) return;
        const ciphertext = await subtle.encrypt({ name: "AES-GCM", iv: nonce(sent++) }, outgoing, encoder.encode(JSON.stringify(message)));
        if (!closed) port.postMessage({ data: encode(new Uint8Array(ciphertext)) });
      }).catch(() => close()).finally(() => queued--);
    }
  };
};
