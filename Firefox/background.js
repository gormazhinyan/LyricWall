"use strict";

const tabs = new Map();
let port;
let retryAt = 0;
let sent = "";

function publish() {
  const now = Date.now();
  for (const [id, item] of tabs) {
    if (now - item.seen > 3500) tabs.delete(id);
  }
  const sources = [...tabs.values()].sort((a, b) =>
    Number(b.value.playing) - Number(a.value.playing) || b.started - a.started);
  const value = sources[0]?.value ?? {clear: true};
  const serialized = JSON.stringify(value);
  if (!port && value.clear) return;
  if (serialized === sent && (value.clear || now - lastSend < 1000)) return;
  if (!port) {
    if (now < retryAt) return;
    port = browser.runtime.connectNative("local.lyricwall.youtube");
    port.onDisconnect.addListener(disconnected => {
      if (disconnected !== port) return;
      port = undefined;
      sent = "";
      retryAt = Date.now() + 5000;
    });
  }
  try {
    port.postMessage(value);
    sent = serialized;
    lastSend = now;
  } catch {
    port = undefined;
    sent = "";
    retryAt = now + 5000;
  }
}
let lastSend = 0;

browser.runtime.onMessage.addListener((value, sender) => {
  if (sender.frameId !== 0 || sender.tab?.id === undefined ||
      !sender.url?.startsWith("https://www.youtube.com/")) return;
  const id = sender.tab.id;
  const previous = tabs.get(id);
  const now = Date.now();
  if (value.clear) {
    tabs.delete(id);
  } else {
    const continued = previous?.value.id === value.id &&
      (previous.value.playing || !value.playing);
    tabs.set(id, {value, seen: now, started: continued ? previous.started : now});
  }
  publish();
});
browser.tabs.onRemoved.addListener(id => {
  tabs.delete(id);
  publish();
});
setInterval(publish, 1000);
