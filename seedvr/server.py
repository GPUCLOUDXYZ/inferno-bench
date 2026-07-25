#!/usr/bin/env python3
"""Local SeedVR2 video-restoration worker with a small HTTP queue."""

from __future__ import annotations

import asyncio
import json
import os
import re
import shutil
import uuid
from collections import deque
from fractions import Fraction
from pathlib import Path
from typing import Any

from aiohttp import web


MODEL_ID = "ByteDance-Seed/SeedVR2-3B"
MODEL_VARIANT = "seedvr2_ema_3b_fp8_e4m3fn.safetensors"
VAE_VARIANT = "ema_vae_fp16.safetensors"
MODEL_PATH = Path(
    os.environ.get("SEEDVR_MODEL_PATH", "/var/lib/glass/models/SeedVR2-3B")
)
RUNTIME_PATH = Path(
    os.environ.get(
        "SEEDVR_RUNTIME_PATH",
        "/var/lib/glass/workspace/SeedVR2-runtime",
    )
)
INPUT_DIR = Path(
    os.environ.get("SEEDVR_INPUT_DIR", "/var/lib/glass/workspace/SeedVR2/input")
)
OUTPUT_DIR = Path(
    os.environ.get("SEEDVR_OUTPUT_DIR", "/var/lib/glass/workspace/SeedVR2/output")
)
LISTEN_HOST = os.environ.get("SEEDVR_LISTEN_HOST", "127.0.0.1")
LISTEN_PORT = int(os.environ.get("SEEDVR_LISTEN_PORT", "8191"))
MAX_UPLOAD_BYTES = int(os.environ.get("SEEDVR_MAX_UPLOAD_BYTES", str(256 * 1024 * 1024)))
MAX_FRAMES = int(os.environ.get("SEEDVR_MAX_FRAMES", "321"))

MODEL_FILES = {
    MODEL_VARIANT: 3_391_544_696,
    VAE_VARIANT: 501_324_814,
}
VIDEO_SUFFIXES = {".avi", ".mkv", ".mov", ".mp4", ".webm"}
PRESETS = {
    "preview": {
        "resolution": 480,
        "max_resolution": 854,
        "label": "480p short edge",
    },
    "hd": {
        "resolution": 720,
        "max_resolution": 1280,
        "label": "720p short edge",
    },
}
ANSI_ESCAPE = re.compile(r"\x1b(?:[@-Z\\-_]|\[[0-?]*[ -/]*[@-~])")


def json_response(data: dict[str, Any], status: int = 200) -> web.Response:
    return web.json_response(data, status=status, headers={"Cache-Control": "no-store"})


def model_is_ready() -> bool:
    runtime_files = (
        RUNTIME_PATH / "inference_cli.py",
        RUNTIME_PATH / ".venv" / "bin" / "python",
    )
    return all(path.is_file() for path in runtime_files) and all(
        (MODEL_PATH / filename).is_file()
        and (MODEL_PATH / filename).stat().st_size == expected_size
        for filename, expected_size in MODEL_FILES.items()
    )


def update_job(app: web.Application, job_id: str, **values: Any) -> None:
    app["jobs"][job_id].update(values)


async def run_command(*command: str) -> tuple[int, str]:
    process = await asyncio.create_subprocess_exec(
        *command,
        stdout=asyncio.subprocess.PIPE,
        stderr=asyncio.subprocess.STDOUT,
    )
    output, _ = await process.communicate()
    return process.returncode or 0, output.decode("utf-8", errors="replace")


async def probe_video(path: Path) -> dict[str, Any]:
    code, output = await run_command(
        "ffprobe",
        "-v",
        "error",
        "-select_streams",
        "v:0",
        "-show_entries",
        "stream=width,height,nb_frames,avg_frame_rate:format=duration",
        "-of",
        "json",
        str(path),
    )
    if code:
        raise ValueError("The upload is not a readable video.")
    try:
        payload = json.loads(output)
        stream = payload["streams"][0]
        width = int(stream["width"])
        height = int(stream["height"])
        duration = float(payload["format"].get("duration", 0))
        fps = float(Fraction(stream.get("avg_frame_rate", "0/1")))
        raw_frames = stream.get("nb_frames", "N/A")
        frames = int(raw_frames) if str(raw_frames).isdigit() else round(duration * fps)
    except (IndexError, KeyError, TypeError, ValueError, ZeroDivisionError) as exc:
        raise ValueError("Could not read the uploaded video's dimensions or duration.") from exc
    if width < 64 or height < 64 or width > 3840 or height > 2160:
        raise ValueError("Use a video between 64×64 and 3840×2160 pixels.")
    if duration <= 0 or frames <= 0:
        raise ValueError("The uploaded video has no readable frames.")
    if frames > MAX_FRAMES:
        raise ValueError(
            f"This local test accepts up to {MAX_FRAMES} frames; trim the clip and try again."
        )
    return {
        "width": width,
        "height": height,
        "duration": round(duration, 2),
        "fps": round(fps, 3),
        "frames": frames,
    }


