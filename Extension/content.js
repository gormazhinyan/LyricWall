"use strict";

(() => {
  const api = globalThis.browser ?? globalThis.chrome;
  globalThis.lyricWallStop?.();

  const music = location.hostname === "music.youtube.com";
  const EVENTS = ["playing", "pause", "seeking", "seeked", "ratechange", "ended", "loadedmetadata", "emptied"];
  let timer;
  let lastSent = 0;
  let busy = false;
  let again = false;
  let cleared = false;
  let currentID = null;
  let oldTitle = "";
  let changedAt = 0;

  function stop() {
    clearInterval(timer);
    for (const name of EVENTS) document.removeEventListener(name, onEvent, true);
    document.removeEventListener("timeupdate", onTime, true);
  }
  globalThis.lyricWallStop = stop;

  function video() {
    return document.querySelector("#movie_player video.html5-main-video, #movie_player video");
  }

  function videoID() {
    const fromPage = new URL(location.href).searchParams.get("v");
    if (location.pathname === "/watch" && fromPage) return fromPage;
    const link = document.querySelector("#movie_player .ytp-title-link")?.href;
    const fromPlayer = link ? new URL(link, location.href).searchParams.get("v") : null;
    return fromPlayer ?? document.querySelector("ytd-watch-flexy[video-id]")?.getAttribute("video-id") ?? null;
  }

  const WORDS = "official|video|videoclip|audio|lyrics?|visuali[sz]er|remaster(?:ed)?|4k|8k|hd|hq|uhd|mv|m/v|explicit|клип|видеоклип|премьера|аудио|видео|текст|официальн\\p{L}*";
  const NOISE = new RegExp(`(?<![\\p{L}\\d])(?:${WORDS})(?![\\p{L}\\d])`, "iu");
  const TAIL = new RegExp(`\\s+(?:official\\s+(?:music\\s+)?video|official\\s+audio|lyrics?|lyric\\s+video|visuali[sz]er|премьера\\s+клипа)\\s*$`, "iu");

  function tidy(text) {
    const clean = text
      .replace(/\s*[([【][^()[\]【】]*[)\]】]/gu, part => NOISE.test(part) ? "" : part)
      .replace(/\s*[|｜•]\s*([^|｜•]*)$/u, (part, tail) => NOISE.test(tail) ? "" : part)
      .replace(TAIL, "").trim();
    return clean || text;
  }

  function cover(session) {
    const list = [...(session?.artwork ?? [])];
    const size = item => parseInt(item.sizes, 10) || 0;
    return list.sort((a, b) => size(b) - size(a))[0]?.src ?? "";
  }

  function read() {
    const player = document.querySelector("#movie_player");
    const media = video();
    const id = videoID();
    if (!player || !media || !id || player.classList.contains("ad-showing") || media.ended ||
        !Number.isFinite(media.duration) || media.duration <= 0) return { type: "clear" };

    const session = navigator.mediaSession?.metadata;
    const heading = music ? "" : document.querySelector("ytd-watch-metadata h1")?.textContent.trim() ?? "";
    const raw = session?.title?.trim() || heading;
    if (id !== currentID) {
      oldTitle = currentID ? readTitle : "";
      currentID = id;
      changedAt = Date.now();
    }
    if (!raw) return null;
    if (raw === oldTitle && Date.now() - changedAt < 3000) return null;
    readTitle = raw;

    const channel = document.querySelector("ytd-watch-metadata #owner ytd-channel-name a")?.textContent.trim() ?? "";
    let title = raw;
    let artist = session?.artist?.trim() || channel;
    if (!music) {
      title = tidy(title);
      const parts = title.match(/^(.+?)\s+[-–—]\s+(.+)$/) || title.match(/^(.+?)\s+['"«“](.+)['"»”]$/);
      if (parts) { artist = parts[1]; title = parts[2]; }
    }
    artist = artist.replace(/\s+-\s+Topic$/i, "").trim();
    if (!artist) return null;
    return {
      type: "track", id, title, artist, album: session?.album ?? "", cover: music ? cover(session) : "",
      duration: media.duration, position: Math.min(media.currentTime, media.duration), rate: media.playbackRate,
      playing: !media.paused && !media.seeking && media.readyState >= 3, at: Date.now()
    };
  }
  let readTitle = "";

  function run(command) {
    const media = video();
    if (!media) return;
    const press = (...names) => {
      for (const name of names) {
        const button = document.querySelector(name);
        if (button && button.getAttribute("aria-disabled") !== "true") { button.click(); return true; }
      }
      return false;
    };
    switch (command.type) {
      case "toggle": media.paused ? media.play().catch(() => {}) : media.pause(); break;
      case "seek": media.currentTime = Math.max(0, Math.min(command.to, media.duration - 0.5)); break;
      case "next": press("ytmusic-player-bar .next-button", "#movie_player .ytp-next-button"); break;
      case "previous":
        if (!press("ytmusic-player-bar .previous-button", "#movie_player .ytp-prev-button")) media.currentTime = 0;
        break;
    }
  }

  async function publish() {
    if (busy) { again = true; return; }
    if (!api.runtime?.id) { stop(); return; }
    const value = read();
    if (!value || (value.type === "clear" && cleared)) return;
    busy = true;
    lastSent = Date.now();
    try {
      const answer = await api.runtime.sendMessage(value);
      cleared = value.type === "clear" && answer?.ok === true;
      for (const command of answer?.commands ?? []) run(command);
    } catch {
      if (!api.runtime?.id) stop();
    } finally {
      busy = false;
      if (again) { again = false; publish(); }
    }
  }

  function onEvent(event) {
    if (event.target === video()) publish();
  }

  function onTime(event) {
    if (event.target === video() && Date.now() - lastSent >= 500) publish();
  }

  for (const name of EVENTS) document.addEventListener(name, onEvent, true);
  document.addEventListener("timeupdate", onTime, true);
  timer = setInterval(() => { if (Date.now() - lastSent >= 900) publish(); }, 1000);
  publish();
})();
