#!/usr/bin/env python3
"""Small LAN front end for local video generation and SeedVR2 restoration."""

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
WAN_URL = os.environ.get("WAN_URL", "http://127.0.0.1:8190").rstrip("/")
SEEDVR_URL = os.environ.get("SEEDVR_URL", "http://127.0.0.1:8191").rstrip("/")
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

    async def probe(name: str, url: str) -> tuple[str, dict[str, Any]]:
        try:
            async with session.get(url) as upstream:
                payload = await upstream.json(content_type=None)
                if upstream.status != 200:
                    raise RuntimeError(f"HTTP {upstream.status}")
            return name, {"available": True, **payload}
        except Exception as exc:
            return name, {"available": False, "error": str(exc)}

    results = await asyncio.gather(
        probe("sulphur", f"{COMFY_URL}/system_stats"),
        probe("wan", f"{WAN_URL}/health"),
        probe("seedvr2", f"{SEEDVR_URL}/health"),
    )
    engines = dict(results)
    ok = any(engine["available"] for engine in engines.values())
    return json_response({"ok": ok, "engines": engines}, status=200 if ok else 503)


async def generate(request: web.Request) -> web.Response:
    try:
        body = await request.json()
    except (json.JSONDecodeError, web.HTTPBadRequest):
        return json_response({"error": "Send a JSON request."}, status=400)

    prompt_text = str(body.get("prompt", "")).strip()
    preset_name = str(body.get("preset", "draft"))
    engine = str(body.get("engine", "wan"))
    if len(prompt_text) < 3:
        return json_response({"error": "Describe the video you want to make."}, status=400)
    if len(prompt_text) > 2000:
        return json_response({"error": "Keep the prompt under 2,000 characters."}, status=400)
    if preset_name not in PRESETS:
        return json_response({"error": "Unknown quality preset."}, status=400)
    if engine not in {"sulphur", "wan"}:
        return json_response({"error": "Unknown video engine."}, status=400)

    session: ClientSession = request.app["session"]
    if engine == "wan":
        try:
            async with session.post(
                f"{WAN_URL}/generate",
                json={"prompt": prompt_text, "preset": preset_name},
            ) as upstream:
                result = await upstream.json(content_type=None)
                if upstream.status >= 400 or "job_id" not in result:
                    return json_response(
                        {"error": result.get("error") or "Wan2.1 rejected the request."},
                        status=upstream.status if upstream.status < 600 else 502,
                    )
        except Exception as exc:
            return json_response({"error": f"Could not reach Wan2.1: {exc}"}, status=503)

        backend_id = result["job_id"]
        prompt_id = f"wan-{backend_id}"
        request.app["jobs"][prompt_id] = {
            "engine": "wan",
            "backend_id": backend_id,
            "status": "queued",
            "detail": "Waiting for the local GPU…",
            "progress": 1,
            "preset": preset_name,
        }
        return json_response({"prompt_id": prompt_id, "status": "queued"}, status=202)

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
        "engine": "sulphur",
        "status": "queued",
        "detail": "Waiting for the local GPU…",
        "progress": 1,
        "preset": preset_name,
    }
    asyncio.create_task(watch_comfy(request.app, ws, prompt_id))
    return json_response({"prompt_id": prompt_id, "status": "queued"}, status=202)


async def restore(request: web.Request) -> web.Response:
    content_type = request.headers.get("Content-Type", "")
    if not content_type.startswith("multipart/form-data"):
        return json_response({"error": "Send a multipart video upload."}, status=400)

    session: ClientSession = request.app["session"]
    try:
        async with session.post(
            f"{SEEDVR_URL}/restore",
            data=request.content.iter_chunked(1024 * 1024),
            headers={"Content-Type": content_type},
        ) as upstream:
            result = await upstream.json(content_type=None)
            if upstream.status >= 400 or "job_id" not in result:
                return json_response(
                    {"error": result.get("error") or "SeedVR2 rejected the upload."},
                    status=upstream.status if upstream.status < 600 else 502,
                )
    except Exception as exc:
        return json_response({"error": f"Could not reach SeedVR2: {exc}"}, status=503)

    backend_id = result["job_id"]
    prompt_id = f"seedvr2-{backend_id}"
    request.app["jobs"][prompt_id] = {
        "engine": "seedvr2",
        "backend_id": backend_id,
        "status": "queued",
        "detail": "Waiting for the local GPU…",
        "progress": 1,
    }
    return json_response({"prompt_id": prompt_id, "status": "queued"}, status=202)


async def status(request: web.Request) -> web.Response:
    prompt_id = request.match_info["prompt_id"]
    session: ClientSession = request.app["session"]
    job = request.app["jobs"].get(
        prompt_id,
        {"status": "queued", "detail": "Checking the render queue…", "progress": 1},
    )

    if job.get("engine") in {"wan", "seedvr2"}:
        engine = job["engine"]
        backend_url = WAN_URL if engine == "wan" else SEEDVR_URL
        engine_label = "Wan2.1" if engine == "wan" else "SeedVR2"
        try:
            async with session.get(
                f"{backend_url}/status/{job['backend_id']}"
            ) as upstream:
                backend_job = await upstream.json(content_type=None)
                if upstream.status >= 400:
                    raise RuntimeError(
                        backend_job.get("error")
                        or f"{engine_label} returned HTTP {upstream.status}"
                    )
        except Exception as exc:
            return json_response({**job, "warning": f"Status check delayed: {exc}"})

        job.update(backend_job)
        if job.get("status") == "completed" and job.get("filename"):
            route = "wan-file" if engine == "wan" else "seedvr-file"
            job["video_url"] = f"/api/{route}?{urlencode({'filename': job['filename']})}"
        request.app["jobs"][prompt_id] = job
        return json_response(job)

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


async def proxy_wan_file(request: web.Request) -> web.StreamResponse:
    filename = request.query.get("filename", "")
    if not filename or "/" in filename or "\\" in filename:
        raise web.HTTPBadRequest(text="Invalid filename")

    session: ClientSession = request.app["session"]
    headers = {}
    if request.headers.get("Range"):
        headers["Range"] = request.headers["Range"]
    upstream = await session.get(
        f"{WAN_URL}/file/{filename}",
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


async def proxy_seedvr_file(request: web.Request) -> web.StreamResponse:
    filename = request.query.get("filename", "")
    if not filename or "/" in filename or "\\" in filename:
        raise web.HTTPBadRequest(text="Invalid filename")

    session: ClientSession = request.app["session"]
    headers = {}
    if request.headers.get("Range"):
        headers["Range"] = request.headers["Range"]
    upstream = await session.get(
        f"{SEEDVR_URL}/file/{filename}",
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
    app = web.Application(client_max_size=257 * 1024 * 1024)
    app.on_startup.append(on_startup)
    app.on_cleanup.append(on_cleanup)
    app.router.add_get("/", index)
    app.router.add_get("/api/health", health)
    app.router.add_post("/api/generate", generate)
    app.router.add_post("/api/restore", restore)
    app.router.add_get("/api/status/{prompt_id}", status)
    app.router.add_get("/api/file", proxy_file)
    app.router.add_get("/api/wan-file", proxy_wan_file)
    app.router.add_get("/api/seedvr-file", proxy_seedvr_file)
    app.router.add_static("/static", ROOT / "static", append_version=True)
    return app


if __name__ == "__main__":
    web.run_app(create_app(), host=LISTEN_HOST, port=LISTEN_PORT, print=None)
