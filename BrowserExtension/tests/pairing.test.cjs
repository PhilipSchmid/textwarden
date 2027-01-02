const test = require("node:test");
const assert = require("node:assert/strict");
const { webcrypto, createECDH, hkdfSync, createCipheriv, createDecipheriv, randomBytes } = require("node:crypto");
const { once, EventEmitter } = require("node:events");
const { readFileSync } = require("node:fs");
const vm = require("node:vm");

function harness(publicKey) {
  const events = new EventEmitter(), wire = [];
  const host = {
    onMessage: { addListener: fn => events.on("input", fn) },
    onDisconnect: { addListener: fn => events.on("end", fn) },
    postMessage: value => { wire.push(value); events.emit("sent", value); },
    disconnect() {}
  };
  const ctx = { crypto: webcrypto, TextEncoder, TextDecoder, btoa, atob };
  vm.runInNewContext(readFileSync(require.resolve("../pairing.js"), "utf8"), ctx);
  const channel = ctx.textWardenPairedPort({ storage: { local: { get: async () => ({ pairedApp: publicKey }) } },
    runtime: { connectNative: () => host } });
  channel.onDisconnect.addListener(reason => events.emit("closed", reason));
  channel.onMessage.addListener(value => events.emit("received", value));
  return { channel, events, wire };
}
const hello = { version: 1, kind: "configuration", session: "test", action: "status" };

test("a new profile waits for pairing", async () => {
  const { channel, events, wire } = harness();
  const closed = once(events, "closed");
  channel.postMessage(hello);
  assert.deepEqual(await closed, ["pairing-required"]);
  assert.deepEqual(wire, []);
});

test("a paired profile exchanges ordered records with a fresh connection key", async () => {
  const app = createECDH("prime256v1");
  const { channel, events, wire } = harness(app.generateKeys("base64"));
  const sent = once(events, "sent");
  channel.postMessage(hello);
  const [discovery] = await sent;
  const shared = app.computeSecret(Buffer.from(discovery.pairingClientKey, "base64"));
  const salt = randomBytes(32);
  const key = direction => hkdfSync("sha256", shared, salt, "TextWarden paired browser v1/" + direction, 32);
  const iv = Buffer.alloc(12);
  const encrypt = createCipheriv("aes-256-gcm", key("to-browser"), iv);
  const encoded = Buffer.concat([encrypt.update(JSON.stringify(hello)), encrypt.final(), encrypt.getAuthTag()]);
  const received = once(events, "received");
  events.emit("input", { pairingSalt: salt.toString("base64") });
  events.emit("input", { data: encoded.toString("base64") });
  assert.equal((await received)[0].session, hello.session);
  for (let i = 0; i < 2; i++) {
    const next = once(events, "sent");
    const message = { text: "Example paragraph " + i };
    channel.postMessage(message);
    const [frame] = await next;
    assert.deepEqual(Object.keys(frame), ["data"]);
    const bytes = Buffer.from(frame.data, "base64");
    iv.writeBigUInt64BE(BigInt(i), 4);
    const decrypt = createDecipheriv("aes-256-gcm", key("to-app"), iv);
    decrypt.setAuthTag(bytes.subarray(-16));
    assert.deepEqual(JSON.parse(Buffer.concat([decrypt.update(bytes.subarray(0, -16)), decrypt.final()])), message);
  }
  assert.equal(wire.length, 3);
});