def command_for_job(
    input_path: Path,
    raw_output_path: Path,
    preset_name: str,
    seed: int,
) -> list[str]:
    preset = PRESETS[preset_name]
    return [
        str(RUNTIME_PATH / ".venv" / "bin" / "python"),
        str(RUNTIME_PATH / "inference_cli.py"),
        str(input_path),
        "--output",
        str(raw_output_path),
        "--model_dir",
        str(MODEL_PATH),
        "--dit_model",
        MODEL_VARIANT,
        "--resolution",
        str(preset["resolution"]),
        "--max_resolution",
        str(preset["max_resolution"]),
        "--batch_size",
        "5",
        "--uniform_batch_size",
        "--seed",
        str(seed),
        "--blocks_to_swap",
        "32",
        "--swap_io_components",
        "--dit_offload_device",
        "cpu",
        "--vae_offload_device",
        "cpu",
        "--tensor_offload_device",
        "cpu",
        "--vae_encode_tiled",
        "--vae_encode_tile_size",
        "512",
        "--vae_encode_tile_overlap",
        "64",
        "--vae_decode_tiled",
        "--vae_decode_tile_size",
        "512",
        "--vae_decode_tile_overlap",
        "64",
        "--attention_mode",
        "sdpa",
        "--video_backend",
        "ffmpeg",
    ]


def progress_from_log(line: str) -> tuple[str, int] | None:
    stages = (
        ("Phase 1: VAE encoding", "Encoding the uploaded frames…", 18),
        ("Phase 2: DiT upscaling", "Restoring detail with SeedVR2-3B…", 42),
        ("Upscaling batch", "Restoring video batches with SeedVR2-3B…", 58),
        ("Phase 3: VAE decoding", "Decoding the restored frames…", 76),
        ("Phase 4: Post-processing", "Matching color and finishing frames…", 88),
        ("Saving", "Encoding the restored MP4…", 94),
        ("Output saved to:", "Finalizing the downloadable video…", 97),
    )
    for marker, detail, progress in stages:
        if marker in line:
            return detail, progress
    return None


async def render_video(
    app: web.Application,
    job_id: str,
    input_path: Path,
    preset_name: str,
    seed: int,
) -> None:
    filename = f"seedvr2-{job_id}.mp4"
    raw_path = OUTPUT_DIR / f".{filename}.raw.mp4"
    final_path = OUTPUT_DIR / filename
    log_tail: deque[str] = deque(maxlen=18)
    update_job(
        app,
        job_id,
        status="loading",
        detail="Loading the local SeedVR2-3B restoration model…",
        progress=5,
    )
    environment = os.environ.copy()
    environment.setdefault("PYTORCH_CUDA_ALLOC_CONF", "expandable_segments:True")
    process = await asyncio.create_subprocess_exec(
        *command_for_job(input_path, raw_path, preset_name, seed),
        cwd=str(RUNTIME_PATH),
        env=environment,
        stdout=asyncio.subprocess.PIPE,
        stderr=asyncio.subprocess.STDOUT,
    )
    assert process.stdout is not None
    async for output_line in process.stdout:
        line = ANSI_ESCAPE.sub("", output_line.decode("utf-8", errors="replace")).strip()
        if not line:
            continue
        log_tail.append(line)
        stage = progress_from_log(line)
        if stage:
            detail, progress = stage
            update_job(
                app,
                job_id,
                status="running",
                detail=detail,
                progress=progress,
            )
    return_code = await process.wait()
    if return_code or not raw_path.is_file():
        tail = " ".join(log_tail)
        raise RuntimeError(tail[-1200:] or f"SeedVR2 exited with status {return_code}.")

    update_job(
        app,
        job_id,
        status="encoding",
        detail="Preserving audio and optimizing the MP4…",
        progress=98,
    )
    code, mux_output = await run_command(
        "ffmpeg",
        "-y",
        "-i",
        str(raw_path),
        "-i",
        str(input_path),
        "-map",
        "0:v:0",
        "-map",
        "1:a:0?",
        "-c:v",
        "copy",
        "-c:a",
        "aac",
        "-b:a",
        "192k",
        "-shortest",
        "-movflags",
        "+faststart",
        str(final_path),
    )
    raw_path.unlink(missing_ok=True)
    if code or not final_path.is_file():
        raise RuntimeError(f"Could not package the restored MP4: {mux_output[-800:]}")
    update_job(
        app,
        job_id,
        status="completed",
        detail="Your restored SeedVR2 video is ready.",
        progress=100,
        filename=filename,
    )


