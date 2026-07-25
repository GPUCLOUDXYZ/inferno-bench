import argparse
import os
import threading
import uuid

import gradio as gr

import app as backend


generation_lock = threading.Lock()


def generate_asset(
    image_path: str,
    seed: int,
    manual_fov_degrees: float,
    decimation_target: int,
    texture_size: int,
):
    if not image_path:
        raise gr.Error("Choose an input image first.")

    session_id = uuid.uuid4().hex
    manual_fov = float(manual_fov_degrees)
    if manual_fov <= 0:
        manual_fov = -1.0

    with generation_lock:
        processed = backend.preprocess({"path": image_path})
        result = backend.generate_3d(
            image={"path": processed.path},
            seed=int(seed),
            resolution=1024,
            ss_guidance_strength=7.5,
            ss_guidance_rescale=0.7,
            ss_sampling_steps=12,
            ss_rescale_t=5.0,
            shape_slat_guidance_strength=7.5,
            shape_slat_guidance_rescale=0.5,
            shape_slat_sampling_steps=12,
            shape_slat_rescale_t=3.0,
            tex_slat_guidance_strength=1.0,
            tex_slat_guidance_rescale=0.0,
            tex_slat_sampling_steps=12,
            tex_slat_rescale_t=3.0,
            manual_fov=manual_fov,
            fov_unit="deg",
            session_id=session_id,
        )
        glb = backend.extract_glb_api(
            state_path=result["state_path"],
            decimation_target=int(decimation_target),
            texture_size=int(texture_size),
            session_id=session_id,
        )

    preview_files = [
        item.path
        for item in result["render_paths"].get("shaded_forest", [])
    ]
    fov_degrees = result["camera_angle_x"] * 180.0 / 3.141592653589793
    status = (
        f"Complete — FOV {fov_degrees:.2f}°, "
        f"camera distance {result['distance']:.3f}, "
        f"GLB saved to {glb.path}"
    )
    return glb.path, preview_files, status


def build_demo():
    with gr.Blocks(title="Pixal3D Local") as demo:
        gr.Markdown(
            "# Pixal3D — local image-to-3D\n"
            "Upload a single object image. The first generation also loads the "
            "cached models and can take a little longer. This installation uses "
            "the 1024 cascade and low-VRAM GPU offloading."
        )
        with gr.Row():
            with gr.Column(scale=1):
                input_image = gr.Image(
                    type="filepath",
                    image_mode="RGBA",
                    label="Input image",
                    height=420,
                )
                seed = gr.Number(value=42, precision=0, label="Seed")
                manual_fov = gr.Number(
                    value=0,
                    label="Manual horizontal FOV in degrees (0 = automatic)",
                )
                decimation = gr.Slider(
                    minimum=100_000,
                    maximum=1_000_000,
                    value=500_000,
                    step=50_000,
                    label="Maximum output faces",
                )
                texture_size = gr.Dropdown(
                    choices=[1024, 2048, 4096],
                    value=2048,
                    label="Texture size",
                )
                generate = gr.Button("Generate 3D asset", variant="primary")
                status = gr.Textbox(label="Status", interactive=False)
            with gr.Column(scale=2):
                model = gr.Model3D(
                    label="Generated GLB",
                    clear_color=(0.03, 0.04, 0.07, 1.0),
                    height=520,
                )
                previews = gr.Gallery(
                    label="Turntable preview",
                    columns=4,
                    height=300,
                    object_fit="contain",
                )

        generate.click(
            fn=generate_asset,
            inputs=[input_image, seed, manual_fov, decimation, texture_size],
            outputs=[model, previews, status],
        )
    return demo


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Pixal3D local Gradio interface")
    parser.add_argument("--host", default="0.0.0.0")
    parser.add_argument("--port", type=int, default=7860)
    parser.add_argument("--share", action="store_true")
    parser.add_argument("--preload", action="store_true")
    args = parser.parse_args()

    backend.LOW_VRAM = True
    if args.preload:
        backend.init_models()

    build_demo().queue(default_concurrency_limit=1).launch(
        server_name=args.host,
        server_port=args.port,
        share=args.share,
        show_error=True,
        allowed_paths=[
            os.path.abspath(backend.TMP_DIR),
            os.path.abspath(os.path.join(os.path.dirname(__file__), "outputs")),
        ],
    )
