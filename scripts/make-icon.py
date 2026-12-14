#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Biến một ảnh thành icon ứng dụng (bản miễn phí + bản trả phí).

Cách dùng:
    python scripts/make-icon.py <duong-dan-anh> [--free ket-qua.png] [--pro ket-qua.png]
                             [--radius pixel] [--focus 0.5,0.42]

Xử lý: crop vuông giữa tâm → scale → bo góc tùy chọn → xuất hai kích thước 512 và 256.
electron-builder yêu cầu icon ít nhất 256×256, 512 chắc ăn hơn.
"""
import argparse
import os
import sys

from PySide6.QtCore import QRectF, Qt
from PySide6.QtGui import QBrush, QColor, QImage, QPainter, QPainterPath, QPixmap
from PySide6.QtWidgets import QApplication

SIZE = 512


def load_square(src: str, focus_y: float) -> QImage:
    """Crop vuông giữa tâm. focus_y điều khiển khung dọc (0=trên cùng, 1=dưới cùng)."""
    img = QImage(src)
    if img.isNull():
        raise SystemExit("không đọc được ảnh: " + src)
    w, h = img.width(), img.height()
    side = min(w, h)
    x = (w - side) // 2
    # ảnh dọc thì cho lệch theo focus_y, ảnh ngang thì căn giữa theo chiều dọc
    if h > w:
        y = int((h - side) * max(0.0, min(1.0, focus_y)))
    else:
        y = (h - side) // 2
    return img.copy(x, y, side, side)


def render(square: QImage, radius: int) -> QPixmap:
    scaled_img = square.scaled(SIZE, SIZE, Qt.KeepAspectRatio, Qt.SmoothTransformation)
    # Overload của QPainter.drawPixmap nhận QImage match không ổn định trên PySide6, chuyển sang QPixmap trước
    scaled = QPixmap.fromImage(scaled_img)
    out = QPixmap(SIZE, SIZE)
    out.fill(Qt.transparent)
    p = QPainter(out)
    p.setRenderHint(QPainter.Antialiasing)
    p.setRenderHint(QPainter.SmoothPixmapTransform)
    if radius > 0:
        path = QPainterPath()
        path.addRoundedRect(QRectF(0, 0, SIZE, SIZE), radius, radius)
        p.setClipPath(path)
    p.drawPixmap(0, 0, scaled)
    p.end()
    return out


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("src")
    ap.add_argument("--free", default="build/icon.png")
    ap.add_argument("--pro", default="build/icon-pro.png")
    ap.add_argument("--radius", type=int, default=0, help="bán kính bo góc (pixel ở kích thước 512), 0=vuông")
    ap.add_argument("--focus", default="0.42", help="khung dọc của ảnh dọc 0~1, mặc định 0.42 (hơi trên, giữ lại mặt)")
    ap.add_argument("--only", choices=["free", "pro"], help="chỉ xuất một ảnh")
    args = ap.parse_args()

    app = QApplication(sys.argv)  # noqa: F841  QImage/QPixmap cần QGuiApplication

    focus_y = float(args.focus)
    square = load_square(args.src, focus_y)
    pm = render(square, args.radius)

    targets = []
    if args.only != "pro":
        targets.append(args.free)
    if args.only != "free":
        targets.append(args.pro)

    for out in targets:
        os.makedirs(os.path.dirname(os.path.abspath(out)) or ".", exist_ok=True)
        pm.save(out, "PNG")
        small = out.replace(".png", "-256.png")
        pm.scaled(256, 256, Qt.KeepAspectRatio, Qt.SmoothTransformation).save(small, "PNG")
        print("wrote %s (%dx%d) và %s" % (out, SIZE, SIZE, os.path.basename(small)))


if __name__ == "__main__":
    main()
