"""裁掉卡牌原图四周的黑边并输出圆角透明 WebP。

用法:
    python tool/make_cards.py <原始卡牌目录> <输出目录>

原始卡牌来自网页版 Games/werewolf/assets/cards/*.webp。
脚本通过列/行亮度中位数定位金色卡框的边界，裁掉框外纯黑留白，
再按卡框宽度的 6% 做 4x 超采样圆角蒙版，导出透明底 WebP。
"""
import os
import sys

sys.path.insert(0, r"C:\Users\pc\AppData\Roaming\Python\Python313\site-packages")
import numpy as np
from PIL import Image, ImageDraw


def trim_card(src_path: str, dst_path: str):
    im = Image.open(src_path).convert("RGB")
    lum = np.asarray(im).astype(np.float32).mean(axis=2)
    h, w = lum.shape

    # 取中间 64% 高度/宽度，金色竖向/横向卡框在两边的中位数会明显升高
    col_med = np.median(lum[int(h * 0.18):int(h * 0.82), :], axis=0)
    row_med = np.median(lum[:, int(w * 0.2):int(w * 0.8)], axis=1)
    col_smooth = np.convolve(col_med, np.ones(5) / 5, mode="same")
    row_smooth = np.convolve(row_med, np.ones(5) / 5, mode="same")

    xs = np.where(col_smooth > 10)[0]
    ys = np.where(row_smooth > 10)[0]
    if len(xs) == 0 or len(ys) == 0:
        raise RuntimeError(f"未检测到卡框: {src_path}")

    # 向内收 1px，把卡框外沿残留的暗边一起去掉
    x0, x1 = int(xs.min()) + 1, int(xs.max())
    y0, y1 = int(ys.min()) + 1, int(ys.max())
    crop = im.crop((x0, y0, x1, y1))
    cw, ch = crop.size

    radius = max(8, int(round(cw * 0.06)))
    mask = Image.new("L", (cw * 4, ch * 4), 0)
    ImageDraw.Draw(mask).rounded_rectangle(
        (0, 0, cw * 4 - 1, ch * 4 - 1), radius=radius * 4, fill=255
    )
    mask = mask.resize((cw, ch), Image.LANCZOS)

    out = crop.convert("RGBA")
    out.putalpha(mask)
    out.save(dst_path, "WEBP", quality=92, method=6)
    return cw, ch


def main():
    if len(sys.argv) < 3:
        print(__doc__)
        sys.exit(1)
    src_dir, dst_dir = sys.argv[1], sys.argv[2]
    os.makedirs(dst_dir, exist_ok=True)
    for name in sorted(os.listdir(src_dir)):
        if not name.lower().endswith(".webp"):
            continue
        cw, ch = trim_card(os.path.join(src_dir, name), os.path.join(dst_dir, name))
        print(f"{name:22s} {cw}x{ch}  aspect={cw / ch:.4f}  {os.path.getsize(os.path.join(dst_dir, name)) // 1024}KB")


if __name__ == "__main__":
    main()