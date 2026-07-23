#!/usr/bin/env python3
"""Local Wan2.1 Diffusers worker with a small HTTP queue."""

from __future__ import annotations

import asyncio
import os
import threading
import traceback
import uuid
from pathlib import Path
from typing import Any

from aiohttp import web


MODEL_ID = "Wan-AI/Wan2.1-T2V-1.3B-Diffusers"
MODEL_PATH = Path(
    os.environ.get(
        "WAN_MODEL_PATH",
        "/var/lib/glass/models/Wan2.1-T2V-1.3B-Diffusers",
    )
)
OUTPUT_DIR = Path(
    os.environ.get("WAN_OUTPUT_DIR", "/var/lib/glass/workspace/Wan2.1/output")
)
LISTEN_HOST = os.environ.get("WAN_LISTEN_HOST", "127.0.0.1")
LISTEN_PORT = int(os.environ.get("WAN_LISTEN_PORT", "8190"))

NEGATIVE_PROMPT = (
    "Bright tones, overexposed, static, blurred details, subtitles, paintings, "
    "still picture, overall gray, worst quality, low quality, JPEG artifacts, "
    "ugly, incomplete, extra fingers, poorly drawn hands, poorly drawn faces, "
    "deformed, disfigured, misshapen limbs, fused fingers, messy background, "
    "three legs, many people in the background, walking backwards"
)

PRESETS = {
    "draft": {
        "width": 512,
        "height": 320,
        "frames": 33,
        "fps": 16,
        "steps": 20,
    },
    "standard": {
        "width": 832,
        "height": 480,
        "frames": 81,
        "fps": 16,
        "steps": 30,
    },
}

REQUIRED_MODEL_FILES = {
    "model_index.json": 400,
    "scheduler/scheduler_config.json": 751,
    "text_encoder/config.json": 854,
    "text_encoder/model-00001-of-00005.safetensors": 4_972_389_712,
    "text_encoder/model-00002-of-00005.safetensors": 4_899_225_672,
    "text_encoder/model-00003-of-00005.safetensors": 4_966_309_504,
    "text_encoder/model-00004-of-00005.safetensors": 4_999_880_704,
    "text_encoder/model-00005-of-00005.safetensors": 2_885_866_152,
    "text_encoder/model.safetensors.index.json": 22_476,
    "tokenizer/special_tokens_map.json": 7_079,
    "tokenizer/spiece.model": 4_548_313,
    "tokenizer/tokenizer.json": 16_837_459,
    "tokenizer/tokenizer_config.json": 61_758,
    "transformer/config.json": 465,
    "transformer/diffusion_pytorch_model-00001-of-00002.safetensors": 4_998_781_576,
    "transformer/diffusion_pytorch_model-00002-of-00002.safetensors": 677_289_072,
    "transformer/diffusion_pytorch_model.safetensors.index.json": 73_296,
    "vae/config.json": 724,
    "vae/diffusion_pytorch_model.safetensors": 507_591_892,
}

PIPELINE: Any = None
PIPELINE_LOCK = threading.Lock()
JOBS_LOCK = threading.Lock()


def json_response(data: dict[str, Any], status: int = 200) -> web.Response:
    return web.json_response(data, status=status, headers={"Cache-Control": "no-store"})


def update_job(app: web.Application, job_id: str, **values: Any) -> None:
    with JOBS_LOCK:
        app["jobs"][job_id].update(values)


def public_job(app: web.Application, job_id: str) -> dict[str, Any] | None:
    with JOBS_LOCK:
        job = app["jobs"].get(job_id)
        return dict(job) if job else None


def model_is_ready() -> bool:
    return all(
        (MODEL_PATH / relative_path).is_file()
        and (MODEL_PATH / relative_path).stat().st_size == expected_size
        for relative_path, expected_size in REQUIRED_MODEL_FILES.items()
    )


def load_pipeline() -> Any:
    global PIPELINE
    if PIPELINE is not None:
        return PIPELINE

    with PIPELINE_LOCK:
        if PIPELINE is not None:
            return PIPELINE

        import torch
        from diffusers import AutoencoderKLWan, UniPCMultistepScheduler, WanPipeline

        if not torch.cuda.is_available():
            raise RuntimeError("PyTorch cannot access an NVIDIA CUDA GPU.")
        if not model_is_ready():
            raise RuntimeError(f"Wan model snapshot is incomplete at {MODEL_PATH}.")

        vae = AutoencoderKLWan.from_pretrained(
            MODEL_PATH,
            subfolder="vae",
            torch_dtype=torch.float32,
            local_files_only=True,
        )
        pipeline = WanPipeline.from_pretrained(
            MODEL_PATH,
            vae=vae,
            torch_dtype=torch.bfloat16,
            local_files_only=True,
        )
        pipeline.scheduler = UniPCMultistepScheduler.from_config(
            pipeline.scheduler.config,
            flow_shift=3.0,
        )
        pipeline.enable_model_cpu_offload()
        pipeline.vae.enable_tiling()
        pipeline.set_progress_bar_config(disable=True)
        PIPELINE = pipeline
        return PIPELINE


