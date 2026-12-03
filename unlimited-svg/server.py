import asyncio
from contextlib import asynccontextmanager, suppress
from io import BytesIO
import logging
import os
from pathlib import Path
from queue import Empty, SimpleQueue
import re
import secrets
from tempfile import TemporaryDirectory
from threading import Event, Lock, Thread
from time import perf_counter
from xml.etree import ElementTree as ET

from fastapi import FastAPI, WebSocket, WebSocketDisconnect
from fastapi.responses import FileResponse
from starlette.websockets import WebSocketState
from PIL import Image, ImageOps, UnidentifiedImageError
from safetensors import safe_open
from safetensors.torch import load_file
import torch
from transformers import AutoModel, AutoTokenizer, StoppingCriteria
from transformers.generation.streamers import BaseStreamer

HERE = Path(__file__).resolve().parent
RUNTIME = Path(os.environ.get("UNLIMITED_SVG_RUNTIME", "/var/lib/glass/workspace/Unlimited-SVG"))
MODEL_DIR = Path(os.environ.get("UNLIMITED_SVG_MODEL_DIR", RUNTIME / "model"))
CREDENTIAL_DIR = Path(os.environ.get("CREDENTIALS_DIRECTORY", RUNTIME))

MAX_BYTES = 12 * 1024**2
MAX_TOKENS = 30_000
Image.MAX_IMAGE_PIXELS = 25_000_000
SVG_NS = "http://www.w3.org/2000/svg"
XLINK_NS = "http://www.w3.org/1999/xlink"
ET.register_namespace("", SVG_NS)
ET.register_namespace("xlink", XLINK_NS)
SVG_ELEMENTS = set("""
svg g defs symbol use path rect circle ellipse line polyline polygon text tspan textPath
linearGradient radialGradient stop pattern clipPath mask marker filter feBlend feColorMatrix
feComponentTransfer feComposite feConvolveMatrix feDiffuseLighting feDisplacementMap
feDropShadow feDistantLight feFlood feFuncA feFuncB feFuncG feFuncR feGaussianBlur feMerge
feMergeNode feMorphology feOffset fePointLight feSpecularLighting feSpotLight feTile
feTurbulence title desc
""".split())
LOCAL_REFERENCE = re.compile(r"#[\w.:-]+")
URL_FUNCTION = re.compile(r"url\s*\(\s*['\"]?([^)'\"\s]+)['\"]?\s*\)", re.I)
LOGGER = logging.getLogger("uvicorn.error")
BUSY = Lock()


def load_model():
    tokenizer = AutoTokenizer.from_pretrained(MODEL_DIR, trust_remote_code=True)
    shard = MODEL_DIR / "model-00001-of-000001.safetensors"
    with safe_open(shard, framework="pt", device="cpu") as weights:
        metadata = weights.metadata()
    options = {"low_cpu_mem_usage": True}
    if metadata is None:
        options = {"low_cpu_mem_usage": False, "state_dict": load_file(shard)}
    model = AutoModel.from_pretrained(
        MODEL_DIR, trust_remote_code=True, use_safetensors=True,
        torch_dtype=torch.bfloat16, attn_implementation="eager", **options,
    ).eval().cuda()
    return tokenizer, model


@asynccontextmanager
async def lifespan(app):
    app.state.access_token = (CREDENTIAL_DIR / "access-token").read_bytes().strip()
    if not app.state.access_token:
        raise RuntimeError("The Unlimited-SVG access token is empty.")
    start = perf_counter()
    app.state.tokenizer, app.state.model = load_model()
    app.state.load_seconds = round(perf_counter() - start, 3)
    app.state.gpu = torch.cuda.get_device_name()
    yield


app = FastAPI(lifespan=lifespan, docs_url=None, redoc_url=None, openapi_url=None)


@app.get("/")
async def index():
    return FileResponse(HERE / "index.html", headers={
        "Cache-Control": "no-store",
        "Referrer-Policy": "no-referrer",
        "X-Content-Type-Options": "nosniff",
        "Content-Security-Policy": (
            "default-src 'none'; script-src 'self'; style-src 'unsafe-inline'; "
            "img-src blob:; connect-src 'self' ws: wss:; base-uri 'none'; frame-ancestors 'none'"
        ),
    })


