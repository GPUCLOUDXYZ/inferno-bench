const generateForm = document.querySelector("#generate-form");
const restoreForm = document.querySelector("#restore-form");
const promptInput = document.querySelector("#prompt");
const generateButton = document.querySelector("#generate-button");
const exampleButton = document.querySelector("#example-button");
const restoreButton = document.querySelector("#restore-button");
const uploadInput = document.querySelector("#video-upload");
const uploadZone = document.querySelector("#upload-zone");
const uploadTitle = document.querySelector("#upload-title");
const uploadDetail = document.querySelector("#upload-detail");
const progressPanel = document.querySelector("#progress-panel");
const progressKicker = document.querySelector("#progress-kicker");
const progressTitle = document.querySelector("#progress-title");
const progressNumber = document.querySelector("#progress-number");
const progressBar = document.querySelector("#progress-bar");
const resultPanel = document.querySelector("#result-panel");
const resultTitle = document.querySelector("#result-title");
const resultVideo = document.querySelector("#result-video");
const downloadLink = document.querySelector("#download-link");
const errorPanel = document.querySelector("#error-panel");
const errorMessage = document.querySelector("#error-message");
const retryButton = document.querySelector("#retry-button");
const newButton = document.querySelector("#new-button");
const advancedLink = document.querySelector("#advanced-link");
const engineInputs = [...document.querySelectorAll('input[name="engine"]')];
const engineNote = document.querySelector("#engine-note");
const draftDetail = document.querySelector("#draft-detail");
const standardDetail = document.querySelector("#standard-detail");
const localState = document.querySelector("#local-state");
const restoreTab = document.querySelector("#restore-tab");
const generateTab = document.querySelector("#generate-tab");

let pollTimer = null;
let activeEngine = "wan";
let activeMode = "restore";
let availableEngineCount = 0;
let seedReady = false;
let busy = false;

const examplePrompt =
  "A tiny red paper airplane glides across a sunlit studio table. The camera follows at table height as it lifts gently into the air, cinematic soft shadows, realistic paper texture, smooth natural motion.";

advancedLink.href = `${window.location.protocol}//${window.location.hostname}:8188`;

function selectEngine(engine) {
  activeEngine = engine;
  if (engine === "wan") {
    engineNote.textContent = "Wan2.1 is the faster 1.3B option and creates a silent MP4.";
    draftDetail.textContent = "2 sec · 512×320";
    standardDetail.textContent = "5 sec · 832×480";
  } else {
    engineNote.textContent = "Sulphur-2 jointly creates video and a stereo audio track.";
    draftDetail.textContent = "1 sec · 512×320";
    standardDetail.textContent = "2 sec · 768×512";
  }
}

function selectMode(mode) {
  if (mode === "restore" && !seedReady) return;
  if (mode === "generate" && availableEngineCount === 0) return;
  activeMode = mode;
  const restoring = mode === "restore";
  restoreForm.hidden = !restoring;
  generateForm.hidden = restoring;
  restoreTab.setAttribute("aria-selected", String(restoring));
  generateTab.setAttribute("aria-selected", String(!restoring));
  progressPanel.hidden = true;
  resultPanel.hidden = true;
  errorPanel.hidden = true;
  setBusy(false);
}

async function refreshEngines() {
  try {
    const response = await fetch("/api/health", { cache: "no-store" });
    const data = await response.json();
    const engines = data.engines || {};
    availableEngineCount = 0;

    engineInputs.forEach((input) => {
      const available = Boolean(engines[input.value]?.available);
      input.disabled = !available;
      input.closest("label").classList.toggle("unavailable", !available);
      if (available) availableEngineCount += 1;
    });

    const selected = engineInputs.find((input) => input.checked && !input.disabled);
    const fallback = selected || engineInputs.find((input) => !input.disabled);
    if (fallback) {
      fallback.checked = true;
      selectEngine(fallback.value);
    }

    seedReady = Boolean(engines.seedvr2?.available);
    restoreTab.disabled = !seedReady;
    generateTab.disabled = availableEngineCount === 0;
    const serviceCount = availableEngineCount + (seedReady ? 1 : 0);
    localState.lastChild.textContent =
      serviceCount === 1 ? "1 local model ready" : `${serviceCount} local models ready`;
    advancedLink.hidden = !engines.sulphur?.available;

    if (activeMode === "restore" && !seedReady && availableEngineCount) {
      activeMode = "generate";
    } else if (activeMode === "generate" && !availableEngineCount && seedReady) {
      activeMode = "restore";
    }
    selectMode(activeMode);
  } catch (_error) {
    availableEngineCount = 0;
    seedReady = false;
    restoreTab.disabled = true;
    generateTab.disabled = true;
    localState.lastChild.textContent = "Local models unavailable";
    setBusy(false);
  }
}

function setBusy(isBusy) {
  busy = isBusy;
  generateButton.disabled = isBusy || availableEngineCount === 0;
  restoreButton.disabled = isBusy || !seedReady || uploadInput.files.length === 0;
  generateButton.querySelector(".button-label").textContent = isBusy
    ? "Generating…"
    : "Generate video";
  restoreButton.querySelector(".button-label").textContent = isBusy
    ? "Restoring…"
    : "Restore video";
  restoreTab.disabled = isBusy || !seedReady;
  generateTab.disabled = isBusy || availableEngineCount === 0;
}

