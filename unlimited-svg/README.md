# Unlimited-SVG

Upload a PNG, JPEG, or WebP, watch the vector preview build, and download the
editable SVG. This standalone browser lab shows conversion time, time to first
token, decode speed, and peak PyTorch-allocated VRAM.

## Install

Use x86-64 Debian or Ubuntu with systemd 247 or later and a BF16-capable NVIDIA
GPU with a driver compatible with CUDA 12.8. Plan for 16 GiB VRAM, 24 GiB RAM,
and 24 GiB of free storage. Model weights account for about 6.7 GB of downloads.

From the repository root, check the machine and install the service.

```bash
./install-unlimited-svg.sh --check
sudo ./install-unlimited-svg.sh
```

The installer defaults to GPU index `0` as shown by `nvidia-smi`. It stores the
isolated runtime and model under `/var/lib/glass`. To select another GPU or
storage volume, pass the same environment settings to both commands.

```bash
SULPHUR_DATA_ROOT=/mnt/ai UNLIMITED_SVG_GPU=1 ./install-unlimited-svg.sh --check
sudo env SULPHUR_DATA_ROOT=/mnt/ai UNLIMITED_SVG_GPU=1 ./install-unlimited-svg.sh
```

## Open the lab

Print the private browser link on the host and open it in your browser. If
you changed `SULPHUR_DATA_ROOT`, substitute that path in the command.

```bash
printf 'http://127.0.0.1:8192/#%s\n' "$(sudo cat /var/lib/glass/workspace/Unlimited-SVG/access-token)"
```

For a remote GPU host, first forward port 8192 over SSH from the computer
running the browser. Then open the same loopback link on that computer.

```bash
ssh -N -L 8192:127.0.0.1:8192 user@gpu-host
```

Select an image up to 12 MiB and 25 megapixels. The source appears immediately
and the SVG preview updates as the model emits complete elements. Use **Stop**
to cancel or **Download SVG** after the conversion completes. The download
keeps supported SVG elements and strips inline styles, scripts, and external
references.

Check readiness and manage the service with these commands.

```bash
curl -fsS http://127.0.0.1:8192/health
systemctl status sulphur-unlimited-svg.service
sudo journalctl -u sulphur-unlimited-svg.service -f
sudo systemctl stop sulphur-unlimited-svg.service
sudo systemctl start sulphur-unlimited-svg.service
```

## Benchmark

The runtime uses BF16, greedy decoding, a 2048 × 2048 input canvas, and Baidu's
30,000-token cap. The installer verifies the model files by SHA-256 and pins
revision `b639846504cd82058351bd2db65da17c4a848b6c`.
[Baidu Unlimited-SVG model card](https://huggingface.co/baidu/Unlimited-SVG)

These are individual smoke tests from a 16 GB RTX 5060 Ti using PyTorch
2.10.0 with CUDA 12.8 and Transformers 4.46.3. Conversion time includes
preprocessing and inference.

| Trial | First token | Conversion | Decode speed | Peak VRAM |
|---|---:|---:|---:|---:|
| First request, 256 × 256 icon | 15.93 s | 18.63 s | 102.30 tok/s | 12.67 GiB |
| Warm request, 480 × 320 diagram | 0.65 s | 8.98 s | 101.10 tok/s | 12.67 GiB |

With the model warm, the diagram's first partial SVG appeared after 1.04 s
from file selection in a local Chromium session. The completed 843-token
SVG downloaded and parsed successfully.

A clean installation of this lab was also verified on the second RTX 5060 Ti.
The first diagram request showed a partial preview after 16.51 s and completed
in 24.38 s. Its downloaded SVG matched the earlier output byte for byte.