@app.get("/preview.js")
async def frontend():
    return FileResponse(HERE / "preview.js", media_type="text/javascript", headers={"Cache-Control": "no-store"})


@app.get("/health")
async def health():
    return {"model": "baidu/Unlimited-SVG", "ready": True,
            "busy": BUSY.locked(), "gpu": app.state.gpu,
            "load_seconds": app.state.load_seconds}


def prepare_image(data, destination):
    try:
        with Image.open(BytesIO(data), formats=["PNG", "JPEG", "WEBP"]) as opened:
            if opened.width * opened.height > Image.MAX_IMAGE_PIXELS:
                raise ValueError("Image must be 25 megapixels or smaller.")
            source = ImageOps.exif_transpose(opened).convert("RGBA")
            white = Image.new("RGB", source.size, "white")
            white.paste(source, mask=source.getchannel("A"))
            ImageOps.pad(white, (2048, 2048), method=Image.Resampling.BICUBIC,
                         color=(127, 127, 127)).save(destination)
    except (UnidentifiedImageError, OSError, Image.DecompressionBombError) as error:
        raise ValueError("Upload a readable PNG, JPEG, or WebP image under 25 megapixels.") from error


def safe_svg(raw):
    start = re.search(r"<svg\b", raw)
    ends = list(re.finditer(r"</svg\s*>", raw))
    if not start or not ends or ends[-1].end() <= start.start():
        raise ValueError("The model stopped before writing a complete SVG.")
    svg = raw[start.start():ends[-1].end()]
    if re.search(r"<!\s*(?:DOCTYPE|ENTITY)", svg, re.I):
        raise ValueError("The model returned SVG with unsupported XML declarations.")
    root = ET.fromstring(svg)
    for element in list(root.iter()):
        name = element.tag.rsplit("}", 1)[-1]
        element.tag = f"{{{SVG_NS}}}{name}"
        for child in list(element):
            if not isinstance(child.tag, str) or child.tag.rsplit("}", 1)[-1] not in SVG_ELEMENTS:
                element.remove(child)
        for name, value in list(element.attrib.items()):
            local = name.rsplit("}", 1)[-1].lower()
            urls = URL_FUNCTION.findall(value)
            if (
                local.startswith("on") or local in {"base", "src", "style"}
                or "\\" in value or "/*" in value
                or (local == "href" and not LOCAL_REFERENCE.fullmatch(value))
                or (
                    re.search(r"url\s*\(", value, re.I)
                    and (not urls or any(not LOCAL_REFERENCE.fullmatch(url) for url in urls)
                         or re.search(r"url\s*\(", URL_FUNCTION.sub("", value), re.I))
                )
            ):
                del element.attrib[name]
    return ET.tostring(root, encoding="unicode")


class CancelGeneration(StoppingCriteria):
    def __init__(self, cancelled):
        self.cancelled = cancelled

    def __call__(self, input_ids, scores, **kwargs):
        return self.cancelled.is_set()


class SvgStreamer(BaseStreamer):
    def __init__(self, tokenizer, events):
        self.tokenizer = tokenizer
        self.events = events
        self.prompt_pending = True
        self.token_ids = []
        self.text = ""
        self.flushed_tokens = 0
        self.first_token = None
        self.last_token = None
        self.started = None

    @property
    def tokens(self):
        return len(self.token_ids)

    def put(self, value):
        if self.prompt_pending:
            self.prompt_pending = False
            return
        self.last_token = perf_counter()
        self.first_token = self.first_token or self.last_token
        self.token_ids.extend(value.flatten().tolist())
        if self.tokens - self.flushed_tokens >= 12:
            self.flush()

    def end(self):
        self.flush(final=True)

    def flush(self, final=False):
        self.flushed_tokens = self.tokens
        text = self.tokenizer.decode(
            self.token_ids, skip_special_tokens=True, clean_up_tokenization_spaces=False,
        )
        if not final:
            # A multi-byte character can span tokens in the current batch.
            text = text.rstrip("\ufffd")
        if text != self.text:
            replace = not text.startswith(self.text)
            delta = text if replace else text[len(self.text):]
            self.events.put({"type": "delta", "text": delta, "replace": replace, "tokens": self.tokens})
            self.text = text


