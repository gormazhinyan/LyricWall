"use strict";

const api = globalThis.browser ?? globalThis.chrome;
const text = name => api.i18n.getMessage(name);
const state = document.querySelector("#state");
const detail = document.querySelector("#detail");
const button = document.querySelector("#access");
const origins = ["https://www.youtube.com/*", "https://music.youtube.com/*"];

async function refresh() {
  const allowed = await api.permissions.contains({ origins });
  button.hidden = allowed;
  const answer = await api.runtime.sendMessage({ type: "hello" }).catch(() => null);
  const on = answer?.ok === true;
  document.body.classList.toggle("on", on);
  state.textContent = text(on ? "connected" : "offline");
  detail.textContent = !on ? text("offlineHelp") : !allowed ? text("accessHelp") : answer.track || text("nothing");
}

button.textContent = text("access");
button.addEventListener("click", async () => {
  await api.permissions.request({ origins });
  refresh();
});
refresh();
setInterval(refresh, 1000);
