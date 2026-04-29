"""生成 ScanMind 的 1024px App Icon 资源。

该脚本不依赖 Pillow 等第三方库，便于在干净的 CI/开发环境中重新生成图标。
输出会写入 `ScanMind/Assets.xcassets/AppIcon.appiconset/`，供 Xcode 的 AppIcon
资产目录使用。
"""

from __future__ import annotations

import json
import math
import struct
import zlib
from pathlib import Path


ICON_SIZE = 1024
PROJECT_ROOT = Path(__file__).resolve().parents[1]
ASSET_CATALOG = PROJECT_ROOT / "ScanMind" / "Assets.xcassets"
APP_ICON_SET = ASSET_CATALOG / "AppIcon.appiconset"
APP_ICON_FILE = APP_ICON_SET / "AppIcon-1024.png"
CONTENTS_FILE = APP_ICON_SET / "Contents.json"
ASSET_CATALOG_CONTENTS_FILE = ASSET_CATALOG / "Contents.json"


RGBColor = tuple[int, int, int]


def clamp_channel(value: float) -> int:
    """将浮点颜色通道限制在 PNG 可写入的 0...255 范围。"""
    return max(0, min(255, int(round(value))))


def mix(left: RGBColor, right: RGBColor, amount: float) -> RGBColor:
    """按比例混合两种 RGB 颜色。"""
    red = clamp_channel(left[0] * (1 - amount) + right[0] * amount)
    green = clamp_channel(left[1] * (1 - amount) + right[1] * amount)
    blue = clamp_channel(left[2] * (1 - amount) + right[2] * amount)
    return (red, green, blue)


def blend(base: RGBColor, overlay: RGBColor, alpha: float) -> RGBColor:
    """把 overlay 以 alpha 叠加到 base 上，返回新的 RGB 颜色。"""
    return mix(base, overlay, max(0.0, min(1.0, alpha)))


def put_pixel(buffer: bytearray, x: int, y: int, color: RGBColor, alpha: float = 1.0) -> None:
    """安全写入单个像素；alpha 小于 1 时和当前像素混合。"""
    if x < 0 or y < 0 or x >= ICON_SIZE or y >= ICON_SIZE:
        return

    offset = (y * ICON_SIZE + x) * 3
    if alpha >= 1.0:
        buffer[offset:offset + 3] = bytes(color)
        return

    current = (buffer[offset], buffer[offset + 1], buffer[offset + 2])
    buffer[offset:offset + 3] = bytes(blend(current, color, alpha))


def is_inside_rounded_rect(x: int, y: int, left: int, top: int, right: int, bottom: int, radius: int) -> bool:
    """判断像素是否落在圆角矩形内，用于绘制文档卡片和扫描线。"""
    if x < left or x >= right or y < top or y >= bottom:
        return False

    corner_x = min(max(x, left + radius), right - radius - 1)
    corner_y = min(max(y, top + radius), bottom - radius - 1)
    return (x - corner_x) ** 2 + (y - corner_y) ** 2 <= radius ** 2


def draw_rounded_rect(
    buffer: bytearray,
    left: int,
    top: int,
    right: int,
    bottom: int,
    radius: int,
    color: RGBColor,
    alpha: float = 1.0,
    vertical_highlight: RGBColor | None = None,
) -> None:
    """绘制圆角矩形；vertical_highlight 用于给白色文档增加轻微层次。"""
    height = max(1, bottom - top)
    for y in range(top, bottom):
        ratio = (y - top) / height
        row_color = mix(color, vertical_highlight, ratio) if vertical_highlight else color
        for x in range(left, right):
            if is_inside_rounded_rect(x, y, left, top, right, bottom, radius):
                put_pixel(buffer, x, y, row_color, alpha)


def draw_rect(
    buffer: bytearray,
    left: int,
    top: int,
    right: int,
    bottom: int,
    color: RGBColor,
    alpha: float = 1.0,
) -> None:
    """绘制普通矩形，用于扫描框的粗线段。"""
    for y in range(top, bottom):
        for x in range(left, right):
            put_pixel(buffer, x, y, color, alpha)


def draw_diamond(
    buffer: bytearray,
    center_x: int,
    center_y: int,
    radius: int,
    color: RGBColor,
    alpha: float = 1.0,
) -> None:
    """绘制代表 AI 自动整理能力的菱形高光。"""
    for y in range(center_y - radius, center_y + radius + 1):
        for x in range(center_x - radius, center_x + radius + 1):
            if abs(x - center_x) + abs(y - center_y) <= radius:
                put_pixel(buffer, x, y, color, alpha)


def draw_background(buffer: bytearray) -> None:
    """绘制蓝紫到青绿色的品牌渐变背景，并加入两处柔光。"""
    top_left = (30, 42, 120)
    bottom_right = (13, 148, 136)
    warm_glow = (255, 216, 128)
    cool_glow = (116, 230, 255)

    for y in range(ICON_SIZE):
        ty = y / (ICON_SIZE - 1)
        for x in range(ICON_SIZE):
            tx = x / (ICON_SIZE - 1)
            color = mix(top_left, bottom_right, (tx + ty) / 2)

            # 大面积柔光让图标在深色/浅色主屏背景上都有识别度。
            warm_distance = math.dist((x, y), (ICON_SIZE * 0.22, ICON_SIZE * 0.18)) / (ICON_SIZE * 0.62)
            cool_distance = math.dist((x, y), (ICON_SIZE * 0.82, ICON_SIZE * 0.78)) / (ICON_SIZE * 0.72)
            color = blend(color, warm_glow, max(0.0, 0.22 * (1 - warm_distance)))
            color = blend(color, cool_glow, max(0.0, 0.28 * (1 - cool_distance)))
            put_pixel(buffer, x, y, color)