def run_conversion(data, events, cancelled):
    model = app.state.model
    tokenizer = app.state.tokenizer
    original_generate = model.generate
    streamer = SvgStreamer(tokenizer, events)
    start = perf_counter()

    def generate(*args, **kwargs):
        streamer.started = perf_counter()
        kwargs.pop("temperature", None)
        kwargs.update(max_new_tokens=MAX_TOKENS, no_repeat_ngram_size=0, do_sample=False,
                      repetition_penalty=1, streamer=streamer,
                      stopping_criteria=[CancelGeneration(cancelled)])
        return original_generate(*args, **kwargs)

    try:
        with TemporaryDirectory(prefix="unlimited-svg-") as tmp:
            image = Path(tmp) / "input.png"
            prepare_image(data, image)
            if cancelled.is_set():
                return

            torch.cuda.reset_peak_memory_stats()
            model.generate = generate
            with torch.inference_mode():
                raw = model.infer(
                    tokenizer, prompt="<image> SVG:", image_file=str(image), output_path=tmp,
                    base_size=2048, image_size=2048, crop_mode=False, eval_mode=True,
                )
            if cancelled.is_set():
                return
            torch.cuda.synchronize()
            elapsed = perf_counter() - start
            svg = safe_svg(raw)
        first, last = streamer.first_token, streamer.last_token
        events.put({"type": "done", "svg": svg, "metrics": {
            "seconds": round(elapsed, 3),
            "first_token_seconds": round(first - start, 3),
            "model_prefill_seconds": round(first - streamer.started, 3),
            "tokens": streamer.tokens,
            "tokens_per_second": round((streamer.tokens - 1) / (last - first), 2) if last > first else 0,
            "peak_allocated_gib": round(torch.cuda.max_memory_allocated() / 1024**3, 3),
        }})
    except (ValueError, ET.ParseError) as error:
        events.put({"type": "error", "message": str(error)})
    except Exception:
        LOGGER.exception("Unlimited-SVG conversion failed")
        events.put({"type": "error", "message": "Conversion failed on the GPU."})
    finally:
        model.generate = original_generate
        BUSY.release()


@app.websocket("/convert")
async def convert(socket: WebSocket):
    await socket.accept()
    cancelled = Event()
    disconnect = None
    try:
        token = await asyncio.wait_for(socket.receive_text(), timeout=10)
        if not secrets.compare_digest(token.encode(), app.state.access_token):
            await socket.close(1008)
            return
        await socket.send_json({"type": "ready"})
        data = await asyncio.wait_for(socket.receive_bytes(), timeout=30)
        if not data or len(data) > MAX_BYTES:
            await socket.send_json({"type": "error", "message": "Choose an image up to 12 MiB."})
            return
        if not BUSY.acquire(blocking=False):
            await socket.send_json({"type": "error", "message": "The GPU is busy. Try again shortly."})
            return

        events = SimpleQueue()
        worker = Thread(target=run_conversion, args=(data, events, cancelled), daemon=True)
        try:
            worker.start()
        except RuntimeError:
            BUSY.release()
            raise
        disconnect = asyncio.create_task(socket.receive())
        await socket.send_json({"type": "started"})
        while not disconnect.done():
            try:
                message = events.get_nowait()
            except Empty:
                await asyncio.sleep(0.025)
                continue
            await socket.send_json(message)
            if message["type"] in {"error", "done"}:
                return
    except (WebSocketDisconnect, TimeoutError, KeyError):
        pass
    finally:
        cancelled.set()
        if disconnect is not None:
            disconnect.cancel()
            with suppress(asyncio.CancelledError, WebSocketDisconnect):
                await disconnect
        if (socket.client_state is not WebSocketState.DISCONNECTED
                and socket.application_state is not WebSocketState.DISCONNECTED):
            with suppress(RuntimeError, WebSocketDisconnect):
                await socket.close()
