"""把设计稿 logo_source.png 精修为纯黑白、严格对称的几何狼头，并生成全套 Android 图标。

用法：
    py -3 tool/make_icon.py

依赖 Pillow + numpy + opencv-python（仅开发机生成素材时使用，App 运行不依赖）。
"""
from __future__ import annotations

import sys
from pathlib import Path

for site in (
    r"C:\Users\pc\AppData\Roaming\Python\Python313\site-packages",
):
    if site not in sys.path and Path(site).exists():
        sys.path.insert(0, site)

import cv2
import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "design" / "logo_source.png"
RES = ROOT / "android" / "app" / "src" / "main" / "res"
BRAND = ROOT / "assets" / "branding"
STORE = ROOT / "store"

BLACK = (0, 0, 0)
WHITE = (255, 255, 255)


def load_symmetric_mask() -> np.ndarray:
    """阈值去灰、保留主体、按中轴镜像，得到严格左右对称的 0/1 蒙版。"""
    img = Image.open(SRC).convert("RGB")
    gray = np.asarray(img).astype(np.float32).mean(axis=2)
    mask = (gray > 128).astype(np.uint8)

    # 去掉阈值留下的小噪点
    n, labels, stats, _ = cv2.connectedComponentsWithStats(mask, 8)
    clean = np.zeros_like(mask)
    for i in range(1, n):
        if stats[i, cv2.CC_STAT_AREA] >= 200:
            clean[labels == i] = 1

    ys, xs = np.where(clean > 0)
    crop = clean[ys.min() : ys.max() + 1, xs.min() : xs.max() + 1]
    h, w = crop.shape

    # 保留中轴那一列，再用左半边镜像出右半边，保证完全对称
    half = (w + 1) // 2
    left = crop[:, :half]
    right = left[:, -2::-1] if w % 2 == 1 else left[:, ::-1]
    sym = np.concatenate([left, right], axis=1)

    # 镜像后可能出现的细碎点再清一次
    n, labels, stats, _ = cv2.connectedComponentsWithStats(sym, 8)
    out = np.zeros_like(sym)
    for i in range(1, n):
        if stats[i, cv2.CC_STAT_AREA] >= 100:
            out[labels == i] = 1
    return out


def extract_polygons(mask: np.ndarray) -> list[tuple[int, np.ndarray]]:
    """把位图轮廓拟合成直线多边形（这个 logo 全部是直线切面，拟合后无锯齿）。"""
    cnts, hier = cv2.findContours((mask * 255).astype(np.uint8), cv2.RETR_TREE, cv2.CHAIN_APPROX_SIMPLE)
    hier = hier[0]
    polys: list[tuple[int, np.ndarray]] = []
    for i, c in enumerate(cnts):
        approx = cv2.approxPolyDP(c, 1.6, True).reshape(-1, 2).astype(np.float64)
        if len(approx) < 3:
            continue
        depth = 0
        p = hier[i][3]
        while p != -1:
            depth += 1
            p = hier[p][3]
        polys.append((depth, approx))
    polys.sort(key=lambda item: item[0])
    return polys


def make_alpha(size: int, mark_h_frac: float, mask_shape: tuple[int, int], polys) -> Image.Image:
    """在 4x 超采样画布上画多边形，再缩小得到干净的抗锯齿 alpha 蒙版。"""
    ss = 4
    canvas = size * ss
    h, w = mask_shape
    scale = mark_h_frac * canvas / h
    ox = (canvas - w * scale) / 2.0
    oy = (canvas - h * scale) / 2.0

    big = np.zeros((canvas, canvas), dtype=np.uint8)
    for depth, pts in polys:
        p = np.empty_like(pts)
        p[:, 0] = pts[:, 0] * scale + ox
        p[:, 1] = pts[:, 1] * scale + oy
        color = 255 if depth % 2 == 0 else 0
        cv2.fillPoly(big, [np.round(p).astype(np.int32)], color)

    alpha = Image.fromarray(big, mode="L").resize((size, size), Image.Resampling.LANCZOS)
    return alpha