function showProgress(detail, progress = 1) {
  errorPanel.hidden = true;
  resultPanel.hidden = true;
  progressPanel.hidden = false;
  progressKicker.textContent =
    activeMode === "restore" ? "RESTORING LOCALLY" : "GENERATING LOCALLY";
  progressTitle.textContent = detail;
  const percent = Math.max(1, Math.min(100, Number(progress) || 1));
  progressNumber.textContent = `${percent}%`;
  progressBar.style.width = `${percent}%`;
}

function showError(message) {
  clearTimeout(pollTimer);
  progressPanel.hidden = true;
  resultPanel.hidden = true;
  errorPanel.hidden = false;
  errorMessage.textContent = message;
  setBusy(false);
}

function showResult(data) {
  clearTimeout(pollTimer);
  progressPanel.hidden = true;
  errorPanel.hidden = true;
  resultPanel.hidden = false;
  resultTitle.textContent =
    activeMode === "restore" ? "Your restored video is ready." : "Your scene is alive.";
  resultVideo.src = data.video_url;
  downloadLink.href = data.video_url;
  downloadLink.download =
    data.filename || (activeMode === "restore" ? "seedvr2-restored.mp4" : "generated-video.mp4");
  setBusy(false);
  resultVideo.play().catch(() => {});
}

async function pollStatus(promptId) {
  try {
    const response = await fetch(`/api/status/${encodeURIComponent(promptId)}`, {
      cache: "no-store",
    });
    const data = await response.json();
    if (!response.ok) throw new Error(data.error || "Could not read processing status.");

    if (data.status === "completed") {
      showResult(data);
      return;
    }
    if (data.status === "error") {
      showError(data.detail || "Local processing failed.");
      return;
    }
    showProgress(data.detail || "The local GPU is working…", data.progress);
    pollTimer = setTimeout(() => pollStatus(promptId), 1600);
  } catch (error) {
    showError(error.message);
  }
}

generateForm.addEventListener("submit", async (event) => {
  event.preventDefault();
  const prompt = promptInput.value.trim();
  if (!prompt) {
    promptInput.focus();
    return;
  }

  const formData = new FormData(generateForm);
  setBusy(true);
  showProgress("Sending your scene to the local GPU…", 1);

  try {
    const response = await fetch("/api/generate", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        prompt,
        preset: formData.get("preset"),
        engine: formData.get("engine"),
      }),
    });
    const data = await response.json();
    if (!response.ok) throw new Error(data.error || "Could not start generation.");
    pollStatus(data.prompt_id);
  } catch (error) {
    showError(error.message);
  }
});

restoreForm.addEventListener("submit", async (event) => {
  event.preventDefault();
  if (!uploadInput.files.length) {
    uploadInput.click();
    return;
  }
  setBusy(true);
  showProgress("Uploading your clip to the local SeedVR2 worker…", 1);

  try {
    const response = await fetch("/api/restore", {
      method: "POST",
      body: new FormData(restoreForm),
    });
    const data = await response.json();
    if (!response.ok) throw new Error(data.error || "Could not start restoration.");
    pollStatus(data.prompt_id);
  } catch (error) {
    showError(error.message);
  }
});

function updateUploadLabel() {
  const file = uploadInput.files[0];
  uploadZone.classList.toggle("has-file", Boolean(file));
  uploadTitle.textContent = file ? file.name : "Choose a video to restore";
  uploadDetail.textContent = file
    ? `${(file.size / 1024 / 1024).toFixed(1)} MB · ready for a private local upload`
    : "MP4, MOV, MKV, WEBM, or AVI · up to 256 MB and 321 frames";
  setBusy(busy);
}

uploadInput.addEventListener("change", updateUploadLabel);
["dragenter", "dragover"].forEach((eventName) => {
  uploadZone.addEventListener(eventName, (event) => {
    event.preventDefault();
    uploadZone.classList.add("dragging");
  });
});
["dragleave", "drop"].forEach((eventName) => {
  uploadZone.addEventListener(eventName, (event) => {
    event.preventDefault();
    uploadZone.classList.remove("dragging");
  });
});
uploadZone.addEventListener("drop", (event) => {
  const videos = [...event.dataTransfer.files].filter((file) =>
    file.type.startsWith("video/"),
  );
  if (videos.length) {
    const transfer = new DataTransfer();
    transfer.items.add(videos[0]);
    uploadInput.files = transfer.files;
    updateUploadLabel();
  }
});

exampleButton.addEventListener("click", () => {
  promptInput.value = examplePrompt;
  promptInput.focus();
});
retryButton.addEventListener("click", () => {
  errorPanel.hidden = true;
  activeMode === "restore" ? uploadInput.focus() : promptInput.focus();
});
newButton.addEventListener("click", () => {
  resultVideo.pause();
  resultVideo.removeAttribute("src");
  resultVideo.load();
  resultPanel.hidden = true;
  activeMode === "restore" ? uploadInput.focus() : promptInput.focus();
  window.scrollTo({ top: 0, behavior: "smooth" });
});
promptInput.addEventListener("keydown", (event) => {
  if ((event.ctrlKey || event.metaKey) && event.key === "Enter") {
    generateForm.requestSubmit();
  }
});
engineInputs.forEach((input) => {
  input.addEventListener("change", () => selectEngine(input.value));
});
restoreTab.addEventListener("click", () => selectMode("restore"));
generateTab.addEventListener("click", () => selectMode("generate"));

selectEngine(activeEngine);
setBusy(false);
refreshEngines();