def render_video(
    app: web.Application,
    job_id: str,
    prompt: str,
    preset_name: str,
    seed: int,
) -> None:
    import torch
    from diffusers.utils import export_to_video

    preset = PRESETS[preset_name]
    update_job(
        app,
        job_id,
        status="loading",
        detail="Loading Wan2.1 and its text encoder…",
        progress=3,
    )
    pipeline = load_pipeline()

    update_job(
        app,
        job_id,
        status="running",
        detail="Preparing your scene…",
        progress=7,
    )

    def progress_callback(
        _pipeline: Any,
        step_index: int,
        _timestep: Any,
        callback_kwargs: dict[str, Any],
    ) -> dict[str, Any]:
        step = step_index + 1
        progress = round(8 + (step / preset["steps"]) * 82)
        update_job(
            app,
            job_id,
            status="running",
            detail=f"Rendering with Wan2.1 · step {step} of {preset['steps']}",
            progress=progress,
        )
        return callback_kwargs

    generator = torch.Generator(device="cpu").manual_seed(seed)
    frames = pipeline(
        prompt=prompt,
        negative_prompt=NEGATIVE_PROMPT,
        height=preset["height"],
        width=preset["width"],
        num_frames=preset["frames"],
        num_inference_steps=preset["steps"],
        guidance_scale=5.0,
        generator=generator,
        callback_on_step_end=progress_callback,
        callback_on_step_end_tensor_inputs=[],
    ).frames[0]

    update_job(
        app,
        job_id,
        status="encoding",
        detail="Encoding the finished MP4…",
        progress=94,
    )
    OUTPUT_DIR.mkdir(parents=True, exist_ok=True)
    filename = f"wan-{job_id}.mp4"
    final_path = OUTPUT_DIR / filename
    temporary_path = OUTPUT_DIR / f".{filename}.part.mp4"
    export_to_video(frames, str(temporary_path), fps=preset["fps"])
    temporary_path.replace(final_path)
    del frames
    torch.cuda.empty_cache()

    update_job(
        app,
        job_id,
        status="completed",
        detail="Your Wan2.1 video is ready.",
        progress=100,
        filename=filename,
    )


async def worker(app: web.Application) -> None:
    while True:
        job_id, prompt, preset_name, seed = await app["queue"].get()
        try:
            await asyncio.to_thread(
                render_video,
                app,
                job_id,
                prompt,
                preset_name,
                seed,
            )
        except asyncio.CancelledError:
            raise
        except Exception as exc:
            traceback.print_exc()
            update_job(
                app,
                job_id,
                status="error",
                detail=f"Wan2.1 generation failed: {exc}",
                progress=0,
            )
        finally:
            app["queue"].task_done()


async def health(request: web.Request) -> web.Response:
    model_ready = model_is_ready()
    return json_response(
        {
            "ok": model_ready,
            "engine": "wan",
            "model": MODEL_ID,
            "model_ready": model_ready,
            "loaded": PIPELINE is not None,
            "queued": request.app["queue"].qsize(),
        },
        status=200 if model_ready else 503,
    )


async def generate(request: web.Request) -> web.Response:
    try:
        body = await request.json()
    except Exception:
        return json_response({"error": "Send a JSON request."}, status=400)

    prompt = str(body.get("prompt", "")).strip()
    preset_name = str(body.get("preset", "draft"))
    if len(prompt) < 3:
        return json_response({"error": "Describe the video you want to make."}, status=400)
    if len(prompt) > 2000:
        return json_response({"error": "Keep the prompt under 2,000 characters."}, status=400)
    if preset_name not in PRESETS:
        return json_response({"error": "Unknown quality preset."}, status=400)
    if not model_is_ready():
        return json_response({"error": "Wan2.1 model files are not installed."}, status=503)
    if request.app["queue"].qsize() >= 3:
        return json_response({"error": "The local render queue is full."}, status=429)

    seed_value = body.get("seed")
    try:
        seed = int(seed_value) if seed_value is not None else int.from_bytes(os.urandom(8), "big")
    except (TypeError, ValueError):
        return json_response({"error": "Seed must be an integer."}, status=400)
    seed %= 2**63 - 1

    job_id = uuid.uuid4().hex
    with JOBS_LOCK:
        request.app["jobs"][job_id] = {
            "status": "queued",
            "detail": "Waiting for the local GPU…",
            "progress": 1,
            "preset": preset_name,
            "seed": seed,
        }
    await request.app["queue"].put((job_id, prompt, preset_name, seed))
    return json_response({"job_id": job_id, "status": "queued"}, status=202)


async def status(request: web.Request) -> web.Response:
    job = public_job(request.app, request.match_info["job_id"])
    if not job:
        return json_response({"error": "Unknown render job."}, status=404)
    return json_response(job)


async def output_file(request: web.Request) -> web.FileResponse:
    filename = request.match_info["filename"]
    if "/" in filename or "\\" in filename or not filename.endswith(".mp4"):
        raise web.HTTPBadRequest(text="Invalid filename")
    path = OUTPUT_DIR / filename
    if not path.is_file():
        raise web.HTTPNotFound(text="Video not found")
    return web.FileResponse(path)


async def on_startup(app: web.Application) -> None:
    app["jobs"] = {}
    app["queue"] = asyncio.Queue()
    app["worker_task"] = asyncio.create_task(worker(app))


async def on_cleanup(app: web.Application) -> None:
    app["worker_task"].cancel()
    await asyncio.gather(app["worker_task"], return_exceptions=True)


def create_app() -> web.Application:
    app = web.Application(client_max_size=32 * 1024)
    app.on_startup.append(on_startup)
    app.on_cleanup.append(on_cleanup)
    app.router.add_get("/health", health)
    app.router.add_post("/generate", generate)
    app.router.add_get("/status/{job_id}", status)
    app.router.add_get("/file/{filename}", output_file)
    return app


if __name__ == "__main__":
    web.run_app(create_app(), host=LISTEN_HOST, port=LISTEN_PORT, print=None)
