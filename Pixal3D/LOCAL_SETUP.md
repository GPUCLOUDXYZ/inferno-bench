# Pixal3D local runtime

Pixal3D is installed in this directory for the NVIDIA RTX 5060 Ti. The launcher
uses the 1024-pixel cascade, SDPA attention, cached model files, and low-VRAM
offloading.

## Run the web interface

```bash
./start-local.sh
```

Open <http://localhost:7860>. The local interface is built with public Gradio
and calls the Pixal3D backend directly. Check or stop the service with:

```bash
./status-local.sh
./stop-local.sh
```

Server output is written to `logs/pixal3d-server.log`.

The public `ZhengPeng7/BiRefNet` fallback is cached for background removal, so
both ordinary RGB images and transparent RGBA images work without a Hugging
Face token.

## Run from the command line

```bash
HF_HOME="$PWD/.cache/huggingface" \
TORCH_HOME="$PWD/.cache/torch" \
ATTN_BACKEND=sdpa \
HF_HUB_OFFLINE=1 \
.venv/bin/python inference.py \
  --image /path/to/input.png \
  --output outputs/result.glb \
  --model_path "$PWD/.cache/huggingface/hub/models--TencentARC--Pixal3D/snapshots/0b31f9160aa400719af409098bff7936a932f726" \
  --low_vram \
  --resolution 1024
```

The validated sample is `outputs/pixal3d_sample.glb`.
