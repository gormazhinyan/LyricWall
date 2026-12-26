"use strict";

function publish() {
  const url = new URL(location.href);
  const id = url.pathname === "/watch" ? url.searchParams.get("v") : null;
  const player = document.querySelector("#movie_player");
  const video = player?.querySelector("video.html5-main-video");
  if (!id || !video || player.classList.contains("ad-showing") ||
      !Number.isFinite(video.duration) || video.duration <= 0 || video.ended) {
    browser.runtime.sendMessage({clear: true}).catch(() => {});
    return;
  }

  const session = navigator.mediaSession?.metadata;
  const heading = document.querySelector("ytd-watch-metadata h1")?.textContent.trim();
  const raw = session?.title?.trim() || heading;
  if (!raw) return;
  const title = raw.replace(/\s+(?:[([]\s*)?(?:official\s+(?:music\s+)?video|official\s+audio|lyrics?|visualizer|премьера клипа)(?:\s*[)\]])?\s*$/i, "").trim();
  const parts = title.match(/^(.+?)\s+[-–—]\s+(.+)$/) ||
    title.match(/^(.+?)\s+['"«“](.+)['"»”]$/);
  const channel = document.querySelector("ytd-watch-metadata #owner ytd-channel-name a")?.textContent.trim();
  const artist = (parts?.[1] || session?.artist?.trim() || channel || "").replace(/\s+-\s+Topic$/i, "");
  if (!artist) return;
  browser.runtime.sendMessage({
    id, title: parts?.[2] || title, artist, album: session?.album || "",
    duration: video.duration, position: video.currentTime, rate: video.playbackRate,
    playing: !video.paused && !video.seeking && video.readyState >= 3
  }).catch(() => {});
}

for (const event of ["playing", "pause", "seeking", "seeked", "ratechange", "ended"]) {
  document.addEventListener(event, event => {
    if (event.target.matches?.("#movie_player video.html5-main-video")) publish();
  }, true);
}
window.addEventListener("yt-navigate-finish", publish);
setInterval(publish, 1000);
publish();
