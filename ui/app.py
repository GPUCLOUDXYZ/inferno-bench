#!/usr/bin/env python3
"""Small LAN front end for the local Sulphur-2 ComfyUI workflow."""

from __future__ import annotations

import asyncio
import copy
import json
import os
import random
import uuid
from pathlib import Path
from typing import Any
from urllib.parse import urlencode

from aiohttp import ClientSession, ClientTimeout, WSMsgType, web


ROOT = Path(__file__).resolve().parent
WORKFLOW_PATH = Path(
    os.environ.get("SULPHUR_WORKFLOW", ROOT.parent / "workflows" / "workflow_api.json")
)
COMFY_URL = os.environ.get("COMFY_URL", "http://127.0.0.1:8188").rstrip("/")
LISTEN_HOST = os.environ.get("SULPHUR_LISTEN_HOST", "0.0.0.0")
LISTEN_PORT = int(os.environ.get("SULPHUR_LISTEN_PORT", "8088"))

PRESETS = {
    # LTX's first pass is half the workflow dimensions. Draft decodes that pass
    # directly, so its internal dimensions are doubled to yield 512x320.
    "draft": {"width": 1024, "height": 640, "fps": 24, "duration": 1, "one_pass": True},
    "standard": {"width": 768, "height": 512, "fps": 24, "duration": 2, "one_pass": False},
}

PROMPT_NODE = "324:320"
WIDTH_NODE = "324:314"
HEIGHT_NODE = "324:301"
FPS_NODE = "324:302"
DURATION_NODE = "324:303"
NOISE_NODES = ("324:278", "324:279")


def json_response(data: dict[str, Any], status: int = 200) -> web.Response:
    return web.json_response(data, status=status, headers={"Cache-Control": "no-store"})


def find_video(value: Any) -> dict[str, Any] | None:
    """Find ComfyUI's saved-file descriptor without depending on its output key."""
    if isinstance(value, dict):
        if isinstance(value.get("filename"), str):
            return value
        for nested in value.values():
            found = find_video(nested)
            if found:
                return found
    elif isinstance(value, list):
        for nested in value:
            found = find_video(nested)
            if found:
                return found
    return None


def history_error(entry: dict[str, Any]) -> str | None:
    status = entry.get("status", {})
    if status.get("status_str") == "error":
        messages = status.get("messages", [])
        for message in reversed(messages):
            if isinstance(message, list) and message and message[0] == "execution_error":
                data = message[1] if len(message) > 1 else {}
                return data.get("exception_message") or "Generation failed in ComfyUI."
        return "Generation failed in ComfyUI."
    return None


async def watch_comfy(app: web.Application, ws: Any, prompt_id: str) -> None:
    job = app["jobs"][prompt_id]
    try:
        async for msg in ws:
            if msg.type != WSMsgType.TEXT:
                if msg.type in (WSMsgType.CLOSED, WSMsgType.ERROR):
                    break
                continue
            event = json.loads(msg.data)
            data = event.get("data", {})
            event_prompt = data.get("prompt_id")
            if event_prompt and event_prompt != prompt_id:
                continue

            kind = event.get("type")
            if kind == "execution_start":
                job.update(status="running", detail="Loading the model and preparing your scene…", progress=3)
            elif kind == "executing" and data.get("node"):
                job.update(status="running", detail="Rendering your video locally…")
            elif kind == "progress":
                value = max(0, int(data.get("value", 0)))
                maximum = max(1, int(data.get("max", 1)))
                # Reserve the ends for loading and video encoding.
                job.update(
                    status="running",
                    detail=f"Rendering · step {value} of {maximum}",
                    progress=round(8 + (value / maximum) * 82),
                )
            elif kind == "executed":
                job.update(status="running", detail="Encoding the finished video…", progress=94)
            elif kind == "execution_error":
                job.update(
                    status="error",
                    detail=data.get("exception_message") or "Generation failed in ComfyUI.",
                    progress=0,
                )
            elif kind == "executing" and data.get("node") is None:
                job.update(status="finishing", detail="Finishing up…", progress=98)
    except (asyncio.CancelledError, ConnectionError, json.JSONDecodeError):
        pass
    finally:
        await ws.close()


async def index(request: web.Request) -> web.FileResponse:
    return web.FileResponse(ROOT / "static" / "index.html")


async def health(request: web.Request) -> web.Response:
    session: ClientSession = request.app["session"]
    try:
        async with session.get(f"{COMFY_URL}/system_stats") as upstream:
            if upstream.status != 200:
                raise RuntimeError(f"ComfyUI returned HTTP {upstream.status}")
            await upstream.read()
    except Exception as exc:
        return json_response({"ok": False, "error": str(exc)}, status=503)
    return json_response({"ok": True})


