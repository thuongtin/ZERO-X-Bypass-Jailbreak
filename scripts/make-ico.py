#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Chuyển một PNG sang .ico nhiều kích thước (dùng cho rcedit ghi icon exe).

Cách dùng: python scripts/make-ico.py <anh-nguon.png> <ket-qua.ico>

Mỗi kích thước trong ICO lưu một bản dữ liệu PNG (Vista trở đi hỗ trợ),
đơn giản hơn và không mất dữ liệu so với mục BMP.
"""
import struct
import sys

from PySide6.QtCore import Qt
from PySide6.QtGui import QImage
from PySide6.QtWidgets import QApplication

SIZES = (16, 24, 32, 48, 64, 128, 256)


def png_bytes(img: QImage) -> bytes:
    """Mã hóa QImage thành byte PNG."""
    from PySide6.QtCore import QBuffer, QByteArray

    ba = QByteArray()
    buf = QBuffer(ba)
    buf.open(QBuffer.WriteOnly)
    img.save(buf, "PNG")
    buf.close()
    return bytes(ba)


def main() -> None:
    if len(sys.argv) < 3:
        raise SystemExit("Cách dùng: python scripts/make-ico.py <anh-nguon.png> <ket-qua.ico>")
    src, dst = sys.argv[1], sys.argv[2]

    app = QApplication(sys.argv)  # noqa: F841  QImage cần QGuiApplication

    base = QImage(src)
    if base.isNull():
        raise SystemExit("không đọc được ảnh: " + src)

    entries = []
    for s in SIZES:
        scaled = base.scaled(s, s, Qt.KeepAspectRatio, Qt.SmoothTransformation)
        entries.append((s, png_bytes(scaled)))

    # ICONDIR: reserved=0, type=1(icon), count
    out = bytearray(struct.pack("<HHH", 0, 1, len(entries)))
    offset = 6 + 16 * len(entries)
    for s, data in entries:
        # width/height bằng 256 thì ghi 0
        out += struct.pack(
            "<BBBBHHII",
            s if s < 256 else 0,
            s if s < 256 else 0,
            0,        # số màu palette
            0,        # dự phòng
            1,        # số mặt màu
            32,       # độ sâu bit
            len(data),
            offset,
        )
        offset += len(data)
    for _s, data in entries:
        out += data

    with open(dst, "wb") as f:
        f.write(out)
    print("wrote %s (%d kích thước: %s)" % (dst, len(entries), ",".join(str(s) for s in SIZES)))


if __name__ == "__main__":
    main()
