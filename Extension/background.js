"use strict";

const api = globalThis.browser ?? globalThis.chrome;
const ADDRESS = "http://127.0.0.1:47831/now";
const SITES = ["https://www.youtube.com/*", "https://music.youtube.com/*"];

let identity;

async function browserID() {
  if (identity) return identity;
  const stored = await api.storage.local.get("id");
  identity = stored.id ?? crypto.randomUUID();
  if (!stored.id) await api.storage.local.set({ id: identity });
  return identity;
}

async function send(value) {
  const abort = new AbortController();
  const timer = setTimeout(() => abort.abort(), 2000);
  try {
    const answer = await fetch(ADDRESS, {
      method: "POST",
      headers: { "Content-Type": "application/json", "X-LyricWall": "2" },
      body: JSON.stringify({ ...value, browser: await browserID() }),
      signal: abort.signal
    });
    return answer.ok ? await answer.json() : { ok: false };
  } catch {
    return { ok: false };
  } finally {
    clearTimeout(timer);
  }
}

api.runtime.onMessage.addListener((value, sender, reply) => {
  if (value?.type === "hello") {
    send(value).then(reply);
    return true;
  }
  if (sender.id !== api.runtime.id || sender.tab?.id === undefined) return false;
  send({ ...value, tab: sender.tab.id }).then(reply);
  return true;
});

api.tabs.onRemoved.addListener(tab => { send({ type: "clear", tab }); });

async function attach() {
  const tabs = await api.tabs.query({ url: SITES }).catch(() => []);
  for (const tab of tabs) {
    api.scripting.executeScript({ target: { tabId: tab.id }, files: ["content.js"] }).catch(() => {});
  }
}

api.runtime.onInstalled.addListener(attach);
api.permissions.onAdded.addListener(attach);
