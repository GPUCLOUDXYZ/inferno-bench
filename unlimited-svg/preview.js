"use strict";

const fileInput = document.getElementById("file");
const stop = document.getElementById("stop");
const download = document.getElementById("download");
const status = document.getElementById("status");
const source = document.getElementById("source");
const vector = document.getElementById("vector");
const metrics = document.getElementById("metrics");
const token = location.hash.slice(1);
const parser = new DOMParser();
let active;
let sourceUrl;
let vectorUrl;

function report(message, error = false) {
  status.textContent = message;
  status.classList.toggle("error", error);
}

function showImage(container, url, description) {
  const image = new Image();
  image.alt = description;
  image.src = url;
  container.replaceChildren(image);
}

function showSvg(svg) {
  const previous = vectorUrl;
  vectorUrl = URL.createObjectURL(new Blob([svg], { type: "image/svg+xml" }));
  showImage(vector, vectorUrl, "Generated SVG");
  if (previous) URL.revokeObjectURL(previous);
}

function partialSvg(text) {
  const start = text.search(/<svg\b/);
  if (start < 0) return null;
  const raw = text.slice(start);
  const tags = /<(\/?)([\w:.-]+)(?:[^<>"']|"[^"]*"|'[^']*')*>/g;
  const open = [];
  let end = 0;
  for (const tag of raw.matchAll(tags)) {
    if (tag[1]) {
      if (open.pop() !== tag[2]) break;
    } else if (!tag[0].endsWith("/>")) {
      open.push(tag[2]);
    }
    end = tag.index + tag[0].length;
    if (open.length === 0) break;
  }
  if (!end) return null;
  const closed = raw.slice(0, end) + open.reverse().map(name => "</" + name + ">").join("");
  const svg = parser.parseFromString(closed, "image/svg+xml").documentElement;
  if (svg.localName !== "svg" || svg.children.length === 0) return null;
  if (!svg.namespaceURI) svg.setAttribute("xmlns", "http://www.w3.org/2000/svg");
  return new XMLSerializer().serializeToString(svg);
}

function finish(run, message, error = false) {
  if (active !== run) return;
  active = undefined;
  clearInterval(run.timer);
  run.socket.close();
  stop.hidden = true;
  fileInput.disabled = false;
  report(message, error);
}

function start(file) {
  if (!token) {
    report("Open the full share link to enable uploads.", true);
    return;
  }
  if (!file.size || file.size > 12 * 1024 * 1024) {
    report("Choose an image up to 12 MiB.", true);
    return;
  }
  if (active) return;
  fileInput.disabled = true;
  metrics.hidden = true;
  download.hidden = true;
  download.removeAttribute("href");
  if (sourceUrl) URL.revokeObjectURL(sourceUrl);
  if (vectorUrl) URL.revokeObjectURL(vectorUrl);
  sourceUrl = URL.createObjectURL(file);
  showImage(source, sourceUrl, "Uploaded source image");
  vector.replaceChildren(document.createTextNode("Waiting for SVG paths…"));
  report("Connecting…");
  stop.hidden = false;

  const scheme = location.protocol === "https:" ? "wss:" : "ws:";
  const socket = new WebSocket(scheme + "//" + location.host + "/convert");
  const run = { socket, text: "", tokens: 0, lastPreview: "", began: performance.now() };
  active = run;
  run.timer = setInterval(() => {
    if (!run.generating) return;
    const elapsed = ((performance.now() - run.began) / 1000).toFixed(1);
    report("Generating · " + elapsed + " s · " + run.tokens.toLocaleString() + " tokens");
    if (run.lastPreview === run.text) return;
    run.lastPreview = run.text;
    const svg = partialSvg(run.text);
    if (svg) showSvg(svg);
  }, 250);

  socket.addEventListener("open", () => socket.send(token));
  socket.addEventListener("message", event => {
    if (active !== run) return;
    const message = JSON.parse(event.data);
    if (message.type === "ready") {
      report("Uploading…");
      socket.send(file);
    } else if (message.type === "started") {
      run.began = performance.now();
      run.generating = true;
      report("Generating…");
    } else if (message.type === "delta") {
      run.text = message.replace ? message.text : run.text + message.text;
      run.tokens = message.tokens;
    } else if (message.type === "done") {
      showSvg(message.svg);
      download.href = vectorUrl;
      download.hidden = false;
      const result = message.metrics;
      document.getElementById("duration").textContent = result.seconds.toFixed(2) + " s";
      document.getElementById("first").textContent = result.first_token_seconds.toFixed(2) + " s";
      document.getElementById("rate").textContent = result.tokens_per_second.toFixed(1) + " tok/s";
      document.getElementById("vram").textContent = result.peak_allocated_gib.toFixed(2) + " GiB";
      metrics.hidden = false;
      finish(run, "Complete · " + result.tokens.toLocaleString() + " tokens");
    } else if (message.type === "error") {
      finish(run, message.message, true);
    }
  });
  socket.addEventListener("close", event => {
    const message = event.code === 1008
      ? "Upload access expired. Open the current share link."
      : "Connection closed before the conversion finished. Try again.";
    finish(run, message, true);
  });
}

fileInput.addEventListener("change", () => {
  const file = fileInput.files[0];
  fileInput.value = "";
  if (file) start(file);
});
stop.addEventListener("click", () => { if (active) finish(active, "Stopped"); });
if (!token) report("Open the full share link to enable uploads.");
