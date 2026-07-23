<div align="center">

# InfernoBench

### Throw open models into the fire. Keep the ones that actually run.

An open-source model installation and benchmark lab with reproducible,
one-command local AI recipes. The first bench runs **Wan2.1-T2V-1.3B** and
**Sulphur-2 + LTX-2.3** in one browser studio.

[![Release](https://img.shields.io/github/v/release/GPUCLOUDXYZ/inferno-bench?style=flat-square&color=e8e849)](https://github.com/GPUCLOUDXYZ/inferno-bench/releases)
[![Linux](https://img.shields.io/badge/Linux-Debian%20%7C%20Ubuntu-11100e?style=flat-square&logo=linux&logoColor=white)](#requirements)
[![NVIDIA CUDA](https://img.shields.io/badge/NVIDIA-CUDA-76B900?style=flat-square&logo=nvidia&logoColor=white)](#requirements)
[![Wan2.1](https://img.shields.io/badge/Wan2.1-1.3B-e8e849?style=flat-square&labelColor=11100e)](https://huggingface.co/Wan-AI/Wan2.1-T2V-1.3B-Diffusers)

**[Start here](#start-here) · [README index](#readme-index) · [Install](#one-command-install) · [Troubleshooting](#troubleshooting)**

</div>

## Start here

Never installed a local AI model before? Follow these five steps:

1. Open a terminal on the Linux computer with your NVIDIA GPU.
2. Run `nvidia-smi`. If it shows your GPU, continue.
3. Start with **Wan2.1** unless you specifically need generated audio.
4. Paste the one-line Wan installer below and let it finish.
5. Run `sulphurctl status`, then open the displayed **Simple UI** address.

```bash
curl -fsSL https://raw.githubusercontent.com/GPUCLOUDXYZ/inferno-bench/main/bootstrap-wan.sh | sh
```

> [!TIP]
> Choose **Wan2.1 + Draft** for your first video. It is the smallest and fastest
> tested path. Choose **Sulphur-2** later when you want generated sound.

## README index

| I want to… | Go here |
|---|---|
| Understand the project | [What is InfernoBench?](#what-is-infernobench) |
| Decide between Wan2.1 and Sulphur-2 | [Which model should I choose?](#which-model-should-i-choose) |
| Check whether my computer is ready | [Requirements](#requirements) |
| Install Wan2.1 with one command | [Wan2.1 recommended install](#wan21-recommended-first-install) |
| Install Sulphur-2 with generated audio | [Sulphur-2 install](#sulphur-2-with-generated-audio) |
| Put models on a different disk | [Store models on another disk](#store-models-on-another-disk) |
| Generate my first video | [Your first video](#your-first-video) |
| Understand Draft and Standard | [Draft vs. Standard](#draft-vs-standard) |
| Start, stop, or inspect the services | [Everyday commands](#everyday-commands) |
| Use the ComfyUI node editor | [Advanced ComfyUI](#advanced-comfyui) |
| See exactly what gets installed | [What the installer changes](#what-the-installer-changes) |
| Fix an error or stalled generation | [Troubleshooting](#troubleshooting) |
| Read common answers | [FAQ](#faq) |
| Use the LAN UI safely | [Security](#security) |

![Sulphur local AI text-to-video web interface](docs/ui-preview.png)

## What is InfernoBench?

InfernoBench is a public, self-hosted model lab for Linux: tested installers,
pinned dependencies, hardware checks, real benchmark results, and simple local
interfaces. Its first complete recipe is **Sulphur Studio**, which puts the
efficient **Wan2.1 1.3B Diffusers pipeline** and the larger **Sulphur-2 ComfyUI
workflow** with generated stereo audio behind the same UI.

It is designed for creators, AI filmmakers, developers, and researchers who
want local generative video without wiring ComfyUI nodes by hand.

| | |
|---|---|
| **Input** | Natural-language scene description |
| **Output** | MP4 video; Sulphur-2 also generates stereo audio |
| **Simple UI** | `http://YOUR-PC-IP:8088` |
| **ComfyUI** | `http://YOUR-PC-IP:8188` |
| **Inference** | Local NVIDIA CUDA GPU |
| **Model choices** | Wan2.1-T2V-1.3B or Sulphur-2-base |
| **Release** | `v1.1.1` |

### Why use it?

- **One-command setup:** choose Wan2.1, Sulphur-2, or install both.
- **Consumer-GPU option:** Wan2.1 1.3B is designed for roughly 8 GB VRAM.
- **Actually beginner-friendly:** prompt box, progress, playback, and download.
- **Local-first generation:** your prompts and rendered video stay on the host.
- **Optional generated audio:** select Sulphur-2 when the clip needs sound.
- **Reproducible:** pinned versions and SHA-256 checks for all model files.
- **Resumable:** interrupted multi-gigabyte downloads continue on the next run.
- **Two quality modes:** quick Draft testing or a longer Standard render.
- **Advanced when needed:** Sulphur-2 still includes the full ComfyUI editor.

## Which model should I choose?

| Choose | Best for | Hardware target | Audio | Download |
|---|---|---:|---|---:|
| **Wan2.1** | First-time setup, faster tests, smaller GPUs | About 8 GB VRAM | No | About 29 GB |
| **Sulphur-2** | Higher-complexity workflows and generated sound | About 16 GB VRAM | Yes | About 43 GB |

If you are unsure, install Wan2.1 first. Both engines can be installed later
and selected from the same browser UI.

## One-command install

### Wan2.1 recommended first install

Wan2.1 needs Debian/Ubuntu, a working NVIDIA driver, about 8 GB VRAM, 16 GB
system RAM plus swap, and 38 GiB free disk space. Its download is about 29 GB.

Paste this single Bash command into a terminal:

```bash
curl -fsSL https://raw.githubusercontent.com/GPUCLOUDXYZ/inferno-bench/main/bootstrap-wan.sh | sh
```

That is the whole setup. The bootstrap downloads the pinned `v1.1.1` release,
checks your GPU, memory, and free space without changing the machine, then asks
for your administrator password and starts installation.

The installer is safe to run again. Existing verified models are skipped, and
unfinished Hugging Face downloads resume.

### Sulphur-2 with generated audio

Sulphur-2 needs roughly 16 GB VRAM, 28 GB RAM plus swap, 65 GiB free space, and
about 43 GB of downloads:

```bash
curl -fsSL https://raw.githubusercontent.com/GPUCLOUDXYZ/inferno-bench/main/bootstrap.sh | sh
```

You can run both commands to make both engines available in the same UI.

### Prefer separate steps?

```bash
git clone https://github.com/GPUCLOUDXYZ/inferno-bench.git
cd inferno-bench
./install-wan.sh --check
sudo ./install-wan.sh
```

The separate steps install the current branch. The streamed command above uses
the pinned release declared in `bootstrap.sh`.

### Store models on another disk

The default data root is `/var/lib/glass`. To use a different mounted disk:

```bash
sudo env SULPHUR_DATA_ROOT=/mnt/large-disk/sulphur ./install-wan.sh
```

Use an absolute path without spaces. Keep 38 GiB free for Wan2.1, 65 GiB for
Sulphur-2, or roughly 105 GiB for both complete stacks.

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

Wan2.1 is documented by its authors at about 8.19 GB VRAM. The current host has
16 GB, so both engines fit their intended configurations.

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
2. Choose **Wan2.1**.
3. Leave **Draft** selected.
4. Click **Generate video**.
5. Keep the browser tab open while the model runs.
6. Play or download the finished MP4.

Try this prompt:

> A tiny red paper airplane glides across a sunlit studio table. The camera
> follows at table height as it lifts gently into the air. Cinematic soft
> shadows, realistic paper texture, and smooth natural motion.

Strong text-to-video prompts describe:

- the subject and its actions;
- camera position and movement;
- lighting, color, and visual style;
- scene changes over time;
- visual style, atmosphere, and temporal changes.

Wan2.1 produces a silent MP4. Choose Sulphur-2 when you also want sound effects,
ambience, music, or dialogue.

### What success looks like

The page moves through loading and sampling progress, then displays:

- an embedded video player;
- a **Download video** link;
- a short MP4;
- a video download link;
- with Sulphur-2, a 48 kHz stereo AAC audio track.

Generated files are also saved under:

```text
DATA_ROOT/workspace/Wan2.1/output/
```

Sulphur-2 files remain under
`DATA_ROOT/workspace/ComfyUI/output/SulphurUI/`. With the default configuration,
`DATA_ROOT` is `/var/lib/glass`.

## Draft vs. Standard

| Engine | Preset | Output | Use it for |
|---|---|---|---|
| Wan2.1 | **Draft** | 2 sec · 512×320 · 16 FPS | Fast prompt tests |
| Wan2.1 | **Standard** | 5 sec · 832×480 · 16 FPS | The model's native 480p target |
| Sulphur-2 | **Draft** | 1 sec · 512×320 · 24 FPS | Audio/video prompt tests |
| Sulphur-2 | **Standard** | 2 sec · 768×512 · 24 FPS | Upscaled detail and audio |

Always confirm Draft works before trying Standard.

### Expected Wan2.1 speed on a 16 GB GPU

On the verified RTX 5060 Ti host with the model stored on external SSD:

- the first cold request took about **12 minutes**, including an 11-minute
  UMT5 text-encoder load;
- a later warm Draft completed in about **39 seconds**;
- the 20 warm denoising steps took roughly **28 seconds**;
- restarting `sulphur-wan.service` makes the next request cold again.

### Expected Sulphur-2 speed on a 16 GB GPU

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
    A["Your prompt"] --> B["Sulphur Studio<br/>port 8088"]
    B --> C{"Engine"}
    C -->|Wan2.1| D["Diffusers worker<br/>port 8190"]
    C -->|Sulphur-2| E["ComfyUI<br/>port 8188"]
    D --> F["Silent MP4"]
    E --> G["H.264 + AAC MP4"]
    F --> H["Play or download"]
    G --> H
```

The browser UI routes each job to either the native Wan Diffusers worker or the
pinned ComfyUI workflow. Both execute locally. No hosted generation API is
required after installation.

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
├── install-wan.sh              Wan2.1 Diffusers setup
├── wan/                        queued Wan generation backend
├── sulphurctl                  service control and diagnostics
├── ui/                         simple browser application
├── workflows/                  UI and API workflows
├── systemd/                    service templates
└── checksums/                  model SHA-256 manifest

/var/lib/glass/
├── models/sulphur-2/           model weights
├── models/Wan2.1-.../          pinned Diffusers model snapshot
├── workspace/ComfyUI/          backend, Python environment, outputs
├── workspace/Wan2.1/           Wan runtime and outputs
├── workspace/sulphur-ui/       shared browser UI runtime
└── cache/                      package/download caches

/var/cache/glass/cuda/          hot CUDA compilation cache
/etc/systemd/system/            Sulphur service units
```

The model weights are downloaded during installation and are not committed to
this Git repository.

## Model manifest

| Component | Size | Source |
|---|---:|---|
| Wan2.1 T2V 1.3B Diffusers snapshot | 28.9 GB | [Wan-AI/Wan2.1-T2V-1.3B-Diffusers](https://huggingface.co/Wan-AI/Wan2.1-T2V-1.3B-Diffusers) |
| Sulphur mixed-FP8 checkpoint | 29.16 GB | [SulphurAI/Sulphur-2-base](https://huggingface.co/SulphurAI/Sulphur-2-base) |
| LTX-2.3 distilled LoRA | 2.74 GB | [Comfy-Org/ltx-2.3](https://huggingface.co/Comfy-Org/ltx-2.3) |
| Gemma abliterated LoRA | 628 MB | [Comfy-Org/ltx-2](https://huggingface.co/Comfy-Org/ltx-2) |
| Gemma 3 12B FP4 text encoder | 9.45 GB | [Comfy-Org/ltx-2](https://huggingface.co/Comfy-Org/ltx-2) |
| LTX-2.3 spatial upscaler | 996 MB | [Lightricks/LTX-2.3](https://huggingface.co/Lightricks/LTX-2.3) |

The Wan snapshot is pinned to Hugging Face commit
`0fad780a534b6463e45facd96134c9f345acfa5b`. Sulphur filenames, URLs, versions,
and hashes are pinned in `install.sh` and `checksums/SHA256SUMS`.

## Troubleshooting

### The installation was interrupted

Run the installer for the engine you were adding:

```bash
sudo ./install-wan.sh
# or
sudo ./install.sh
```

Wan's pinned Hugging Face snapshot and Sulphur's `.part` files both resume.
Sulphur model files are not accepted until their SHA-256 hashes match.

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
# Wan2.1
/var/lib/glass/workspace/Wan2.1/.venv/bin/python -c \
  'import torch; print(torch.__version__, torch.version.cuda, torch.cuda.is_available())'

# Sulphur-2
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
- Do not submit Wan and Sulphur jobs at the same time.
- Wan uses CPU offload; Sulphur keeps `--lowvram --reserve-vram 1`.
- Wan targets roughly 8 GB VRAM; Sulphur targets roughly 16 GB.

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

### Can Wan2.1 run locally?

Yes. The Wan installer uses the native Diffusers pipeline with CPU offload.
The model authors report about 8.19 GB VRAM for the 1.3B model and recommend
480p for its most stable output.

### Does the generated video include audio?

It depends on the selected engine. Sulphur-2 jointly generates video and stereo
audio. Wan2.1-T2V-1.3B creates a silent video.

### Do I need to understand ComfyUI?

No. The simple UI is enough for prompting, progress, playback, and download.
ComfyUI remains available for advanced workflow editing.

### Is generation private?

Inference runs on the local machine. Installation still needs internet access
to download code, Python packages, and model files.

### Can I use a GPU with less than 16 GB VRAM?

Wan2.1 is the appropriate option for an 8–15 GB GPU. Sulphur-2 is not verified
below roughly 16 GB and may fail with an out-of-memory error.

## Security

The two LAN pages have no login or password.

- Use them only on a trusted home or office network.
- Do not expose ports `8088` or `8188` to the public internet.
- Do not port-forward those ports on your router.

## License and responsible use

Wan2.1-T2V-1.3B is Apache-2.0 licensed. Sulphur-2 is derived from LTX-2.3 and is
governed by the model repositories' licenses and acceptable-use rules. Review
the current
[Wan2.1 model page](https://huggingface.co/Wan-AI/Wan2.1-T2V-1.3B-Diffusers),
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
