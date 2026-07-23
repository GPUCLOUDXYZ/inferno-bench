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

let pollTimer = null;

const examplePrompt =
  "A tiny red paper airplane glides across a sunlit studio table. The camera follows at table height as it lifts gently into the air, cinematic soft shadows, realistic paper texture. A quiet airy whoosh and soft room ambience.";

advancedLink.href = `${window.location.protocol}//${window.location.hostname}:8188`;

function setBusy(isBusy) {
  generateButton.disabled = isBusy;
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

  const preset = new FormData(form).get("preset");
  setBusy(true);
  showProgress("Sending your scene to the local GPU…", 1);

  try {
    const response = await fetch("/api/generate", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ prompt, preset }),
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
