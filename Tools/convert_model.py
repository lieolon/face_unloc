#!/usr/bin/env python3
"""
Готовит модель эмбеддинга лица для FaceUnlock: ONNX (ArcFace/InsightFace, вход 1×3×112×112)
→ CoreML .mlpackage с «зашитой» нормировкой (x − 127.5) / 127.5 и входом-изображением RGB.

Пример (ArcFace R50 из InsightFace buffalo_l — ЛИЦЕНЗИЯ ВЕСОВ: только некоммерческое использование):

    # Python 3.12 (у coremltools 9 нет нативных библиотек под 3.14 — без них .mlpackage не сохранить)
    python3.12 -m venv .venv && source .venv/bin/activate
    pip install "torch==2.7.0" onnx onnx2torch coremltools numpy pillow
    curl -L -o /tmp/buffalo_l.zip https://github.com/deepinsight/insightface/releases/download/v0.7/buffalo_l.zip
    unzip -o /tmp/buffalo_l.zip w600k_r50.onnx -d /tmp/buffalo_l
    python3 Tools/convert_model.py --onnx /tmp/buffalo_l/w600k_r50.onnx

Результат: ~/Library/Application Support/FaceUnlock/Models/FaceEmbedder.mlpackage
(FaceUnlock сам скомпилирует его при запуске / по кнопке «Перезагрузить модель»).

Можно положить туда любую свою CoreML-модель с именем FaceEmbedder.mlpackage/.mlmodel:
вход — изображение 112×112 (или тензор [1,3,112,112] с нормировкой [-1, 1]), выход — вектор признаков.
Порог сходства подбирайте во вкладке «Тест»: для ArcFace R50 обычно 0.40–0.55.
"""
import argparse
import os
import sys
from pathlib import Path

DEFAULT_OUT = Path.home() / "Library/Application Support/FaceUnlock/Models/FaceEmbedder.mlpackage"


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--onnx", required=True, help="путь к ONNX-модели эмбеддинга (вход 1x3x112x112)")
    ap.add_argument("--out", default=str(DEFAULT_OUT), help="куда сохранить .mlpackage")
    ap.add_argument("--size", type=int, default=112)
    ap.add_argument("--bgr", action="store_true", help="модель ожидает BGR, а не RGB")
    ap.add_argument("--fp32", action="store_true", help="не квантовать в FP16")
    args = ap.parse_args()

    import numpy as np
    import onnx
    import torch
    from onnx2torch import convert
    import coremltools as ct

    onnx_model = onnx.load(args.onnx)
    torch_model = convert(onnx_model).eval()
    example = torch.rand(1, 3, args.size, args.size) * 2 - 1
    with torch.no_grad():
        traced = torch.jit.trace(torch_model, example)
        ref = traced(example).numpy().reshape(-1)
    print(f"Torch-выход: {ref.shape[0]} признаков")

    mlmodel = ct.convert(
        traced,
        inputs=[ct.ImageType(
            name="face",
            shape=(1, 3, args.size, args.size),
            scale=1 / 127.5,
            bias=[-1.0, -1.0, -1.0],
            color_layout=ct.colorlayout.BGR if args.bgr else ct.colorlayout.RGB,
        )],
        outputs=[ct.TensorType(name="embedding")],
        minimum_deployment_target=ct.target.macOS14,
        compute_precision=ct.precision.FLOAT32 if args.fp32 else ct.precision.FLOAT16,
        convert_to="mlprogram",
    )
    mlmodel.author = f"FaceUnlock convert_model.py ({Path(args.onnx).name})"
    mlmodel.short_description = "Face embedding: aligned 112x112 RGB face -> feature vector"
    mlmodel.version = Path(args.onnx).stem

    # Самопроверка: CoreML и PyTorch дают близкие эмбеддинги на одном изображении.
    try:
        from PIL import Image
        img = (np.random.rand(args.size, args.size, 3) * 255).astype(np.uint8)
        t = torch.from_numpy(img.astype(np.float32)).permute(2, 0, 1).unsqueeze(0)
        if args.bgr:
            t = t[:, [2, 1, 0]]
        with torch.no_grad():
            a = traced((t - 127.5) / 127.5).numpy().reshape(-1)
        b = np.asarray(mlmodel.predict({"face": Image.fromarray(img)})["embedding"]).reshape(-1)
        cos = float(a @ b / (np.linalg.norm(a) * np.linalg.norm(b)))
        print(f"Проверка CoreML vs Torch: cos = {cos:.5f}")
        if cos < 0.99:
            print("⚠️  Расхождение заметное — проверьте порядок каналов (--bgr)")
    except Exception as e:  # predict доступен только на macOS
        print(f"(самопроверка пропущена: {e})")

    out = Path(args.out).expanduser()
    out.parent.mkdir(parents=True, exist_ok=True)
    os.chmod(out.parent, 0o700)
    mlmodel.save(str(out))
    print(f"✅ Сохранено: {out}")
    print("Откройте FaceUnlock → «Готовность» → «Перезагрузить модель», затем заново зарегистрируйте лицо.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
