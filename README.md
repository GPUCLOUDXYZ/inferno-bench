<div align="center">

# Sulphur

### Local AI text-to-video generation—with sound—in one clean browser UI.

Run **Sulphur-2-base + LTX-2.3 + ComfyUI** on your own NVIDIA GPU.<br>
Write a scene, click one button, and receive a playable MP4 with generated audio.

[![Release](https://img.shields.io/github/v/release/GPUCLOUDXYZ/sulphur?style=flat-square&color=e8e849)](https://github.com/GPUCLOUDXYZ/sulphur/releases)
[![Linux](https://img.shields.io/badge/Linux-Debian%20%7C%20Ubuntu-11100e?style=flat-square&logo=linux&logoColor=white)](#requirements)
[![NVIDIA CUDA](https://img.shields.io/badge/NVIDIA-CUDA-76B900?style=flat-square&logo=nvidia&logoColor=white)](#requirements)
[![Local AI](https://img.shields.io/badge/inference-local--first-e8e849?style=flat-square&labelColor=11100e)](#how-it-works)

**[Install](#one-command-install) · [Test the UI](#your-first-video) · [Commands](#everyday-commands) · [Troubleshooting](#troubleshooting)**

</div>

![Sulphur local AI text-to-video web interface](docs/ui-preview.png)

## What is Sulphur?

Sulphur is a self-hosted, local AI video generator for Linux. It packages a
tested **Sulphur-2 text-to-video workflow**, generated stereo audio, a minimal
web interface, and the full ComfyUI node editor into one reproducible installer.

It is designed for creators, AI filmmakers, developers, and researchers who
want local generative video without wiring ComfyUI nodes by hand.

| | |
|---|---|
| **Input** | Natural-language scene description |
| **Output** | H.264 MP4 with stereo AAC audio |
| **Simple UI** | `http://YOUR-PC-IP:8088` |
| **ComfyUI** | `http://YOUR-PC-IP:8188` |
| **Inference** | Local NVIDIA CUDA GPU |
| **Model stack** | Sulphur-2-base, LTX-2.3, Gemma 3 12B |
| **Release** | `v1.0.2` |

### Why use it?

- **One-command setup:** dependencies, ComfyUI, models, workflow, and services.
- **Actually beginner-friendly:** prompt box, progress, playback, and download.
- **Local-first generation:** your prompts and rendered video stay on the host.
- **Text-to-video with audio:** describe visuals, ambience, effects, or dialogue.
- **Reproducible:** pinned versions and SHA-256 checks for all model files.
- **Resumable:** interrupted multi-gigabyte downloads continue on the next run.
- **Two quality modes:** quick Draft testing or Standard upscale/refinement.
- **Advanced when needed:** open the same pipeline in ComfyUI.

## One-command install

> [!IMPORTANT]
> You need Debian/Ubuntu, a working NVIDIA driver, roughly 16 GB VRAM, 28 GB
> system RAM plus swap, and 65 GiB free disk space. The model download is about
> 43 GB.

Paste this single Bash command into a terminal:

```bash
curl -fsSL https://raw.githubusercontent.com/GPUCLOUDXYZ/sulphur/main/bootstrap.sh | sh
```

That is the whole setup. The bootstrap downloads the pinned `v1.0.2` release,
checks your GPU, memory, and free space without changing the machine, then asks
for your administrator password and starts installation.

The installer is safe to run again. Existing verified models are skipped, and
unfinished `.part` downloads resume.

### Prefer separate steps?

```bash
git clone https://github.com/GPUCLOUDXYZ/sulphur.git
cd sulphur
./install.sh --check
sudo ./install.sh
```

The separate steps install the current branch. The streamed command above uses
the pinned release declared in `bootstrap.sh`.

### Store models on another disk

The default data root is `/var/lib/glass`. To use a different mounted disk:

```bash
sudo env SULPHUR_DATA_ROOT=/mnt/large-disk/sulphur ./install.sh
```

Use an absolute path without spaces and keep at least 65 GiB free there.

## Requirements

The verified system used:

| Component | Verified configuration |
|---|---|
| OS | Debian Linux with systemd |
| GPU | NVIDIA RTX 5060 Ti |
| VRAM | 16 GB |
| RAM | 30 GB |
| Swap | 32 GB |
| Driver | NVIDIA `610.43.02` |

Other modern NVIDIA GPUs can work, but this exact repository was tested on the
configuration above.

Before installing, confirm the driver:

```bash
nvidia-smi
```

Then inspect memory, swap, and disk:

```bash
free -h
swapon --show
df -h /var/lib/glass
```

It is fine if `/var/lib/glass` does not exist yet. The installer creates it.
The NVIDIA driver itself is intentionally not installed automatically because
the correct driver procedure depends on the GPU and Linux distribution.

## Your first video

When installation finishes, print the LAN addresses:

```bash
sulphurctl status
```

Open the **Simple UI** address on this PC or another device connected to the
same trusted network:

```text
http://YOUR-PC-IP:8088
```

Then:

1. Click **Use an example**, or paste the prompt below.
2. Leave **Draft** selected.
3. Click **Generate video**.
4. Keep the browser tab open while the model runs.
5. Play or download the finished MP4.

Try this prompt:

> A tiny red paper airplane glides across a sunlit studio table. The camera
> follows at table height as it lifts gently into the air. Cinematic soft
> shadows, realistic paper texture, a quiet airy whoosh, and subtle room
> ambience.

Strong text-to-video prompts describe:

- the subject and its actions;
- camera position and movement;
- lighting, color, and visual style;
- scene changes over time;
- sound effects, ambience, music, or dialogue.

### What success looks like

The page moves through loading and sampling progress, then displays:

- an embedded video player;
- a **Download video** link;
- a short H.264 MP4;
- a 48 kHz stereo AAC audio track.

Generated files are also saved under:

```text
DATA_ROOT/workspace/ComfyUI/output/SulphurUI/
```

With the default configuration, `DATA_ROOT` is `/var/lib/glass`.

## Draft vs. Standard

| Preset | Output | Pipeline | Use it for |
|---|---|---|---|
| **Draft** | 1 sec · 512×320 · 24 FPS | One sampling pass | Prompt experiments and first tests |
| **Standard** | 2 sec · 768×512 · 24 FPS | Spatial upscale + refinement | Better final detail |

Always confirm Draft works before trying Standard.

### Expected speed on a 16 GB GPU

Sulphur-2 is larger than 16 GB VRAM, so ComfyUI dynamically moves weights
between storage, system RAM, and GPU memory.

On the verified host:

- the first cold generation took roughly **10–15 minutes**;
- a later warm Draft took roughly **one minute**;
- restarting ComfyUI makes the next model load cold again;
- storage speed strongly affects cold-start time.

Low GPU activity during the first few minutes can simply mean model weights are
being read from disk.

## How it works

```mermaid
flowchart LR
    A["Your prompt"] --> B["Sulphur simple UI<br/>port 8088"]
    B --> C["ComfyUI API<br/>port 8188"]
    C --> D["Gemma prompt encoding"]
    D --> E["Sulphur-2 / LTX-2.3<br/>CUDA generation"]
    E --> F["H.264 video + AAC audio"]
    F --> G["Play or download"]
```

The browser UI submits a pinned API workflow to a local ComfyUI backend.
ComfyUI encodes the prompt with Gemma, generates video and audio with
Sulphur-2/LTX-2.3, saves the result, and returns it to the browser. No hosted
generation API is required after installation.

## Everyday commands

The installer adds `sulphurctl` to `/usr/local/bin`.

| Command | Purpose |
|---|---|
| `sulphurctl status` | Show LAN addresses and service status |
| `sulphurctl doctor` | Check services, HTTP, GPU, and model discovery |
| `sudo sulphurctl stop` | Stop Sulphur and release GPU/RAM |
| `sudo sulphurctl start` | Start both services |
| `sudo sulphurctl restart` | Restart both services |
| `sudo sulphurctl logs` | Follow live backend and UI logs |

Press `Ctrl+C` to stop watching logs. It does not stop Sulphur.

## Advanced ComfyUI

The full node editor is available at:

```text
http://YOUR-PC-IP:8188
```

Open the workflow:

```text
Sulphur-2 T2V (16GB test)
```

The advanced editor is optional. The simple UI already uses the tested API form
of that workflow.

## What the installer changes

It installs:

```text
Repository
├── install.sh                  setup and validation
├── sulphurctl                  service control and diagnostics
├── ui/                         simple browser application
├── workflows/                  UI and API workflows
├── systemd/                    service templates
└── checksums/                  model SHA-256 manifest

/var/lib/glass/
├── models/sulphur-2/           model weights
├── workspace/ComfyUI/          backend, Python environment, outputs
└── cache/                      package/download caches

/var/cache/glass/cuda/          hot CUDA compilation cache
/etc/systemd/system/            Sulphur service units
```

The model weights are downloaded during installation and are not committed to
this Git repository.

## Model manifest

| Component | Size | Source |
|---|---:|---|
| Sulphur mixed-FP8 checkpoint | 29.16 GB | [SulphurAI/Sulphur-2-base](https://huggingface.co/SulphurAI/Sulphur-2-base) |
| LTX-2.3 distilled LoRA | 2.74 GB | [Comfy-Org/ltx-2.3](https://huggingface.co/Comfy-Org/ltx-2.3) |
| Gemma abliterated LoRA | 628 MB | [Comfy-Org/ltx-2](https://huggingface.co/Comfy-Org/ltx-2) |
| Gemma 3 12B FP4 text encoder | 9.45 GB | [Comfy-Org/ltx-2](https://huggingface.co/Comfy-Org/ltx-2) |
| LTX-2.3 spatial upscaler | 996 MB | [Lightricks/LTX-2.3](https://huggingface.co/Lightricks/LTX-2.3) |

Exact filenames, URLs, package versions, and Git revisions are pinned in
`install.sh`. Expected hashes live in `checksums/SHA256SUMS`.

## Troubleshooting

### The installation was interrupted

Run it again:

```bash
sudo ./install.sh
```

Large files resume from `.part` downloads. A completed model is never accepted
until its SHA-256 hash matches.

### The UI does not open

```bash
sulphurctl doctor
sudo journalctl -u sulphur-ui.service -n 100 --no-pager
sudo journalctl -u sulphur-comfyui.service -n 100 --no-pager
```

If local checks pass but another device cannot connect, inspect the host
firewall and confirm both devices are on the same LAN.

### PyTorch says CUDA is unavailable

First confirm:

```bash
nvidia-smi
```

Then test the installed Python environment:

```bash
/var/lib/glass/workspace/ComfyUI/.venv/bin/python -c \
  'import torch; print(torch.__version__, torch.version.cuda, torch.cuda.is_available())'
```

The final value must be `True`. If it is `False`, fix the NVIDIA driver and
reboot.

### Triton reports `Python.h: No such file or directory`

Run the installer again. It installs `python3-dev`, which provides the active
Python development header.

### Out-of-memory error

- Close games and other GPU applications.
- Use Draft.
- Confirm swap with `swapon --show`.
- Keep `--lowvram --reserve-vram 1` in the backend service.
- GPUs below roughly 16 GB VRAM may not run this workflow.

### Generation seems frozen

```bash
sudo sulphurctl logs
```

Cold loading can spend several minutes reading model files while GPU use is
low. Wait for an explicit error before interrupting the process.

## FAQ

### Can Sulphur-2 run locally?

Yes. This repository installs a local Sulphur-2 text-to-video pipeline for an
NVIDIA CUDA GPU. It was verified on a 16 GB RTX 5060 Ti using low-VRAM model
offload.

### Does the generated video include audio?

Yes. The workflow jointly generates video and stereo audio, then packages them
as H.264 and AAC in an MP4 container.

### Do I need to understand ComfyUI?

No. The simple UI is enough for prompting, progress, playback, and download.
ComfyUI remains available for advanced workflow editing.

### Is generation private?

Inference runs on the local machine. Installation still needs internet access
to download code, Python packages, and model files.

### Can I use a GPU with less than 16 GB VRAM?

Possibly, but this configuration is not verified below roughly 16 GB and may
fail with an out-of-memory error.

## Security

The two LAN pages have no login or password.

- Use them only on a trusted home or office network.
- Do not expose ports `8088` or `8188` to the public internet.
- Do not port-forward those ports on your router.

## License and responsible use

Sulphur-2 is derived from LTX-2.3 and is governed by the model repositories'
licenses and acceptable-use rules. Review the current
[Sulphur-2 model page](https://huggingface.co/SulphurAI/Sulphur-2-base) and
[LTX-2.3 license](https://huggingface.co/Lightricks/LTX-2.3) before commercial
use or redistribution.

This repository contains installer code, UI code, service definitions, and
workflows. It does not redistribute model weights.

---

<div align="center">

**Local AI video generation should feel like using a tool—not assembling one.**

If this repository helps you, consider starring it so other local-AI creators
can find it.

</div>