async def generate(request: web.Request) -> web.Response:
    try:
        body = await request.json()
    except (json.JSONDecodeError, web.HTTPBadRequest):
        return json_response({"error": "Send a JSON request."}, status=400)

    prompt_text = str(body.get("prompt", "")).strip()
    preset_name = str(body.get("preset", "draft"))
    if len(prompt_text) < 3:
        return json_response({"error": "Describe the video you want to make."}, status=400)
    if len(prompt_text) > 2000:
        return json_response({"error": "Keep the prompt under 2,000 characters."}, status=400)
    if preset_name not in PRESETS:
        return json_response({"error": "Unknown quality preset."}, status=400)

    prompt = copy.deepcopy(request.app["workflow"])
    preset = PRESETS[preset_name]
    prompt[PROMPT_NODE]["inputs"]["value"] = prompt_text
    prompt[WIDTH_NODE]["inputs"]["value"] = preset["width"]
    prompt[HEIGHT_NODE]["inputs"]["value"] = preset["height"]
    prompt[FPS_NODE]["inputs"]["value"] = preset["fps"]
    prompt[DURATION_NODE]["inputs"]["value"] = preset["duration"]
    for node_id in NOISE_NODES:
        prompt[node_id]["inputs"]["noise_seed"] = random.randrange(1, 2**48)
    if preset["one_pass"]:
        # Skip the spatial upscaler and second sampler for the quick LAN test.
        prompt["324:317"]["inputs"]["samples"] = ["324:309", 0]
        prompt["324:299"]["inputs"]["samples"] = ["324:309", 1]

    client_id = f"sulphur-simple-ui-{uuid.uuid4()}"
    session: ClientSession = request.app["session"]
    try:
        ws = await session.ws_connect(f"{COMFY_URL}/ws?clientId={client_id}")
        async with session.post(
            f"{COMFY_URL}/prompt",
            json={"prompt": prompt, "client_id": client_id},
        ) as upstream:
            result = await upstream.json(content_type=None)
            if upstream.status >= 400 or "prompt_id" not in result:
                await ws.close()
                details = result.get("error") or result.get("node_errors") or result
                return json_response({"error": f"ComfyUI rejected the workflow: {details}"}, status=502)
    except Exception as exc:
        return json_response({"error": f"Could not reach ComfyUI: {exc}"}, status=503)

    prompt_id = result["prompt_id"]
    request.app["jobs"][prompt_id] = {
        "status": "queued",
        "detail": "Waiting for the local GPU…",
        "progress": 1,
        "preset": preset_name,
    }
    asyncio.create_task(watch_comfy(request.app, ws, prompt_id))
    return json_response({"prompt_id": prompt_id, "status": "queued"}, status=202)


async def status(request: web.Request) -> web.Response:
    prompt_id = request.match_info["prompt_id"]
    session: ClientSession = request.app["session"]
    job = request.app["jobs"].get(
        prompt_id,
        {"status": "queued", "detail": "Checking the render queue…", "progress": 1},
    )

    try:
        async with session.get(f"{COMFY_URL}/history/{prompt_id}") as upstream:
            history = await upstream.json(content_type=None)
    except Exception as exc:
        return json_response({**job, "warning": f"Status check delayed: {exc}"})

    entry = history.get(prompt_id)
    if entry:
        error = history_error(entry)
        if error:
            job.update(status="error", detail=error, progress=0)
        else:
            video = find_video(entry.get("outputs", {}))
            if video:
                query = urlencode(
                    {
                        "filename": video["filename"],
                        "subfolder": video.get("subfolder", ""),
                        "type": video.get("type", "output"),
                    }
                )
                job.update(
                    status="completed",
                    detail="Your video is ready.",
                    progress=100,
                    filename=video["filename"],
                    video_url=f"/api/file?{query}",
                )
            elif entry.get("status", {}).get("completed"):
                job.update(status="error", detail="The render finished without a saved video.", progress=0)

    request.app["jobs"][prompt_id] = job
    return json_response(job)


async def proxy_file(request: web.Request) -> web.StreamResponse:
    filename = request.query.get("filename", "")
    subfolder = request.query.get("subfolder", "")
    file_type = request.query.get("type", "output")
    if not filename or "/" in filename or "\\" in filename:
        raise web.HTTPBadRequest(text="Invalid filename")
    if file_type not in {"output", "temp"}:
        raise web.HTTPBadRequest(text="Invalid file type")

    session: ClientSession = request.app["session"]
    headers = {}
    if request.headers.get("Range"):
        headers["Range"] = request.headers["Range"]
    upstream = await session.get(
        f"{COMFY_URL}/view",
        params={"filename": filename, "subfolder": subfolder, "type": file_type},
        headers=headers,
    )
    response_headers = {
        key: value
        for key, value in upstream.headers.items()
        if key.lower() in {"content-type", "content-length", "content-range", "accept-ranges"}
    }
    response = web.StreamResponse(status=upstream.status, headers=response_headers)
    await response.prepare(request)
    try:
        async for chunk in upstream.content.iter_chunked(256 * 1024):
            await response.write(chunk)
    finally:
        upstream.release()
    await response.write_eof()
    return response


async def on_startup(app: web.Application) -> None:
    app["workflow"] = json.loads(WORKFLOW_PATH.read_text())
    app["jobs"] = {}
    app["session"] = ClientSession(timeout=ClientTimeout(total=None, connect=10))


async def on_cleanup(app: web.Application) -> None:
    await app["session"].close()


def create_app() -> web.Application:
    app = web.Application(client_max_size=32 * 1024)
    app.on_startup.append(on_startup)
    app.on_cleanup.append(on_cleanup)
    app.router.add_get("/", index)
    app.router.add_get("/api/health", health)
    app.router.add_post("/api/generate", generate)
    app.router.add_get("/api/status/{prompt_id}", status)
    app.router.add_get("/api/file", proxy_file)
    app.router.add_static("/static", ROOT / "static", append_version=True)
    return app


if __name__ == "__main__":
    web.run_app(create_app(), host=LISTEN_HOST, port=LISTEN_PORT, print=None)