def draw_document(buffer: bytearray) -> None:
    """绘制居中的文档页、折角、OCR 文本线和扫描边框。"""
    # 分层阴影用于模拟卡片浮起，不需要透明 PNG，也能保持 iOS 图标要求的不透明背景。
    draw_rounded_rect(buffer, 274, 218, 786, 872, 58, (4, 22, 55), alpha=0.16)
    draw_rounded_rect(buffer, 260, 196, 772, 846, 58, (248, 252, 255), vertical_highlight=(224, 238, 255))

    # 顶部折角传达“文档/扫描件”属性。
    for y in range(196, 318):
        for x in range(650, 772):
            if x - 650 >= y - 196:
                put_pixel(buffer, x, y, (211, 231, 255), 0.96)
    draw_rect(buffer, 648, 310, 756, 318, (183, 212, 247), 0.7)

    line_color = (39, 70, 132)
    accent_line = (20, 184, 166)
    for y, width, color, alpha in [
        (386, 320, line_color, 0.46),
        (446, 368, line_color, 0.36),
        (506, 300, line_color, 0.32),
        (596, 348, accent_line, 0.46),
        (656, 260, line_color, 0.28),
    ]:
        # 每条扫描线采用圆角矩形，避免在小尺寸图标中显得生硬。
        draw_rounded_rect(buffer, 338, y, 338 + width, y + 22, 11, color, alpha=alpha)

    cyan = (105, 232, 249)
    yellow = (255, 214, 100)
    thickness = 22
    corner = 162
    left, top, right, bottom = 214, 150, 812, 896

    # 四角扫描框保留中间留白，使用户一眼识别“取景/扫描”。
    draw_rect(buffer, left, top, left + corner, top + thickness, cyan)
    draw_rect(buffer, left, top, left + thickness, top + corner, cyan)
    draw_rect(buffer, right - corner, top, right, top + thickness, cyan)
    draw_rect(buffer, right - thickness, top, right, top + corner, cyan)
    draw_rect(buffer, left, bottom - thickness, left + corner, bottom, yellow)
    draw_rect(buffer, left, bottom - corner, left + thickness, bottom, yellow)
    draw_rect(buffer, right - corner, bottom - thickness, right, bottom, cyan)
    draw_rect(buffer, right - thickness, bottom - corner, right, bottom, cyan)


def draw_ai_sparkles(buffer: bytearray) -> None:
    """绘制两个高光星芒，呼应自动分类与标题生成能力。"""
    draw_diamond(buffer, 712, 338, 42, (255, 231, 132), 0.95)
    draw_diamond(buffer, 712, 338, 20, (255, 255, 246), 0.92)
    draw_diamond(buffer, 780, 452, 24, (141, 244, 255), 0.88)
    draw_diamond(buffer, 780, 452, 10, (255, 255, 255), 0.9)


def png_chunk(chunk_type: bytes, payload: bytes) -> bytes:
    """创建 PNG chunk，并计算 CRC。"""
    return (
        struct.pack(">I", len(payload))
        + chunk_type
        + payload
        + struct.pack(">I", zlib.crc32(chunk_type + payload) & 0xFFFFFFFF)
    )


def write_png(path: Path, buffer: bytearray) -> None:
    """将 RGB 像素缓冲区写成无 alpha 的 PNG 文件。"""
    raw_rows = bytearray()
    row_length = ICON_SIZE * 3
    for y in range(ICON_SIZE):
        raw_rows.append(0)  # PNG filter type 0，保持生成逻辑简单且可重复。
        start = y * row_length
        raw_rows.extend(buffer[start:start + row_length])

    ihdr = struct.pack(">IIBBBBB", ICON_SIZE, ICON_SIZE, 8, 2, 0, 0, 0)
    png_bytes = b"\x89PNG\r\n\x1a\n"
    png_bytes += png_chunk(b"IHDR", ihdr)
    png_bytes += png_chunk(b"IDAT", zlib.compress(bytes(raw_rows), level=9))
    png_bytes += png_chunk(b"IEND", b"")
    path.write_bytes(png_bytes)


def write_json(path: Path, contents: dict[str, object]) -> None:
    """按 Xcode 资产目录常用格式写入 JSON 清单。"""
    path.write_text(json.dumps(contents, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


def write_contents_json() -> None:
    """写入 Xcode 资产目录和 AppIcon.appiconset 所需的 Contents.json。"""
    info = {
        "author": "xcode",
        "version": 1,
    }
    write_json(ASSET_CATALOG_CONTENTS_FILE, {"info": info})
    write_json(
        CONTENTS_FILE,
        {
            "images": [
                {
                    "filename": APP_ICON_FILE.name,
                    "idiom": "universal",
                    "platform": "ios",
                    "size": "1024x1024",
                }
            ],
            "info": info,
        },
    )


def main() -> None:
    """生成 App Icon PNG 与资产目录清单。"""
    APP_ICON_SET.mkdir(parents=True, exist_ok=True)
    buffer = bytearray(ICON_SIZE * ICON_SIZE * 3)
    draw_background(buffer)
    draw_document(buffer)
    draw_ai_sparkles(buffer)
    write_png(APP_ICON_FILE, buffer)
    write_contents_json()
    print(f"Generated {APP_ICON_FILE.relative_to(PROJECT_ROOT)}")


if __name__ == "__main__":
    main()