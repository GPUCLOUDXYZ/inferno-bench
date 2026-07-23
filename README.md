# Sulphur

Local text-to-video generation with
[Sulphur-2-base](https://huggingface.co/SulphurAI/Sulphur-2-base), a simple
browser UI, and ComfyUI.

**Repository version:** `1.0.0`

After installation you type a scene into a web page, click **Generate video**,
wait for the local NVIDIA GPU, then play or download the result.

## What you get

- A beginner-friendly text box at `http://YOUR-PC-IP:8088`
- Text-to-video with generated sound
- Live generation progress
- Browser playback and MP4 download
- A fast Draft mode and a higher-quality Standard mode
- The complete ComfyUI editor at `http://YOUR-PC-IP:8188`
- Automatic startup after reboot
- Resumable downloads with SHA-256 verification

Nothing is sent to a hosted generation API. The model runs on your computer.
The installer does download software and model files from GitHub, PyPI, and
Hugging Face.

## Read this before installing

This is a large model. The tested computer had:

- Debian Linux
- NVIDIA RTX 5060 Ti
- 16 GB VRAM
- 30 GB system RAM
- 32 GB swap
- NVIDIA driver `610.43.02`

You should have:

- Debian or Ubuntu with `systemd`
- A modern NVIDIA GPU with about **16 GB VRAM or more**
- A working NVIDIA driver
- About **28 GB RAM or more**, plus swap
- At least **65 GiB free disk space**
- A reliable internet connection for a **43 GB download**

The installer does not install an NVIDIA driver for you.

### Check the NVIDIA driver

Open a terminal and run:

```bash
nvidia-smi
```

You should see a table containing your GPU name. If the command is missing or
reports an error, install the correct NVIDIA driver and reboot before
continuing.

### Check memory, swap, and disk

```bash
free -h
swapon --show
df -h /var/lib/glass
```

It is okay if `/var/lib/glass` does not exist yet. The installer creates it.

## Quick installation

Open a terminal in this repository:

```bash
cd sulphur
```

Run the safe, read-only check:

```bash
./install.sh --check
```

If it says the checks passed, install everything:

```bash
sudo ./install.sh
```

That is the complete installation command. It is safe to run it again if a
download or installation is interrupted.

The installer:

1. Installs Git, curl, FFmpeg, build tools, and Python development files.
2. Installs a tested ComfyUI revision.
3. Creates an isolated Python environment.
4. Installs the tested PyTorch and CUDA packages.
5. Runs a real CUDA calculation to confirm the GPU works.
6. Downloads five model files.
7. Checks every model against the included SHA-256 manifest.
8. Installs the workflow and browser UI.
9. Creates and enables two system services.
10. Waits for both web pages and checks that ComfyUI sees the model.

The process can take a long time because the model download is about 43 GB.

### Installing on another disk

The default data directory is `/var/lib/glass`. To use another mounted disk,
set `SULPHUR_DATA_ROOT` on the install command:

```bash
sudo env SULPHUR_DATA_ROOT=/mnt/large-disk/sulphur ./install.sh
```

Use an absolute path without spaces. Keep at least 65 GiB free there.

## Your first UI test

When the installer finishes, it prints two addresses. You can print them again
at any time:

```bash
sulphurctl status
```

### 1. Open the simple page

On this PC or another device connected to the same trusted network, open:

```text
http://YOUR-PC-IP:8088
```

Replace `YOUR-PC-IP` with the address printed by `sulphurctl status`.

### 2. Enter a prompt

Click **Use an example**, or paste this:

> A tiny red paper airplane glides across a sunlit studio table. The camera
> follows at table height as it lifts gently into the air. Cinematic soft
> shadows, realistic paper texture, a quiet airy whoosh, and subtle room
> ambience.

Good prompts mention:

- the main subject;
- what moves and how;
- how the camera moves;
- lighting and visual style;
- sounds or dialogue.

### 3. Choose Draft

Use **Draft** for the first test:

- 1 second
- 512×320
- 24 FPS
- one sampling pass

Click **Generate video** and leave the browser tab open.

### 4. Be patient on the first run

The model is larger than a 16 GB GPU, so ComfyUI moves weights between disk,
RAM, and VRAM.

On the tested machine:

- the first cold render took about 10–15 minutes;
- a later warm Draft took about one minute;
- restarting the backend makes the next generation cold again.

A progress message with low GPU use can still mean model files are loading from
disk. Do not stop the service unless the UI reports an error.

### 5. Confirm success

When generation finishes, the page shows:

- a playable video;
- a **Download video** link;
- an MP4 containing H.264 video and stereo AAC audio.

Generated videos are stored under:

```text
DATA_ROOT/workspace/ComfyUI/output/SulphurUI/
```

With the default installation, `DATA_ROOT` is `/var/lib/glass`.

## Draft versus Standard

| Preset | Output | Pipeline | Best for |
|---|---|---|---|
| Draft | 1 sec, 512×320, 24 FPS | One pass | Testing prompts quickly |
| Standard | 2 sec, 768×512, 24 FPS | Upscale plus refinement | Better final quality |

Standard takes longer and uses more resources. Always prove that Draft works
first.

## Everyday commands

The installer places `sulphurctl` in `/usr/local/bin`.

Show addresses and service status:

```bash
sulphurctl status
```

Run a complete health check:

```bash
sulphurctl doctor
```

Stop Sulphur and release GPU/RAM:

```bash
sudo sulphurctl stop
```

Start it again:

```bash
sudo sulphurctl start
```

Restart both services:

```bash
sudo sulphurctl restart
```

Follow live logs:

```bash
sudo sulphurctl logs
```

Press `Ctrl+C` to stop watching logs. This does not stop Sulphur.

## Advanced ComfyUI editor

Open:

```text
http://YOUR-PC-IP:8188
```

The installed workflow is named:

```text
Sulphur-2 T2V (16GB test)
```

The advanced editor is optional. The simple page already submits the same
tested API workflow.

## File locations

Repository:

```text
this sulphur directory
├── install.sh
├── sulphurctl
├── ui/
├── workflows/
├── systemd/
└── checksums/
```

Default installed data:

```text
/var/lib/glass/
├── models/sulphur-2/       model weights
├── workspace/ComfyUI/      backend, Python environment, and outputs
└── cache/                  download and package caches
```

Hot CUDA compilation cache:

```text
/var/cache/glass/cuda/
```

Installed services:

```text
/etc/systemd/system/sulphur-comfyui.service
/etc/systemd/system/sulphur-ui.service
```

## Model files

| Component | Approximate size | Source |
|---|---:|---|
| Sulphur mixed-FP8 checkpoint | 29.16 GB | [SulphurAI/Sulphur-2-base](https://huggingface.co/SulphurAI/Sulphur-2-base) |
| LTX-2.3 distilled LoRA | 2.74 GB | [Comfy-Org/ltx-2.3](https://huggingface.co/Comfy-Org/ltx-2.3) |
| Gemma abliterated LoRA | 628 MB | [Comfy-Org/ltx-2](https://huggingface.co/Comfy-Org/ltx-2) |
| Gemma 3 12B FP4 text encoder | 9.45 GB | [Comfy-Org/ltx-2](https://huggingface.co/Comfy-Org/ltx-2) |
| LTX-2.3 spatial upscaler | 996 MB | [Lightricks/LTX-2.3](https://huggingface.co/Lightricks/LTX-2.3) |

Exact filenames, URLs, and versions are pinned in `install.sh`. Expected hashes
are in `checksums/SHA256SUMS`.

## Troubleshooting

### `nvidia-smi` does not work

The NVIDIA driver is missing, broken, or needs a reboot. Fix that before running
the installer. This repository intentionally does not automate driver
installation because the correct procedure depends on the GPU and Linux
distribution.

### The installer was interrupted

Run it again:

```bash
sudo ./install.sh
```

Model downloads are stored as `.part` files and resume. Completed models are
accepted only if their SHA-256 hashes match.

### The UI does not open

First run:

```bash
sulphurctl doctor
```

Then inspect logs:

```bash
sudo journalctl -u sulphur-ui.service -n 100 --no-pager
sudo journalctl -u sulphur-comfyui.service -n 100 --no-pager
```

If the services work locally but another device cannot connect, check the
computer's firewall and confirm both devices are on the same network.

### The UI says ComfyUI is unavailable

```bash
sudo systemctl restart sulphur-comfyui.service
curl http://127.0.0.1:8188/system_stats
```

### Triton reports `Python.h: No such file or directory`

Run the installer again. It installs the current `python3-dev` package, which
provides the required development header.

### CUDA is unavailable in PyTorch

```bash
/var/lib/glass/workspace/ComfyUI/.venv/bin/python -c \
  'import torch; print(torch.__version__, torch.version.cuda, torch.cuda.is_available())'
```

If the final value is `False`, fix the NVIDIA driver and reboot.

If you installed to a custom data directory, adjust the path in that command.

### Out-of-memory error

- Close games and other GPU applications.
- Start with Draft.
- Confirm swap is enabled with `swapon --show`.
- Keep the `--lowvram --reserve-vram 1` service settings.
- A GPU with less than about 16 GB VRAM may not run this workflow.

### Generation appears stuck

Use:

```bash
sudo sulphurctl logs
```

During a cold run the process can spend several minutes reading model weights
while GPU utilization is low. Look for an explicit error before interrupting
it.

## Security

The web pages have no login or password.

- Use them only on a trusted home or office LAN.
- Do not expose ports `8088` or `8188` to the public internet.
- Do not port-forward those ports on the router.

## Licensing

Sulphur-2 is derived from LTX-2.3 and is subject to the model repositories'
licenses and acceptable-use rules. Review the current
[Sulphur-2 model page](https://huggingface.co/SulphurAI/Sulphur-2-base) and
[LTX-2.3 license](https://huggingface.co/Lightricks/LTX-2.3) before commercial
use or redistribution.

This repository does not bundle model weights; it only downloads the exact
files needed by the local workflow.
