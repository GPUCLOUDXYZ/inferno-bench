const form = document.querySelector("#generate-form");
const promptInput = document.querySelector("#prompt");
const generateButton = document.querySelector("#generate-button");
const exampleButton = document.querySelector("#example-button");
const progressPanel = document.querySelector("#progress-panel");
const progressTitle = document.querySelector("#progress-title");
const progressNumber = document.querySelector("#progress-number");
const progressBar = document.querySelector("#progress-bar");
const resultPanel = document.querySelector("#result-panel");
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

let pollTimer = null;
let activeEngine = "wan";
let availableEngineCount = 0;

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

async function refreshEngines() {
  try {
    const response = await fetch("/api/health", { cache: "no-store" });
    const data = await response.json();
    const engines = data.engines || {};
    let availableCount = 0;

    engineInputs.forEach((input) => {
      const available = Boolean(engines[input.value]?.available);
      input.disabled = !available;
      input.closest("label").classList.toggle("unavailable", !available);
      if (available) availableCount += 1;
    });

    const selected = engineInputs.find((input) => input.checked && !input.disabled);
    const fallback = selected || engineInputs.find((input) => !input.disabled);
    if (fallback) {
      fallback.checked = true;
      selectEngine(fallback.value);
    }
    localState.lastChild.textContent =
      availableCount === 1 ? "1 local engine ready" : `${availableCount} local engines ready`;
    availableEngineCount = availableCount;
    setBusy(false);
    advancedLink.hidden = !engines.sulphur?.available;
  } catch (_error) {
    availableEngineCount = 0;
    setBusy(false);
    localState.lastChild.textContent = "Local engines unavailable";
  }
}

function setBusy(isBusy) {
  generateButton.disabled = isBusy || availableEngineCount === 0;
  generateButton.querySelector(".button-label").textContent = isBusy
    ? "Generating…"
    : "Generate video";
}

function showProgress(detail, progress = 1) {
  errorPanel.hidden = true;
  resultPanel.hidden = true;
  progressPanel.hidden = false;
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
  resultVideo.src = data.video_url;
  downloadLink.href = data.video_url;
  downloadLink.download = data.filename || "sulphur-video.mp4";
  setBusy(false);
  resultVideo.play().catch(() => {});
}

async function pollStatus(promptId) {
  try {
    const response = await fetch(`/api/status/${encodeURIComponent(promptId)}`, {
      cache: "no-store",
    });
    const data = await response.json();
    if (!response.ok) throw new Error(data.error || "Could not read render status.");

    if (data.status === "completed") {
      showResult(data);
      return;
    }
    if (data.status === "error") {
      showError(data.detail || "Generation failed.");
      return;
    }
    showProgress(data.detail || "Rendering your video locally…", data.progress);
    pollTimer = setTimeout(() => pollStatus(promptId), 1600);
  } catch (error) {
    showError(error.message);
  }
}

form.addEventListener("submit", async (event) => {
  event.preventDefault();
  const prompt = promptInput.value.trim();
  if (!prompt) {
    promptInput.focus();
    return;
  }

  const formData = new FormData(form);
  const preset = formData.get("preset");
  const engine = formData.get("engine");
  setBusy(true);
  showProgress("Sending your scene to the local GPU…", 1);

  try {
    const response = await fetch("/api/generate", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ prompt, preset, engine }),
    });
    const data = await response.json();
    if (!response.ok) throw new Error(data.error || "Could not start generation.");
    pollStatus(data.prompt_id);
  } catch (error) {
    showError(error.message);
  }
});

exampleButton.addEventListener("click", () => {
  promptInput.value = examplePrompt;
  promptInput.focus();
});

retryButton.addEventListener("click", () => {
  errorPanel.hidden = true;
  promptInput.focus();
});

newButton.addEventListener("click", () => {
  resultVideo.pause();
  resultVideo.removeAttribute("src");
  resultVideo.load();
  resultPanel.hidden = true;
  promptInput.focus();
  window.scrollTo({ top: 0, behavior: "smooth" });
});

promptInput.addEventListener("keydown", (event) => {
  if ((event.ctrlKey || event.metaKey) && event.key === "Enter") {
    form.requestSubmit();
  }
});

engineInputs.forEach((input) => {
  input.addEventListener("change", () => selectEngine(input.value));
});

selectEngine(activeEngine);
setBusy(false);
refreshEngines();