async def worker(app: web.Application) -> None:
    while True:
        job_id, input_path, preset_name, seed = await app["queue"].get()
        try:
            await render_video(app, job_id, input_path, preset_name, seed)
        except asyncio.CancelledError:
            raise
        except Exception as exc:
            update_job(
                app,
                job_id,
                status="error",
                detail=f"SeedVR2 restoration failed: {exc}",
                progress=0,
            )
        finally:
            input_path.unlink(missing_ok=True)
            app["queue"].task_done()


async def health(request: web.Request) -> web.Response:
    ready = model_is_ready() and shutil.which("ffmpeg") is not None
    return json_response(
        {
            "ok": ready,
            "engine": "seedvr2",
            "model": MODEL_ID,
            "variant": "3B FP8",
            "model_ready": model_is_ready(),
            "queued": request.app["queue"].qsize(),
            "presets": PRESETS,
            "max_upload_bytes": MAX_UPLOAD_BYTES,
            "max_frames": MAX_FRAMES,
        },
        status=200 if ready else 503,
    )


async def restore(request: web.Request) -> web.Response:
    if not model_is_ready():
        return json_response({"error": "SeedVR2 model files are not installed."}, status=503)
    if request.app["queue"].qsize() >= 3:
        return json_response({"error": "The local restoration queue is full."}, status=429)

    preset_name = "preview"
    seed = 42
    upload_path: Path | None = None
    upload_size = 0
    try:
        reader = await request.multipart()
        async for field in reader:
            if field.name == "preset":
                preset_name = (await field.text()).strip()
            elif field.name == "seed":
                seed = int((await field.text()).strip())
            elif field.name == "video":
                suffix = Path(field.filename or "").suffix.lower()
                if suffix not in VIDEO_SUFFIXES:
                    raise ValueError("Upload an MP4, MOV, MKV, WEBM, or AVI video.")
                upload_path = INPUT_DIR / f"{uuid.uuid4().hex}{suffix}"
                with upload_path.open("wb") as output:
                    while chunk := await field.read_chunk(1024 * 1024):
                        upload_size += len(chunk)
                        if upload_size > MAX_UPLOAD_BYTES:
                            raise ValueError("The uploaded video is larger than 256 MB.")
                        output.write(chunk)
    except (TypeError, ValueError, web.HTTPBadRequest) as exc:
        if upload_path:
            upload_path.unlink(missing_ok=True)
        return json_response({"error": str(exc) or "Invalid upload."}, status=400)

    if preset_name not in PRESETS:
        if upload_path:
            upload_path.unlink(missing_ok=True)
        return json_response({"error": "Unknown restoration preset."}, status=400)
    if not upload_path or upload_size == 0:
        return json_response({"error": "Choose a video to restore."}, status=400)
    try:
        metadata = await probe_video(upload_path)
    except ValueError as exc:
        upload_path.unlink(missing_ok=True)
        return json_response({"error": str(exc)}, status=400)

    seed %= 2**63 - 1
    job_id = uuid.uuid4().hex
    request.app["jobs"][job_id] = {
        "status": "queued",
        "detail": "Waiting for the local GPU…",
        "progress": 1,
        "preset": preset_name,
        "seed": seed,
        "input": metadata,
    }
    await request.app["queue"].put((job_id, upload_path, preset_name, seed))
    return json_response({"job_id": job_id, "status": "queued"}, status=202)


async def status(request: web.Request) -> web.Response:
    job = request.app["jobs"].get(request.match_info["job_id"])
    if not job:
        return json_response({"error": "Unknown restoration job."}, status=404)
    return json_response(dict(job))


async def output_file(request: web.Request) -> web.FileResponse:
    filename = request.match_info["filename"]
    if "/" in filename or "\\" in filename or not filename.endswith(".mp4"):
        raise web.HTTPBadRequest(text="Invalid filename")
    path = OUTPUT_DIR / filename
    if not path.is_file():
        raise web.HTTPNotFound(text="Video not found")
    return web.FileResponse(path)


async def on_startup(app: web.Application) -> None:
    INPUT_DIR.mkdir(parents=True, exist_ok=True)
    OUTPUT_DIR.mkdir(parents=True, exist_ok=True)
    app["jobs"] = {}
    app["queue"] = asyncio.Queue()
    app["worker_task"] = asyncio.create_task(worker(app))


async def on_cleanup(app: web.Application) -> None:
    app["worker_task"].cancel()
    await asyncio.gather(app["worker_task"], return_exceptions=True)


def create_app() -> web.Application:
    app = web.Application(client_max_size=MAX_UPLOAD_BYTES + 1024 * 1024)
    app.on_startup.append(on_startup)
    app.on_cleanup.append(on_cleanup)
    app.router.add_get("/health", health)
    app.router.add_post("/restore", restore)
    app.router.add_get("/status/{job_id}", status)
    app.router.add_get("/file/{filename}", output_file)
    return app


if __name__ == "__main__":
    web.run_app(create_app(), host=LISTEN_HOST, port=LISTEN_PORT, print=None)