def save_full_icon(path: Path, size: int, alpha: Image.Image) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    bg = Image.new("RGB", (size, size), BLACK)
    inv = Image.new("RGB", (size, size), WHITE)
    bg.paste(inv, (0, 0), alpha)
    bg.save(path, optimize=True)


def save_white_mark(path: Path, size: int, alpha: Image.Image) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    rgba = Image.new("RGBA", (size, size), (255, 255, 255, 0))
    white = Image.new("RGBA", (size, size), (255, 255, 255, 255))
    white.putalpha(alpha)
    rgba.alpha_composite(white)
    rgba.save(path, optimize=True)


def write_svg(mask_shape: tuple[int, int], polys) -> None:
    h, w = mask_shape
    d_parts = []
    for _, pts in polys:
        cmds = [f"M{pts[0][0]:.1f} {pts[0][1]:.1f}"]
        for x, y in pts[1:]:
            cmds.append(f"L{x:.1f} {y:.1f}")
        cmds.append("Z")
        d_parts.append(" ".join(cmds))
    d = " ".join(d_parts)
    mark_svg = (
        f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {w} {h}">'
        f'<path d="{d}" fill="#ffffff" fill-rule="evenodd"/></svg>\n'
    )
    (BRAND / "logo_mark.svg").write_text(mark_svg, encoding="utf-8")

    # App 图标构图：1024 画布，图形高度占 70%
    s = 1024 * 0.70 / h
    tx = (1024 - w * s) / 2.0
    ty = (1024 - h * s) / 2.0
    icon_svg = (
        f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024">'
        f'<rect width="1024" height="1024" fill="#000000"/>'
        f'<path d="{d}" fill="#ffffff" fill-rule="evenodd" '
        f'transform="translate({tx:.2f} {ty:.2f}) scale({s:.5f})"/></svg>\n'
    )
    (BRAND / "logo_app_icon.svg").write_text(icon_svg, encoding="utf-8")


def main() -> None:
    shape = load_symmetric_mask()
    h, w = shape.shape
    polys = extract_polygons(shape)
    print(f"sym mask: {w}x{h}, polygons: {len(polys)}")

    BRAND.mkdir(parents=True, exist_ok=True)
    STORE.mkdir(parents=True, exist_ok=True)

    # 品牌母版：1024 纯黑底 + 纯白狼头（图形高度占 70%）
    master_alpha = make_alpha(1024, 0.70, shape.shape, polys)
    save_full_icon(BRAND / "logo_master.png", 1024, master_alpha)
    save_full_icon(STORE / "play_icon_512.png", 512, make_alpha(512, 0.70, shape.shape, polys))

    # 透明底白色狼形（启动页 / 页内使用）
    save_white_mark(BRAND / "logo_mark.png", 1024, make_alpha(1024, 0.90, shape.shape, polys))
    write_svg(shape.shape, polys)

    # Android 传统图标（48dp 基准）
    legacy = {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}
    for bucket, px in legacy.items():
        alpha = make_alpha(px, 0.62, shape.shape, polys)
        save_full_icon(RES / f"mipmap-{bucket}" / "ic_launcher.png", px, alpha)

    # Android 自适应图标：108dp 画布，图形高度约 47%（对角线落在 66dp 安全区内）
    adaptive = {"mdpi": 108, "hdpi": 162, "xhdpi": 216, "xxhdpi": 324, "xxxhdpi": 432}
    for bucket, px in adaptive.items():
        alpha = make_alpha(px, 0.47, shape.shape, polys)
        save_white_mark(RES / f"drawable-{bucket}" / "ic_launcher_foreground.png", px, alpha)
        save_white_mark(RES / f"drawable-{bucket}" / "ic_launcher_monochrome.png", px, alpha)

    # 启动页 Logo
    save_white_mark(RES / "drawable-nodpi" / "splash_logo.png", 512, make_alpha(512, 0.94, shape.shape, polys))

    print("icons generated")


if __name__ == "__main__":
    main()